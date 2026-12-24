package `in`.abhijithvijayan.opendash.companion

import okio.BufferedSource
import java.io.IOException

/// scrcpy-server's video socket as it is started by the live view
/// (tunnel_forward, send_dummy_byte, no device meta, stream and frame meta
/// on), for the version bundled in assets/scrcpy: one dummy byte, the codec
/// id, then session packets (picture size) and media packets (12-byte header
/// with config/key flags and pts, then the codec's bytes). The protocol
/// changes between scrcpy versions; this follows 5.2's Streamer.java.
class ScrcpyVideo(private val source: BufferedSource) {
    sealed class Packet {
        data class Session(val width: Int, val height: Int) : Packet()

        class Media(val config: Boolean, val keyFrame: Boolean, val ptsUs: Long, val data: ByteArray) : Packet()
    }

    class Refused(val code: String) : IOException(code)

    /// The dummy byte and the codec id. Answers the codec id; a server that
    /// disabled the stream (0) or failed to configure it (1) is [Refused].
    fun readPreamble(): Int {
        source.readByte()
        val codec = source.readInt()
        if (codec == 0 || codec == 1) throw Refused("codec")
        return codec
    }

    fun next(): Packet {
        val head = source.readLong()
        if (head < 0) {
            // Session packet: the flags word is the first 4 bytes, the width
            // the next 4; the height follows.
            val width = (head and 0xffffffffL).toInt()
            val height = source.readInt()
            if (width <= 0 || height <= 0 || width > MAX_SIDE || height > MAX_SIDE) throw IOException("bad session size")
            return Packet.Session(width, height)
        }
        val size = source.readInt()
        if (size < 0 || size > MAX_PACKET) throw IOException("bad packet size")
        val config = head and FLAG_CONFIG != 0L
        val keyFrame = head and FLAG_KEY_FRAME != 0L
        val pts = head and PTS_MASK
        return Packet.Media(config, keyFrame, if (config) 0 else pts, source.readByteArray(size.toLong()))
    }

    companion object {
        const val CODEC_H264 = 0x68323634
        private const val FLAG_CONFIG = 1L shl 62
        private const val FLAG_KEY_FRAME = 1L shl 61
        private const val PTS_MASK = FLAG_KEY_FRAME - 1
        private const val MAX_PACKET = 16 * 1024 * 1024
        private const val MAX_SIDE = 8192
    }
}
