package `in`.abhijithvijayan.opendash.companion

import java.io.DataInputStream
import java.io.IOException
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyFactory
import java.security.Signature
import java.security.spec.PKCS8EncodedKeySpec
import java.util.Base64

/// Asks adbd, in adb's own handshake, whether it knows this phone's key.
///
/// Kadb can't tell: there an adbd that doesn't know the key and one that is
/// too busy to answer (a scooter that is still starting) both end in a read
/// timeout. Here only adbd answering a signature with a new token counts as a
/// refusal; saying nothing is [Verdict.SILENT].
object AdbHandshake {
    enum class Verdict { ACCEPTED, REJECTED, SILENT, OTHER }

    class Result(val verdict: Verdict, val detail: String)

    private const val CNXN = 0x4e584e43
    private const val AUTH = 0x48545541
    private const val VERSION = 0x01000001
    private const val MAX_PAYLOAD = 4096
    private const val TOKEN = 1
    private const val SIGNATURE = 2
    private const val TOKEN_BYTES = 20

    /// DigestInfo for SHA-1: adbd verifies the token as if it were a SHA-1 digest.
    private val SHA1_DIGEST_INFO = byteArrayOf(
        0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e, 0x03, 0x02, 0x1a, 0x05, 0x00, 0x04, 0x14,
    )

    private class Message(val command: Int, val arg0: Int, val payload: ByteArray)

    fun probe(host: String, port: Int, privateKeyPem: ByteArray, connectTimeoutMs: Int, readTimeoutMs: Int): Result = try {
        Socket().use { s ->
            s.connect(InetSocketAddress(host, port), connectTimeoutMs)
            s.soTimeout = readTimeoutMs
            val out = s.getOutputStream()
            val input = DataInputStream(s.getInputStream())
            write(out, CNXN, VERSION, MAX_PAYLOAD, "host::\u0000".toByteArray())
            val first = read(input)
            when {
                first.command == CNXN -> Result(Verdict.ACCEPTED, "open")
                first.command != AUTH || first.arg0 != TOKEN || first.payload.size != TOKEN_BYTES ->
                    Result(Verdict.OTHER, "answer ${Integer.toHexString(first.command)}")
                else -> {
                    write(out, AUTH, SIGNATURE, 0, sign(privateKeyPem, first.payload))
                    val second = read(input)
                    when (second.command) {
                        CNXN -> Result(Verdict.ACCEPTED, "key accepted")
                        AUTH -> Result(Verdict.REJECTED, "key refused")
                        else -> Result(Verdict.OTHER, "answer ${Integer.toHexString(second.command)}")
                    }
                }
            }
        }
    } catch (e: IOException) {
        Result(Verdict.SILENT, "no answer: ${e.javaClass.simpleName}")
    } catch (e: Exception) {
        Result(Verdict.OTHER, e.javaClass.simpleName)
    }

    private fun write(out: OutputStream, command: Int, arg0: Int, arg1: Int, payload: ByteArray) {
        val buf = ByteBuffer.allocate(24 + payload.size).order(ByteOrder.LITTLE_ENDIAN)
        buf.putInt(command)
        buf.putInt(arg0)
        buf.putInt(arg1)
        buf.putInt(payload.size)
        buf.putInt(payload.sumOf { it.toInt() and 0xff })
        buf.putInt(command.inv())
        buf.put(payload)
        out.write(buf.array())
        out.flush()
    }

    private fun read(input: DataInputStream): Message {
        val header = ByteArray(24)
        input.readFully(header)
        val h = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        val command = h.getInt()
        val arg0 = h.getInt()
        h.getInt()
        val length = h.getInt()
        if (length < 0 || length > 1024 * 1024) throw IOException("bad length")
        val payload = ByteArray(length)
        input.readFully(payload)
        return Message(command, arg0, payload)
    }

    private fun sign(privateKeyPem: ByteArray, token: ByteArray): ByteArray {
        val body = String(privateKeyPem).lines().filterNot { it.startsWith("-----") }.joinToString("")
        val key = KeyFactory.getInstance("RSA").generatePrivate(PKCS8EncodedKeySpec(Base64.getMimeDecoder().decode(body)))
        return Signature.getInstance("NONEwithRSA").run {
            initSign(key)
            update(SHA1_DIGEST_INFO + token)
            sign()
        }
    }
}
