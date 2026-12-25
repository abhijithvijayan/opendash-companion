package `in`.abhijithvijayan.opendash.companion

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import com.flyfishxu.kadb.Kadb
import com.flyfishxu.kadb.cert.KadbCert
import com.flyfishxu.kadb.cert.OkioFilePrivateKeyStore
import com.flyfishxu.kadb.stream.AdbSyncStream
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okio.Buffer
import okio.ForwardingSource
import okio.Path.Companion.toOkioPath
import okio.Pipe
import okio.buffer
import okio.source
import java.io.File
import java.io.FilterInputStream
import java.io.InterruptedIOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

class AdbBridge(private val context: Context, private val events: AdbEvents) : AdbHostApi {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val kadb = AtomicReference<Kadb?>()

    /// Set by [cancelTransfer]; the counting source bails on it so a push or
    /// install stops mid-transfer. Reset at the start of each transfer.
    @Volatile private var cancelRequested = false

    private class TransferCancelled : Exception()

    /// The log being copied, for [cancelLog].
    private val logCopy = AtomicReference<LogCopy?>()

    /// Goes up with every [connect] and [disconnect]: a connect the rider
    /// gave up on meanwhile must not leave its connection behind.
    private val dial = AtomicInteger()

    /// Keeps the phone's Wi-Fi out of power saving while [block] moves a
    /// file. adb waits for an answer to every packet, and a radio that naps
    /// between two makes each wait long. Released however [block] ends.
    private inline fun <T> awakeWifi(block: () -> T): T {
        val mode = if (Build.VERSION.SDK_INT >= 34) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else @Suppress("DEPRECATION") WifiManager.WIFI_MODE_FULL_HIGH_PERF
        val lock = runCatching {
            context.applicationContext.getSystemService(WifiManager::class.java)
                ?.createWifiLock(mode, "opendash:transfer")
                ?.apply { setReferenceCounted(false); acquire() }
        }.getOrNull()
        try {
            return block()
        } finally {
            runCatching { lock?.release() }
        }
    }

    /// Watches one transfer while its bytes are still going out: when none
    /// has moved for [STALL_MS], the scooter has stopped taking them, and the
    /// connection is closed so the call fails now instead of after the
    /// two-minute read timeout (a transfer frozen at 95 %, 2026-12-06). Once
    /// every byte is out, the scooter checks and unpacks the APK in silence,
    /// and only the read timeout applies.
    private inner class StallWatch(private val k: Kadb) : AutoCloseable {
        @Volatile var lastMoved = System.nanoTime()
        @Volatile var allSent = false
        @Volatile var stalled = false
        private val job = scope.launch(Dispatchers.IO) {
            while (isActive && !allSent) {
                delay(1000)
                if (!allSent && System.nanoTime() - lastMoved > STALL_MS * 1_000_000) {
                    stalled = true
                    if (kadb.compareAndSet(k, null)) runCatching { k.close() }
                    return@launch
                }
            }
        }

        override fun close() {
            job.cancel()
        }
    }

    private fun stalledError() = AdbApiError("stalled", "no data moved for ${STALL_MS / 1000} s", null)

    init {
        KadbCert.configure(OkioFilePrivateKeyStore(keyFile().toOkioPath()))
        // A copy [shareable] made (an APK for Android's installer, a report)
        // is replaced only by the next one: a day on, it has been read.
        val old = System.currentTimeMillis() - 24 * 60 * 60_000L
        for (dir in listOf("downloads", "reports")) {
            File(context.cacheDir, dir).listFiles()?.filter { it.lastModified() < old }?.forEach { it.delete() }
        }
    }

