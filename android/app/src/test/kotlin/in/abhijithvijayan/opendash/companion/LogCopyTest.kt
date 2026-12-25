package `in`.abhijithvijayan.opendash.companion

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPOutputStream
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class LogCopyTest {
    private val out = File.createTempFile("log-copy", ".jsonl")
    private val log = (1..40_000).joinToString("") { "{\"evt\":\"heartbeat\",\"n\":$it}\n" }.toByteArray()

    @After fun tidy() {
        out.delete()
    }

    private fun gzip(b: ByteArray) = ByteArrayOutputStream().also { o -> GZIPOutputStream(o).use { it.write(b) } }.toByteArray()

    private fun of(b: ByteArray, onClose: () -> Unit = {}) = { LogCopy.Opened(ByteArrayInputStream(b), onClose) }

    /// Gives [first], then nothing until it is closed.
    private class Quiet(first: ByteArray) : InputStream() {
        private val head = ByteArrayInputStream(first)
        val closed = CountDownLatch(1)

        override fun read(): Int = ByteArray(1).let { if (read(it, 0, 1) < 0) -1 else it[0].toInt() and 0xff }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            val n = head.read(b, off, len)
            if (n > 0) return n
            closed.await()
            return -1
        }
    }

    @Test fun `gzip is unpacked, and progress counts the unpacked bytes`() {
        val seen = mutableListOf<Long>()
        assertEquals(log.size.toLong(), LogCopy(5_000, { seen += it }).run(out, true, of(gzip(log))))
        assertArrayEquals(log, out.readBytes())
        assertEquals(log.size.toLong(), seen.last())
        assertEquals(seen.sorted(), seen)
    }

    @Test fun `an empty log is whole gzip too`() {
        assertEquals(0L, LogCopy(5_000, {}).run(out, true, of(gzip(ByteArray(0)))))
    }

    @Test fun `without gzip the bytes are copied as they are`() {
        assertEquals(log.size.toLong(), LogCopy(5_000, {}).run(out, false, of(log)))
        assertArrayEquals(log, out.readBytes())
    }

    @Test fun `a wrong checksum, a wrong length, a cut end, no output and text are all refused`() {
        val whole = gzip(log)
        val badCrc = whole.clone().also { it[it.size - 8] = (it[it.size - 8] + 1).toByte() }
        val badSize = whole.clone().also { it[it.size - 4] = (it[it.size - 4] + 1).toByte() }
        for (b in listOf(
            badCrc, badSize, whole.copyOf(whole.size - 1), whole.copyOf(whole.size - 8), whole.copyOf(whole.size / 2),
            ByteArray(0), "sh: gzip: not found\n".toByteArray(),
        )) {
            assertThrows(LogCopy.BadGzip::class.java) { LogCopy(5_000, {}).run(out, true, of(b)) }
            assertFalse("nothing doubtful is kept", out.exists())
        }
    }

    @Test fun `a stream that goes quiet is given up on, closed, and its part deleted`() {
        val quiet = Quiet(gzip(log).copyOf(200))
        assertThrows(LogCopy.Stalled::class.java) {
            LogCopy(200, {}, tickMs = 20).run(out, true) { LogCopy.Opened(quiet) { quiet.closed.countDown() } }
        }
        assertEquals(0L, quiet.closed.count)
        assertFalse(out.exists())
    }

    @Test fun `a stream that never opens is given up on too, and closed if it opens later`() {
        val late = CountDownLatch(1)
        val closed = CountDownLatch(1)
        assertThrows(LogCopy.Stalled::class.java) {
            LogCopy(100, {}, tickMs = 20).run(out, false) {
                late.await()
                LogCopy.Opened(ByteArrayInputStream(log)) { closed.countDown() }
            }
        }
        late.countDown()
        assertTrue(closed.await(5, TimeUnit.SECONDS))
        assertFalse(out.exists())
    }

    @Test fun `cancel stops it at once and closes only the stream`() {
        val quiet = Quiet(log)
        val copy = LogCopy(60_000, {}, tickMs = 20)
        thread {
            Thread.sleep(100)
            copy.cancel()
        }
        val began = System.nanoTime()
        assertThrows(LogCopy.Cancelled::class.java) {
            copy.run(out, false) { LogCopy.Opened(quiet) { quiet.closed.countDown() } }
        }
        assertTrue(System.nanoTime() - began < 5_000_000_000)
        assertEquals(0L, quiet.closed.count)
        assertFalse(out.exists())
    }

    @Test fun `a lost link is itself, never called bad gzip`() {
        val broken = object : InputStream() {
            override fun read() = throw IOException("Software caused connection abort")
            override fun read(b: ByteArray, off: Int, len: Int): Int = throw IOException("Software caused connection abort")
        }
        val e = assertThrows(IOException::class.java) { LogCopy(5_000, {}).run(out, true) { LogCopy.Opened(broken) {} } }
        assertEquals("Software caused connection abort", e.message)
    }
}
