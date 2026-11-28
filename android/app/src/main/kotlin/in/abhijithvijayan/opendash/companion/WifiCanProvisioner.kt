package `in`.abhijithvijayan.opendash.companion

import android.util.Base64
import io.grpc.Attributes
import io.grpc.EquivalentAddressGroup
import io.grpc.ManagedChannel
import io.grpc.NameResolver
import io.grpc.Status
import io.grpc.StatusException
import io.grpc.StatusRuntimeException
import io.grpc.okhttp.OkHttpChannelBuilder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import wifican.Wifican.Command
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.SocketAddress
import java.net.URI
import java.util.concurrent.TimeUnit
import wifican.WifiCanRpcGrpcKt

/// Injects this phone's adb public key into a scooter over the firmware's
/// unauthenticated `wifican` gRPC service (root, port 50005), next to the keys
/// already there, and restarts adbd only if it still doesn't accept us. Only
/// Gen 1 (MoveOS 3) heads implement `ExecuteADBCommand`; a Gen 2 / MoveOS 4
/// head answers UNIMPLEMENTED, which we surface so the caller can route it to
/// the sealed-scooter screen.
object WifiCanProvisioner {
    private const val PORT = 50005
    private const val CALL_DEADLINE_SECONDS = 10L

    private const val LEGACY_KEY_FILE = "/data/misc/adb/adbkeymoveos3_pub_prod"
    private const val ADB_KEYS_FILE = "/data/misc/adb/adb_keys"
    private const val STAGED_KEY_FILE = "/data/local/tmp/opendash_adb_keys"

    /// A shell script that leaves in [dest] every key now in [source] and
    /// [pubKeyLine], each once. The keys already there belong to the rider's
    /// other tools: a store holding only this phone's key locks those out.
    internal fun mergeKeysScript(pubKeyLine: String, source: String, dest: String): String = listOf(
        "T=$dest.new",
        // `echo` ends a last line that has no newline; `grep .` drops empty lines.
        "{ cat $source 2>/dev/null; echo; } | grep . > \$T",
        "grep -qF -- '${pubKeyLine.substringBefore(' ')}' \$T || echo '$pubKeyLine' >> \$T",
        "cat \$T > $dest",
        "rm -f \$T",
    ).joinToString("\n")

    /// [pubKeyLine] is the adb key store line to inject, e.g. "<base64> adb@opendash".
    /// [accepted] answers whether adbd takes this phone as it runs now.
    suspend fun provision(host: String, pubKeyLine: String, accepted: suspend () -> Boolean): ProvisionReply = withContext(Dispatchers.IO) {
        val channel = try {
            channel(host)
        } catch (e: Exception) {
            // Host/zone resolution failure — we never reached the service.
            return@withContext ProvisionReply("unreachable", e.message ?: e.javaClass.simpleName)
        }
        try {
            // 0. Capture the scootermode in effect before we touch it, so a later
            //    uninstall can restore it. Carried back in ProvisionReply.detail.
            val priorMode = exec(channel, "getprop persist.ola.security.scootermode").trim()

            // 1. Force manufacturing mode: keeps IPv4 5555/50005 open. Never set "cust".
            exec(channel, "setprop persist.ola.security.scootermode mfg")

            // 2. Pick the key route. A legacy (MoveOS 3) head keeps a dedicated key
            //    file; writing to it AND adb_keys is what that generation honours.
            //    A standard head has no such file: stage the keys and bind-mount
            //    them over /adb_keys. Either way the keys already in the store stay.
            val probe = exec(channel, "ls $LEGACY_KEY_FILE")
            val isLegacy = probe.contains("adbkeymoveos3_pub_prod") &&
                !probe.contains("No such file", ignoreCase = true)

            if (isLegacy) {
                exec(channel, "echo $pubKeyLine>$LEGACY_KEY_FILE")
                exec(channel, mergeKeysScript(pubKeyLine, ADB_KEYS_FILE, ADB_KEYS_FILE))
            } else {
                // /adb_keys is read through whatever is mounted on it now: the
                // ROM's own file, another tool's, or this staged file from before.
                exec(channel, mergeKeysScript(pubKeyLine, "/adb_keys", STAGED_KEY_FILE))
                exec(channel, "cmp -s /adb_keys $STAGED_KEY_FILE || { umount -l /adb_keys; mount --bind $STAGED_KEY_FILE /adb_keys; }")
            }

            // 3. adbd reads the key store at each sign-in, so it may take this
            //    phone already. Restarting it drops every other adb session, so
            //    that happens only when it is needed.
            exec(channel, "setprop persist.adb.tcp.port 5555")
            exec(channel, "setprop service.adb.tcp.port 5555")
            if (accepted()) return@withContext ProvisionReply("ok", priorMode)

            //    `stop adbd; start adbd` leaves adbd in USB mode on these heads and
            //    never rebinds 5555, so `adb connect :5555` is refused. Instead ask
            //    init to re-exec adbd via ctl.restart, so it re-reads
            //    service.adb.tcp.port and listens on TCP.
            exec(channel, "setprop ctl.restart adbd")

            // Best-effort wait for adbd to come back LISTENing on 5555 before we
            // return. Port 5555 is hex 15B3; socket state 0A is LISTEN, so the
            // grep counts listening sockets on that port across tcp/tcp6. A count
            // >= 1 (any digit 1-9 in the output) means adbd is up; if it never
            // appears we still proceed — the Dart layer re-runs connect and is the
            // real gate, this wait only smooths the timing.
            for (i in 0 until 8) {
                delay(1000)
                val out = exec(channel, "cat /proc/net/tcp /proc/net/tcp6 | grep -c -iE :15B3.*0A")
                if (out.trim().any { it in '1'..'9' }) break
            }

            ProvisionReply("ok", priorMode)
        } catch (e: StatusException) {
            ProvisionReply(outcomeFor(e.status), e.message)
        } catch (e: StatusRuntimeException) {
            ProvisionReply(outcomeFor(e.status), e.message)
        } catch (e: Exception) {
            ProvisionReply("failed", e.message ?: e.javaClass.simpleName)
        } finally {
            runCatching { channel.shutdownNow() }
        }
    }

