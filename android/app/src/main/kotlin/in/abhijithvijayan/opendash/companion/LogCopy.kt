package `in`.abhijithvijayan.opendash.companion

import java.io.EOFException
import java.io.File
import java.io.FilterInputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.ExecutionException
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.zip.GZIPInputStream
import java.util.zip.ZipException
import kotlin.concurrent.thread

/// One log coming over from the scooter, watched while it does. The reading
/// runs on a thread of its own: a link that went quiet can hold it for the
/// two minutes of the adb read timeout, and the rider is let go at once.
class LogCopy(
    private val stallMs: Long,
    private val moved: (Long) -> Unit,
    private val tickMs: Long = 250,
) {
    class Cancelled : Exception("cancelled")

    class Stalled : Exception("no data came")

    /// What came is not one whole gzip stream: no gzip there, a cut end, or
    /// a trailer whose checksum or length doesn't match.
    class BadGzip(why: String) : Exception(why)

    /// The bytes to read, and what closes only them, never the connection.
    class Opened(val input: InputStream, val close: () -> Unit)

    @Volatile private var cancelled = false
    @Volatile private var over = false
    @Volatile private var lastMoved = 0L
    @Volatile private var opened: Opened? = null

    fun cancel() {
        cancelled = true
    }

    /// Reads all of what [open] gives into [out], unpacked with [gunzip],
    /// and answers the bytes written. A failure deletes [out].
    fun run(out: File, gunzip: Boolean, open: () -> Opened): Long {
        lastMoved = System.nanoTime()
        val file = out.outputStream()
        val task = FutureTask { file.use { read(it, gunzip, open) } }
        thread(name = "log-copy", isDaemon = true) { task.run() }
        try {
            while (true) {
                try {
                    return task.get(tickMs, TimeUnit.MILLISECONDS)
                } catch (_: TimeoutException) {
                    if (cancelled) throw Cancelled()
                    if (System.nanoTime() - lastMoved > stallMs * 1_000_000) throw Stalled()
                }
            }
        } catch (e: Throwable) {
            over = true
            out.delete()
            opened?.let { runCatching { it.close() } }
            val cause = if (e is ExecutionException) e.cause ?: e else e
            throw if (cancelled) Cancelled() else cause
        }
    }

    private fun read(out: OutputStream, gunzip: Boolean, open: () -> Opened): Long {
        val from = open()
        opened = from
        // Given up on while it was still opening: nobody else closes it.
        if (over) {
            runCatching { from.close() }
            throw Cancelled()
        }
        val raw = object : FilterInputStream(from.input) {
            override fun read(b: ByteArray, off: Int, len: Int): Int =
                super.read(b, off, len).also { if (it > 0) lastMoved = System.nanoTime() }
        }
        try {
            val input = if (gunzip) unpacked(raw) else raw
            val buffer = ByteArray(64 * 1024)
            var written = 0L
            while (!over) {
                // Reading to the end is what checks the trailer.
                val n = if (gunzip) gzipRead { input.read(buffer) } else input.read(buffer)
                if (n < 0) break
                out.write(buffer, 0, n)
                written += n
                if (!over) moved(written)
            }
            return written
        } finally {
            runCatching { from.close() }
        }
    }

    private fun unpacked(raw: InputStream): InputStream {
        var input: InputStream? = null
        gzipRead { input = GZIPInputStream(raw, 64 * 1024); 0 }
        return input!!
    }

    private inline fun gzipRead(read: () -> Int): Int = try {
        read()
    } catch (e: EOFException) {
        throw BadGzip("cut short")
    } catch (e: ZipException) {
        throw BadGzip(e.message ?: "not gzip")
    }
}
