package `in`.abhijithvijayan.opendash.companion

import java.io.DataInputStream
import java.io.OutputStream
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.PublicKey
import java.util.Base64
import javax.crypto.Cipher
import kotlin.concurrent.thread
import org.junit.Assert.assertEquals
import org.junit.Test

/// A stand-in adbd that checks the signature the way adbd does: the token is
/// taken as a SHA-1 digest and verified with PKCS#1 v1.5.
class AdbHandshakeTest {
    private val pair: KeyPair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()
    private val stranger: KeyPair = KeyPairGenerator.getInstance("RSA").apply { initialize(2048) }.generateKeyPair()

    private fun pem(k: KeyPair) =
        ("-----BEGIN PRIVATE KEY-----\n" + Base64.getMimeEncoder(64, "\n".toByteArray()).encodeToString(k.private.encoded) +
            "\n-----END PRIVATE KEY-----\n").toByteArray()

    private val cnxn = 0x4e584e43
    private val auth = 0x48545541

    private fun send(out: OutputStream, command: Int, arg0: Int, payload: ByteArray) {
        val b = ByteBuffer.allocate(24 + payload.size).order(ByteOrder.LITTLE_ENDIAN)
        b.putInt(command).putInt(arg0).putInt(0).putInt(payload.size).putInt(0).putInt(command.inv()).put(payload)
        out.write(b.array())
        out.flush()
    }

    private fun receive(input: DataInputStream): Triple<Int, Int, ByteArray> {
        val h = ByteArray(24).also { input.readFully(it) }
        val b = ByteBuffer.wrap(h).order(ByteOrder.LITTLE_ENDIAN)
        val command = b.int
        val arg0 = b.int
        b.int
        val payload = ByteArray(b.int).also { input.readFully(it) }
        assertEquals(command.inv(), b.also { it.int }.int)
        return Triple(command, arg0, payload)
    }

    /// What adbd's RSA_verify(NID_sha1, token, ...) checks: the signature
    /// opens to a PKCS#1 v1.5 block holding SHA-1's DigestInfo and the token
    /// itself, which is not hashed again.
    private fun verifies(known: PublicKey, token: ByteArray, signature: ByteArray): Boolean {
        val block = Cipher.getInstance("RSA/ECB/PKCS1Padding").run {
            init(Cipher.DECRYPT_MODE, known)
            runCatching { doFinal(signature) }.getOrNull()
        } ?: return false
        val digestInfo = byteArrayOf(0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e, 0x03, 0x02, 0x1a, 0x05, 0x00, 0x04, 0x14)
        return block.contentEquals(digestInfo + token)
    }

    /// Serves one connection with [serve]; answers the port.
    private fun adbd(serve: (Socket) -> Unit): ServerSocket {
        val server = ServerSocket(0)
        thread(isDaemon = true) {
            runCatching { server.accept().use(serve) }
        }
        return server
    }

    private fun secure(known: PublicKey) = adbd { s ->
        val input = DataInputStream(s.getInputStream())
        val out = s.getOutputStream()
        assertEquals(cnxn, receive(input).first)
        val token = ByteArray(20) { it.toByte() }
        send(out, auth, 1, token)
        val (command, type, signature) = receive(input)
        assertEquals(auth, command)
        assertEquals(2, type)
        if (verifies(known, token, signature)) {
            send(out, cnxn, 0x01000001, "device::\u0000".toByteArray())
        } else {
            send(out, auth, 1, ByteArray(20) { 7 })
        }
        runCatching { input.read() }
    }

    private fun probe(server: ServerSocket, readTimeoutMs: Int = 2000) =
        server.use { AdbHandshake.probe("127.0.0.1", it.localPort, pem(pair), 2000, readTimeoutMs).verdict }

    @Test
    fun `an adbd that knows the key accepts the signature`() {
        assertEquals(AdbHandshake.Verdict.ACCEPTED, probe(secure(pair.public)))
    }

    @Test
    fun `an adbd that does not know the key answers with a new token`() {
        assertEquals(AdbHandshake.Verdict.REJECTED, probe(secure(stranger.public)))
    }

    @Test
    fun `an adbd that asks for no key is open`() {
        val open = adbd { s ->
            receive(DataInputStream(s.getInputStream()))
            send(s.getOutputStream(), cnxn, 0x01000001, "device::\u0000".toByteArray())
        }
        assertEquals(AdbHandshake.Verdict.ACCEPTED, probe(open))
    }

    @Test
    fun `an adbd that says nothing is silent, not a refusal`() {
        val mute = adbd { s -> runCatching { Thread.sleep(1500) } }
        assertEquals(AdbHandshake.Verdict.SILENT, probe(mute, readTimeoutMs = 300))
    }

    @Test
    fun `an adbd that hangs up is silent, not a refusal`() {
        assertEquals(AdbHandshake.Verdict.SILENT, probe(adbd { }))
    }

    @Test
    fun `an answer this probe does not know is neither`() {
        val tls = adbd { s ->
            receive(DataInputStream(s.getInputStream()))
            send(s.getOutputStream(), 0x534c5453, 0x01000000, ByteArray(0))
        }
        assertEquals(AdbHandshake.Verdict.OTHER, probe(tls))
    }
}