    override suspend fun connect(host: String, port: Long): ConnectReply = withContext(Dispatchers.IO) {
        disconnectNow()
        val mine = synchronized(dial) { dial.incrementAndGet() }
        val p = port.toInt()
        // A head unit that has just restarted answers slowly: allow it three seconds.
        try {
            Socket().use { it.connect(InetSocketAddress(host, p), 3000) }
        } catch (e: Exception) {
            return@withContext ConnectReply("unreachable", "tcp: ${e.javaClass.simpleName}")
        }
        scope.launch { runCatching { events.connectSigningIn() } }
        val asked = AdbHandshake.probe(host, p, KadbCert.ensureReady().privateKeyPem, 3000, 6000)
        if (asked.verdict == AdbHandshake.Verdict.SILENT) {
            return@withContext ConnectReply("busy", "handshake: ${asked.detail}")
        }
        // adbd has said no: a shell line would only wait out its timeout on
        // the scooter's own prompt ([askToAllow]).
        if (asked.verdict == AdbHandshake.Verdict.REJECTED) {
            return@withContext ConnectReply("unauthorized", "handshake: ${asked.detail}")
        }
        val shell = shellProbe(host, p)
        if (shell != null) {
            // adbd took this phone's key (or asks for none) and still no shell
            // answered: it is busy, not refusing. Anything else keeps the old
            // reading, where an adbd that doesn't know the key stops answering.
            val outcome = if (asked.verdict == AdbHandshake.Verdict.ACCEPTED) "busy" else "unauthorized"
            return@withContext ConnectReply(outcome, "handshake: ${asked.detail}, shell: $shell")
        }
        // The working client waits long: a cold start or the installer's dexopt
        // on the head unit can be silent for well over ten seconds.
        val k = Kadb.create(host, p, connectTimeout = 3000, socketTimeout = 120_000)
        synchronized(dial) {
            if (dial.get() == mine) kadb.set(k) else runCatching { k.close() }
        }
        ConnectReply("ok", "handshake: ${asked.detail}")
    }

    override suspend fun askToAllow(host: String, port: Long): Boolean = withContext(Dispatchers.IO) {
        shellProbe(host, port.toInt()) == null
    }

    override suspend fun connectKnown(host: String, port: Long): ConnectReply = withContext(Dispatchers.IO) {
        disconnectNow()
        val p = port.toInt()
        try {
            Socket().use { it.connect(InetSocketAddress(host, p), 3000) }
        } catch (e: Exception) {
            return@withContext ConnectReply("unreachable", "tcp: ${e.javaClass.simpleName}")
        }
        // The probe signs adbd's token and sends nothing more; Kadb, on a key
        // adbd refuses, sends the public key, which shows the rider a prompt.
        // So Kadb only ever meets an adbd that has just taken the signature.
        val asked = AdbHandshake.probe(host, p, KadbCert.ensureReady().privateKeyPem, 3000, 6000)
        when (asked.verdict) {
            AdbHandshake.Verdict.ACCEPTED -> {}
            AdbHandshake.Verdict.SILENT -> return@withContext ConnectReply("busy", "handshake: ${asked.detail}")
            else -> return@withContext ConnectReply("unauthorized", "handshake: ${asked.detail}")
        }
        kadb.set(Kadb.create(host, p, connectTimeout = 3000, socketTimeout = 120_000))
        ConnectReply("ok", "handshake: ${asked.detail}")
    }

    override fun networkState(): NetworkState {
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val caps = cm?.getNetworkCapabilities(cm.activeNetwork)
        val wifi = cm?.allNetworks?.any { cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true } == true
        val unmetered = caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == true
        return NetworkState(wifi, unmetered)
    }

    override fun appInForeground(): Boolean = MainActivity.visible

    /// The working connection, for the live view's streams.
    fun connection(): Kadb? = kadb.get()

    /// Null when a short-lived client ran a shell line; else what stopped it.
    private fun shellProbe(host: String, port: Int): String? {
        val probe = Kadb.create(host, port, connectTimeout = 3000, socketTimeout = 6000)
        return try {
            if (probe.shell("echo ok").output.trim() == "ok") null else "unexpected answer"
        } catch (e: Exception) {
            e.javaClass.simpleName
        } finally {
            runCatching { probe.close() }
        }
    }

    override suspend fun provision(host: String): ProvisionReply = withContext(Dispatchers.IO) {
        if (hasImportedPrivateKey()) {
            return@withContext ProvisionReply("unimplemented", "Automatic key provisioning is disabled while an imported key is active")
        }
        // adbd reads the key store line "<base64> <comment>"; keep only the key
        // bytes from publicKey() and tag it so the injected key is identifiable.
        val keyLine = publicKey().substringBefore(' ') + " adb@opendash"
        // On "ok" the Dart layer connects again, and that decides.
        WifiCanProvisioner.provision(host, keyLine) {
            // A refusal is an answer; only an adbd that takes the key is
            // asked to run a line with it.
            AdbHandshake.probe(host, 5555, KadbCert.ensureReady().privateKeyPem, 3000, 6000).verdict != AdbHandshake.Verdict.REJECTED &&
                shellProbe(host, 5555) == null
        }
    }

