package `in`.abhijithvijayan.opendash.companion

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Surface
import com.flyfishxu.kadb.Kadb
import com.flyfishxu.kadb.stream.AdbStream
import io.flutter.view.TextureRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/// The live view's video: one scrcpy stream over the adb connection, decoded
/// by MediaCodec into a Flutter texture. It holds no rule about when it runs.
class LiveBridge(
    private val textures: TextureRegistry,
    private val events: LiveEvents,
    private val kadbOf: () -> Kadb?,
) : LiveHostApi {
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    /// Touched on the main thread only.
    private var session: Session? = null

    override suspend fun start(serverCommand: String, socketName: String): LiveStart {
        stop()
        val k = kadbOf() ?: throw LiveApiError("not_connected", "Not connected", null)
        val s = Session(k, textures.createSurfaceProducer())
        session = s
        try {
            return s.open(serverCommand, socketName)
        } catch (e: Throwable) {
            if (session === s) session = null
            s.close()
            throw e
        }
    }

    override fun stop() {
        val s = session ?: return
        session = null
        s.close()
    }

    private fun ended(s: Session, reason: String) {
        scope.launch {
            if (session !== s) return@launch
            session = null
            s.close()
            runCatching { events.ended(reason) }
        }
    }

    private inner class Session(private val kadb: Kadb, private val producer: TextureRegistry.SurfaceProducer) {
        private val lock = Any()
        @Volatile private var closed = false
        @Volatile private var server: AdbStream? = null
        @Volatile private var video: AdbStream? = null
        @Volatile private var serverEnded = false
        @Volatile private var serverError: String? = null
        private var codec: MediaCodec? = null

        suspend fun open(command: String, socket: String): LiveStart = coroutineScope {
            producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceCleanup() {
                    // The engine takes the surface away: the decoder must not
                    // render into it after this returns.
                    synchronized(lock) { releaseCodec() }
                    ended(this@Session, "surface")
                }
            })
            var timedOut = false
            val work = async(Dispatchers.IO) { connect(command, socket) }
            val timer = launch {
                delay(START_TIMEOUT_MS)
                timedOut = true
                closeStreams()
            }
            val (reader, first) = try {
                work.await()
            } catch (e: LiveApiError) {
                throw e
            } catch (e: Exception) {
                throw when {
                    timedOut -> LiveApiError("timeout", "No picture within ${START_TIMEOUT_MS / 1000} s", serverError)
                    e is ScrcpyVideo.Refused -> LiveApiError(e.code, "The head unit refused the video stream", serverError)
                    else -> LiveApiError("ended", e.javaClass.simpleName, serverError)
                }
            } finally {
                timer.cancel()
            }
            try {
                val surface = surfaceFor(first)
                synchronized(lock) { configure(first, surface) }
            } catch (e: Exception) {
                throw LiveApiError("decoder", e.javaClass.simpleName, null)
            }
            Thread({ pump(reader) }, "live-view").start()
            LiveStart(producer.id(), first.width.toLong(), first.height.toLong())
        }

        /// Starts the server and waits until its socket answers with a picture size.
        private fun connect(command: String, socket: String): Pair<ScrcpyVideo, ScrcpyVideo.Packet.Session> {
            val shell = kadb.open("shell:$command")
            server = shell
            if (closed) throw IOException("closed")
            Thread({ drainServer(shell) }, "live-view-server").start()
            while (true) {
                if (closed) throw IOException("closed")
                val stream = try {
                    kadb.open("localabstract:$socket")
                } catch (e: Exception) {
                    null
                }
                if (stream != null) {
                    video = stream
                    val reader = ScrcpyVideo(stream.source)
                    try {
                        val codecId = reader.readPreamble()
                        if (codecId != ScrcpyVideo.CODEC_H264) throw ScrcpyVideo.Refused("codec")
                        val first = reader.next()
                        if (first !is ScrcpyVideo.Packet.Session) throw IOException("no session packet")
                        return reader to first
                    } catch (e: ScrcpyVideo.Refused) {
                        throw e
                    } catch (e: IOException) {
                        // The server was not listening yet: adbd closed the stream.
                        video = null
                        runCatching { stream.close() }
                        if (closed) throw e
                    }
                }
                if (serverEnded) throw LiveApiError("no_server", "The video server stopped", serverError)
                Thread.sleep(RETRY_MS)
            }
        }

        /// Reads the server's own output so it never blocks on a full
        /// stream; keeps only its last error line, for the app's log.
        private fun drainServer(shell: AdbStream) {
            try {
                while (true) {
                    val line = shell.source.readUtf8Line() ?: break
                    if (line.startsWith("ERROR")) serverError = line.take(160)
                }
            } catch (_: Exception) {
            } finally {
                serverEnded = true
            }
        }

        private fun pump(reader: ScrcpyVideo) {
            val info = MediaCodec.BufferInfo()
            val reason = try {
                while (!closed) {
                    when (val p = reader.next()) {
                        is ScrcpyVideo.Packet.Session -> {
                            val surface = surfaceFor(p) ?: break
                            synchronized(lock) {
                                if (closed) return
                                configure(p, surface)
                            }
                            scope.launch { runCatching { events.resized(p.width.toLong(), p.height.toLong()) } }
                        }
                        is ScrcpyVideo.Packet.Media -> synchronized(lock) {
                            if (closed) return
                            feed(p, info)
                        }
                    }
                }
                return
            } catch (e: Exception) {
                // An uncaught exception here would take the whole app down.
                if (e is IOException) "ended" else "decoder"
            }
            if (!closed) ended(this, reason)
        }

        /// The producer's surface at [size]; asked on the main thread, as
        /// the engine expects. Null once closed.
        private fun surfaceFor(size: ScrcpyVideo.Packet.Session): Surface? {
            if (Looper.myLooper() == Looper.getMainLooper()) {
                producer.setSize(size.width, size.height)
                return producer.surface
            }
            var surface: Surface? = null
            val done = CountDownLatch(1)
            main.post {
                if (!closed) {
                    producer.setSize(size.width, size.height)
                    surface = producer.surface
                }
                done.countDown()
            }
            while (!done.await(200, TimeUnit.MILLISECONDS)) if (closed) return null
            return surface
        }

        private fun configure(size: ScrcpyVideo.Packet.Session, surface: Surface?) {
            releaseCodec()
            if (surface == null || closed) return
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, size.width, size.height)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            val c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            try {
                c.configure(format, surface, null, 0)
                c.start()
            } catch (e: Exception) {
                runCatching { c.release() }
                throw e
            }
            codec = c
        }

        private fun feed(p: ScrcpyVideo.Packet.Media, info: MediaCodec.BufferInfo) {
            val c = codec ?: return
            val index = c.dequeueInputBuffer(INPUT_WAIT_US)
            // A full decoder drops the frame: the next ones still show.
            if (index >= 0) {
                val buffer = c.getInputBuffer(index)!!
                buffer.clear()
                buffer.put(p.data)
                c.queueInputBuffer(index, 0, p.data.size, p.ptsUs, if (p.config) MediaCodec.BUFFER_FLAG_CODEC_CONFIG else 0)
            }
            while (true) {
                val out = c.dequeueOutputBuffer(info, 0)
                when {
                    out >= 0 -> c.releaseOutputBuffer(out, true)
                    out == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED || out == MediaCodec.INFO_OUTPUT_BUFFERS_CHANGED -> continue
                    else -> break
                }
            }
        }

        private fun releaseCodec() {
            val c = codec ?: return
            codec = null
            runCatching { c.stop() }
            runCatching { c.release() }
        }

        private fun closeStreams() {
            video?.let { runCatching { it.close() } }
            server?.let { runCatching { it.close() } }
        }

        /// On the main thread.
        fun close() {
            closed = true
            closeStreams()
            synchronized(lock) { releaseCodec() }
            runCatching { producer.setCallback(null) }
            runCatching { producer.release() }
        }
    }

    private companion object {
        const val START_TIMEOUT_MS = 15_000L
        const val RETRY_MS = 150L
        const val INPUT_WAIT_US = 20_000L
    }
}