    /// Sets `persist.ola.security.scootermode` to [mode] over the same gRPC
    /// service, mapping the outcome exactly as [provision] does.
    suspend fun setScooterMode(host: String, mode: String): ProvisionReply = withContext(Dispatchers.IO) {
        val channel = try {
            channel(host)
        } catch (e: Exception) {
            return@withContext ProvisionReply("unreachable", e.message ?: e.javaClass.simpleName)
        }
        try {
            exec(channel, "setprop persist.ola.security.scootermode $mode")
            ProvisionReply("ok", null)
        } catch (e: StatusException) {
            ProvisionReply(outcomeFor(e.status), e.message)
        } catch (e: StatusRuntimeException) {
            ProvisionReply(outcomeFor(e.status), e.message)
        } catch (e: Exception) {
            ProvisionReply("failed", e.message ?: e.javaClass.simpleName)
        } finally {
            runCatching { channel.shutdownNow() }
        }
    }

    private fun outcomeFor(status: Status): String = when (status.code) {
        Status.Code.UNIMPLEMENTED -> "unimplemented"
        Status.Code.UNAVAILABLE, Status.Code.DEADLINE_EXCEEDED -> "unreachable"
        else -> "failed"
    }

    /// Runs one shell command via ExecuteADBCommand and returns its output.
    ///
    /// ExecuteADBCommand is NOT a shell: it splits cmd_msg on whitespace and
    /// execs the tokens directly (and already runs as root). So anything with
    /// spaces, pipes or redirects is base64-wrapped and handed to `sh -c` as a
    /// single token, with every space written as `${IFS}` for sh to expand.
    private suspend fun exec(channel: ManagedChannel, command: String): String {
        val b64 = Base64.encodeToString(command.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
        val wrapped = "echo -n '$b64'|base64 -d|sh".replace(" ", "\${IFS}")
        val cmdMsg = "sh -c $wrapped"

        val stub = WifiCanRpcGrpcKt.WifiCanRpcCoroutineStub(channel)
            .withDeadlineAfter(CALL_DEADLINE_SECONDS, TimeUnit.SECONDS)
        val response = stub.executeADBCommand(Command.newBuilder().setCmdMsg(cmdMsg).build())
        return response.statusMsg ?: ""
    }

    /// Builds a plaintext gRPC channel to [host]:50005.
    ///
    /// The host may be a scoped IPv6 link-local such as `fe80::1%wlan0`. gRPC's
    /// default DNS name resolver mangles the `%zone` when it parses the target
    /// as a URI, so we resolve the host ourselves with the same
    /// `InetAddress.getByName` the adb/kadb path uses (which keeps the scope id
    /// as a scoped Inet6Address) and hand gRPC the already-resolved address
    /// through a fixed name resolver, bypassing URI parsing entirely.
    private fun channel(host: String): ManagedChannel {
        val address = InetSocketAddress(InetAddress.getByName(host), PORT)
        return OkHttpChannelBuilder.forTarget("fixed:///opendash")
            .nameResolverFactory(FixedAddressResolverFactory(address))
            .usePlaintext()
            .executor(Dispatchers.IO.asExecutor())
            .build()
    }

    /// A one-address name resolver: gRPC gets exactly the [SocketAddress] we
    /// resolved, so it never re-parses a zoned IPv6 literal.
    private class FixedAddressResolverFactory(
        private val address: SocketAddress,
    ) : NameResolver.Factory() {
        override fun getDefaultScheme(): String = "fixed"

        override fun newNameResolver(targetUri: URI, args: NameResolver.Args): NameResolver =
            object : NameResolver() {
                override fun getServiceAuthority(): String = "opendash-scooter"

                override fun start(listener: Listener2) {
                    listener.onResult(
                        ResolutionResult.newBuilder()
                            .setAddresses(listOf(EquivalentAddressGroup(address)))
                            .setAttributes(Attributes.EMPTY)
                            .build(),
                    )
                }

                override fun shutdown() {}
            }
    }
}