    override suspend fun setScooterMode(host: String, mode: String): ProvisionReply = withContext(Dispatchers.IO) {
        WifiCanProvisioner.setScooterMode(host, mode)
    }

    override suspend fun shell(command: String): ShellReply = withContext(Dispatchers.IO) {
        val k = kadb.get() ?: throw AdbApiError("not_connected", "Not connected", null)
        try {
            val r = k.shell(command)
            ShellReply(r.allOutput, r.exitCode.toLong())
        } catch (e: Exception) {
            dropOnFailure(e, k)
            throw AdbApiError("connection_lost", describe(e), null)
        }
    }

    /// The file as a source that reports how much of it has been read: as
    /// the [before] bytes already sent of [total], for one of several files.
    private fun counting(file: File, before: Long = 0, total: Long = file.length(), watch: StallWatch? = null): ForwardingSource {
        var sent = before
        var lastPosted = before
        return object : ForwardingSource(file.source()) {
            override fun read(sink: Buffer, byteCount: Long): Long {
                if (cancelRequested) throw TransferCancelled()
                val n = super.read(sink, byteCount)
                if (n > 0) {
                    sent += n
                    watch?.lastMoved = System.nanoTime()
                    if (sent >= total) watch?.allSent = true
                    if (sent - lastPosted >= 256 * 1024 || sent == total) {
                        lastPosted = sent
                        val s = sent
                        scope.launch { runCatching { events.installProgress(s, total) } }
                    }
                }
                return n
            }
        }
    }

    override suspend fun push(localPath: String, remotePath: String) = withContext(Dispatchers.IO) {
        val k = kadb.get() ?: throw AdbApiError("not_connected", "Not connected", null)
        val file = File(localPath)
        cancelRequested = false
        val watch = StallWatch(k)
        try {
            awakeWifi { counting(file, watch = watch).use { k.push(it, remotePath, mode = 420, lastModifiedMs = file.lastModified()) } }
        } catch (e: Exception) {
            // A rider-requested stop isn't a failure: leave the connection up.
            if (cancelRequested) throw AdbApiError("cancelled", "Cancelled", null)
            if (watch.stalled) throw stalledError()
            dropOnFailure(e, k)
            throw AdbApiError("connection_lost", describe(e), null)
        } finally {
            watch.close()
        }
    }

    override suspend fun pull(remotePath: String, localPath: String) = withContext(Dispatchers.IO) {
        val k = kadb.get() ?: throw AdbApiError("not_connected", "Not connected", null)
        try {
            awakeWifi { k.pull(File(localPath), remotePath) }
        } catch (e: Exception) {
            File(localPath).delete()
            dropOnFailure(e, k)
            throw AdbApiError("connection_lost", describe(e), null)
        }
    }

    override suspend fun copyLog(remotePath: String, localPath: String, gzipCommand: String?): Long = withContext(Dispatchers.IO) {
        val k = kadb.get() ?: throw AdbApiError("not_connected", "Not connected", null)
        val posted = AtomicLong(0)
        val copy = LogCopy(STALL_MS, moved = { bytes ->
            // A few a second is all a line of text can show.
            val now = System.nanoTime()
            val last = posted.get()
            if (now - last > 200_000_000 && posted.compareAndSet(last, now)) scope.launch { runCatching { events.logProgress(bytes) } }
        })
        logCopy.set(copy)
        try {
            awakeWifi {
                copy.run(File(localPath), gunzip = gzipCommand != null) {
                    if (gzipCommand != null) {
                        val stream = k.open("exec:$gzipCommand")
                        LogCopy.Opened(stream.source.inputStream()) { stream.close() }
                    } else {
                        synced(k, remotePath)
                    }
                }
            }
        } catch (e: LogCopy.Cancelled) {
            throw AdbApiError("cancelled", "Cancelled", null)
        } catch (e: LogCopy.Stalled) {
            throw stalledError()
        } catch (e: LogCopy.BadGzip) {
            throw AdbApiError("bad_gzip", e.message, null)
        } catch (e: Exception) {
            dropOnFailure(e, k)
            throw AdbApiError("connection_lost", describe(e), null)
        } finally {
            logCopy.compareAndSet(copy, null)
        }
    }

