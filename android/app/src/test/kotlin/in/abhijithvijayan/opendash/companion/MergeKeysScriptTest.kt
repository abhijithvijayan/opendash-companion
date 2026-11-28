package `in`.abhijithvijayan.opendash.companion

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/// Runs the script the scooter runs, with this machine's `sh`, on files here.
class MergeKeysScriptTest {
    @get:Rule
    val tmp = TemporaryFolder()

    private val ours = "QAAAAOurs+Key/0= adb@opendash"

    private fun run(source: File, dest: File) {
        val script = WifiCanProvisioner.mergeKeysScript(ours, source.path, dest.path)
        val p = ProcessBuilder("sh", "-c", script).redirectErrorStream(true).start()
        p.inputStream.readBytes()
        p.waitFor()
        assertFalse(File(dest.path + ".new").exists())
    }

    @Test
    fun `keys already in the store stay, and ours is added after them`() {
        val source = tmp.newFile("adb_keys").apply { writeText("QAAAAFactory= shrini@laptop\nQAAAAOther= rider@pc\n") }
        val dest = File(tmp.root, "staged")
        run(source, dest)
        assertEquals("QAAAAFactory= shrini@laptop\nQAAAAOther= rider@pc\n$ours\n", dest.readText())
    }

    @Test
    fun `a last line without a newline is not glued to ours`() {
        val source = tmp.newFile("adb_keys").apply { writeText("QAAAAFactory= shrini@laptop") }
        val dest = File(tmp.root, "staged")
        run(source, dest)
        assertEquals("QAAAAFactory= shrini@laptop\n$ours\n", dest.readText())
    }

    @Test
    fun `no store at all leaves only ours`() {
        val dest = File(tmp.root, "staged")
        run(File(tmp.root, "missing"), dest)
        assertEquals("$ours\n", dest.readText())
    }

    @Test
    fun `provisioning again adds nothing, also when the store is the staged file itself`() {
        val staged = tmp.newFile("staged").apply { writeText("QAAAAOther= rider@pc\n") }
        run(staged, staged)
        run(staged, staged)
        assertEquals("QAAAAOther= rider@pc\n$ours\n", staged.readText())
    }

    @Test
    fun `our key under another name is not added twice`() {
        val source = tmp.newFile("adb_keys").apply { writeText("QAAAAOurs+Key/0= opendash-companion\n\n") }
        val dest = File(tmp.root, "staged")
        run(source, dest)
        assertEquals("QAAAAOurs+Key/0= opendash-companion\n", dest.readText())
    }
}
