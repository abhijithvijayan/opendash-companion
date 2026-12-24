package `in`.abhijithvijayan.opendash.companion

import okio.Buffer
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.EOFException
import java.io.IOException

class ScrcpyVideoTest {
    private fun preamble(codec: Int = ScrcpyVideo.CODEC_H264) = Buffer().writeByte(0).writeInt(codec)

    private fun Buffer.session(w: Int, h: Int, resized: Boolean = false) =
        writeInt(0x80000000.toInt() or if (resized) 1 else 0).writeInt(w).writeInt(h)

    private fun Buffer.media(ptsAndFlags: Long, data: ByteArray) = writeLong(ptsAndFlags).writeInt(data.size).write(data)

    @Test
    fun readsPreambleSessionConfigAndFrames() {
        val config = byteArrayOf(0, 0, 0, 1, 0x67, 0x42)
        val key = byteArrayOf(0, 0, 0, 1, 0x65, 1, 2, 3)
        val delta = byteArrayOf(0, 0, 0, 1, 0x41, 9)
        val src = preamble()
            .session(848, 512)
            .media(1L shl 62, config)
            .media((1L shl 61) or 33_333L, key)
            .media(66_666L, delta)
            .session(512, 848, resized = true)
        val v = ScrcpyVideo(src)
        assertEquals(ScrcpyVideo.CODEC_H264, v.readPreamble())
        assertEquals(ScrcpyVideo.Packet.Session(848, 512), v.next())

        val c = v.next() as ScrcpyVideo.Packet.Media
        assertTrue(c.config)
        assertFalse(c.keyFrame)
        assertArrayEquals(config, c.data)

        val k = v.next() as ScrcpyVideo.Packet.Media
        assertFalse(k.config)
        assertTrue(k.keyFrame)
        assertEquals(33_333L, k.ptsUs)
        assertArrayEquals(key, k.data)

        val d = v.next() as ScrcpyVideo.Packet.Media
        assertFalse(d.keyFrame)
        assertEquals(66_666L, d.ptsUs)
        assertArrayEquals(delta, d.data)

        assertEquals(ScrcpyVideo.Packet.Session(512, 848), v.next())
        try {
            v.next()
            fail("expected the end of the stream")
        } catch (_: EOFException) {
        }
    }

    @Test
    fun aDisabledOrFailedStreamIsRefused() {
        for (code in listOf(0, 1)) {
            try {
                ScrcpyVideo(preamble(code)).readPreamble()
                fail("expected a refusal for $code")
            } catch (e: ScrcpyVideo.Refused) {
                assertEquals("codec", e.code)
            }
        }
    }

    @Test
    fun aCorruptHeaderStopsTheStream() {
        val v = ScrcpyVideo(Buffer().writeLong(0).writeInt(-5))
        try {
            v.next()
            fail("expected a bad packet size")
        } catch (e: IOException) {
            assertEquals("bad packet size", e.message)
        }
        val s = ScrcpyVideo(Buffer().session(0, 512))
        try {
            s.next()
            fail("expected a bad session size")
        } catch (e: IOException) {
            assertEquals("bad session size", e.message)
        }
    }
}