    /// The file through adb's own copy, as a stream. Kadb writes what it
    /// receives, so a pipe turns that round.
    private fun synced(k: Kadb, remotePath: String): LogCopy.Opened {
        val stream = k.open("sync:")
        val pipe = Pipe(256 * 1024L)
        val failed = AtomicReference<Exception?>()
        thread(name = "log-sync", isDaemon = true) {
            try {
                AdbSyncStream(stream, emptySet()).recv(pipe.sink, remotePath)
            } catch (e: Exception) {
                failed.set(e)
            } finally {
                runCatching { pipe.sink.close() }
            }
        }
        val input = pipe.source.buffer().inputStream()
        return LogCopy.Opened(object : FilterInputStream(input) {
            override fun read(b: ByteArray, off: Int, len: Int): Int {
                val n = super.read(b, off, len)
                if (n < 0) failed.get()?.let { throw it }
                return n
            }
        }) {
            runCatching { pipe.cancel() }
            stream.close()
        }
    }

    override fun cancelLog() {
        logCopy.get()?.cancel()
    }

    override suspend fun install(apkPath: String, options: List<String>): String = withContext(Dispatchers.IO) {
        val k = kadb.get() ?: throw AdbApiError("not_connected", "Not connected", null)
        val file = File(apkPath)
        val total = file.length()
        cancelRequested = false
        val watch = StallWatch(k)
        val counting = counting(file, watch = watch)
        try {
            awakeWifi { counting.use { k.install(it, total, *options.toTypedArray()) } }
            "Success"
        } catch (e: TransferCancelled) {
            throw AdbApiError("cancelled", "Cancelled", null)
        } catch (e: IllegalStateException) {
            if (cancelRequested) throw AdbApiError("cancelled", "Cancelled", null)
            if (watch.stalled) throw stalledError()
            throw AdbApiError("install_failed", e.message ?: "Install failed", null)
        } catch (e: Exception) {
            if (cancelRequested) throw AdbApiError("cancelled", "Cancelled", null)
            if (watch.stalled) throw stalledError()
            dropOnFailure(e, k)
            throw AdbApiError("connection_lost", describe(e), null)
        } finally {
            watch.close()
        }
    }

    /// One install session for every piece of a split app, as `adb
    /// install-multiple` does: create, write each piece from a counting
    /// source, commit. A session left open by a failure is abandoned. The
    /// pieces go under neutral names: the file names are the rider's.
    override suspend fun installMultiple(apkPaths: List<String>, options: List<String>): String = withContext(Dispatchers.IO) {
        val k = kadb.get() ?: throw AdbApiError("not_connected", "Not connected", null)
        val files = apkPaths.map(::File)
        val total = files.sumOf { it.length() }
        cancelRequested = false
        val watch = StallWatch(k)
        var session: String? = null
        fun pm(vararg args: String): String = k.execCmd("package", *args).use { it.source.readUtf8() }
        try {
            val created = pm("install-create", "-S", total.toString(), *options.toTypedArray())
            val id = Regex("""\[(\d+)]""").find(created)?.groupValues?.get(1) ?: throw IllegalStateException(created.trim())
            session = id
            var before = 0L
            awakeWifi { files.forEachIndexed { i, f ->
                val said = k.execCmd("package", "install-write", "-S", f.length().toString(), id, "$i.apk", "-").use { stream ->
                    counting(f, before, total, watch).use { stream.sink.writeAll(it) }
                    stream.sink.flush()
                    stream.source.readUtf8()
                }
                if (!said.trim().startsWith("Success")) throw IllegalStateException(said.trim())
                before += f.length()
            } }
            val committed = pm("install-commit", id)
            session = null
            if (!committed.trim().startsWith("Success")) throw IllegalStateException(committed.trim())
            "Success"
        } catch (e: Exception) {
            if (!watch.stalled) session?.let { s -> runCatching { pm("install-abandon", s) } }
            when {
                e is TransferCancelled || cancelRequested -> throw AdbApiError("cancelled", "Cancelled", null)
                watch.stalled -> throw stalledError()
                e is IllegalStateException -> throw AdbApiError("install_failed", e.message ?: "Install failed", null)
                else -> {
                    dropOnFailure(e, k)
                    throw AdbApiError("connection_lost", describe(e), null)
                }
            }
        } finally {
            watch.close()
        }
    }

    override fun cancelTransfer() {
        cancelRequested = true
    }

    override fun disconnect() {
        synchronized(dial) { dial.incrementAndGet() }
        val old = kadb.getAndSet(null) ?: return
        scope.launch(Dispatchers.IO) { runCatching { old.close() } }
    }

    override fun publicKey(): String {
        val pem = KadbCert.ensureReady().privateKeyPem
        return AdbPubkey.line(pem, "opendash-companion")
    }

    override fun setPrivateKey(pem: String?) {
        disconnectNow()
        val imported = File(context.filesDir, "adbkey-imported")
        if (pem == null) {
            check(!imported.exists() || imported.delete()) { "Could not remove imported ADB key" }
        } else {
            val bytes = pem.trim().plus("\n").toByteArray(Charsets.UTF_8)
            // Parse before saving so a malformed import never replaces the
            // currently usable key.
            AdbPubkey.line(bytes, "opendash-imported")
            imported.writeBytes(bytes)
        }
        KadbCert.configure(OkioFilePrivateKeyStore(keyFile().toOkioPath()))
    }

    override fun hasImportedPrivateKey(): Boolean = File(context.filesDir, "adbkey-imported").isFile

    private fun keyFile(): File {
        val imported = File(context.filesDir, "adbkey-imported")
        return if (imported.isFile) imported else File(context.filesDir, "adbkey")
    }

    override fun inspectApk(path: String): ApkInfo? = ApkInspector.inspect(context.packageManager, path)

    override fun ownCertSha256(): List<String> = ApkInspector.ownCerts(context.packageManager, context.packageName)

    override fun canInstallOnPhone(): Boolean = context.packageManager.canRequestPackageInstalls()

    override fun openInstallPermission() {
        val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }

    override fun installOnPhone(apkPath: String) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", shareable(File(apkPath), "downloads"))
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    }

    override fun filesDir(): String = context.filesDir.path

    override fun shareFile(path: String, mimeType: String, subject: String) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", shareable(File(path), "reports"))
        val send = Intent(Intent.ACTION_SEND)
            .setType(mimeType)
            .putExtra(Intent.EXTRA_STREAM, uri)
            .putExtra(Intent.EXTRA_SUBJECT, subject)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        context.startActivity(Intent.createChooser(send, subject).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    override fun shareText(text: String, subject: String) {
        val send = Intent(Intent.ACTION_SEND)
            .setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, text)
            .putExtra(Intent.EXTRA_SUBJECT, subject)
        context.startActivity(Intent.createChooser(send, subject).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /// FileProvider serves only cacheDir/<dir>/. Dart's temp directory is
    /// code_cache, outside it, so a file from there is copied in first.
    private fun shareable(file: File, dir: String): File {
        val root = File(context.cacheDir, dir).canonicalFile
        if (file.canonicalPath.startsWith(root.path + File.separator)) return file
        root.mkdirs()
        root.listFiles()?.forEach { it.delete() }
        val out = File(root, file.name)
        file.copyTo(out, overwrite = true)
        return out
    }

    /// For the app's log: which exception it was, not only what it said.
    private fun describe(e: Exception): String = e.javaClass.simpleName + (e.message?.let { ": $it" } ?: "")

    /// A timeout leaves the socket open on a link that no longer answers, and
    /// every later call would wait out the long read timeout on it again.
    /// Only the connection [failed] on: a `reboot` that times out two minutes
    /// later must not close the one the rider has made since.
    private fun dropOnFailure(e: Exception, failed: Kadb) {
        if (kadb.get() !== failed) return
        if (e is InterruptedIOException || e.cause is InterruptedIOException || !failed.connectionCheck()) {
            if (kadb.compareAndSet(failed, null)) runCatching { failed.close() }
        }
    }

    private fun disconnectNow() {
        val k = kadb.getAndSet(null)
        runCatching { k?.close() }
    }

    private companion object {
        /// Long enough for one adb packet on a weak hotspot, short of the
        /// two minutes a rider would otherwise watch a frozen bar for.
        const val STALL_MS = 30_000L
    }
}
