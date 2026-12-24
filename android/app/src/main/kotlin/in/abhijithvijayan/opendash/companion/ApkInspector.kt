package `in`.abhijithvijayan.opendash.companion

import android.content.pm.PackageManager
import java.io.ByteArrayInputStream
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate

/// Package, version, name and signer certificates (SHA-256) of an APK file.
object ApkInspector {
    fun inspect(pm: PackageManager, path: String): ApkInfo? {
        // On older Android (seen on 10), a file (not an installed app) gets its
        // signers read only for GET_SIGNATURES: GET_SIGNING_CERTIFICATES alone
        // left signingInfo null, and every release read as unsigned. Either
        // way Android verifies the signature first: a tampered file has none.
        @Suppress("DEPRECATION")
        val info = pm.getPackageArchiveInfo(path, PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES)
            ?: return null
        val signing = info.signingInfo
        @Suppress("DEPRECATION")
        val certs = when {
            signing == null -> info.signatures?.toList().orEmpty()
            signing.hasMultipleSigners() -> signing.apkContentsSigners.toList()
            else -> signing.signingCertificateHistory.toList()
        }
        val sha = certs.map { sig ->
            MessageDigest.getInstance("SHA-256").digest(sig.toByteArray()).joinToString("") { "%02x".format(it) }
        }
        // The history runs from the first key to the one in use now.
        val signer = certs.lastOrNull()?.let { runCatching { commonName(it.toByteArray()) }.getOrNull() }
        val label = info.applicationInfo?.let { ai ->
            // An archive's resources are found only through its path.
            ai.sourceDir = path
            ai.publicSourceDir = path
            runCatching { pm.getApplicationLabel(ai).toString() }.getOrNull()
        }?.trim()?.takeIf { it.isNotEmpty() && it != info.packageName }
        return ApkInfo(info.packageName, info.versionName ?: "", info.longVersionCode, sha, label, signer)
    }

    /// The certificates (SHA-256) an installed package is signed with, empty
    /// when Android gives none. Read from the installed package, not its file.
    fun ownCerts(pm: PackageManager, pkg: String): List<String> {
        val signing = pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES).signingInfo ?: return emptyList()
        val certs = if (signing.hasMultipleSigners()) signing.apkContentsSigners else signing.signingCertificateHistory
        return certs.orEmpty().map { sig ->
            MessageDigest.getInstance("SHA-256").digest(sig.toByteArray()).joinToString("") { "%02x".format(it) }
        }
    }

    /// The CN of a DER certificate's subject, null when it has none.
    private fun commonName(der: ByteArray): String? {
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(der)) as X509Certificate
        return cnOf(cert.subjectX500Principal.name)
    }

    /// The CN of an RFC 2253 name ("CN=Jane,O=Example"), null when it has
    /// none. Android has no javax.naming, so the name is split here.
    fun cnOf(rfc2253: String): String? {
        val parts = mutableListOf<String>()
        val cur = StringBuilder()
        var escaped = false
        for (c in rfc2253) {
            when {
                escaped -> { cur.append(c); escaped = false }
                c == '\\' -> escaped = true
                c == ',' || c == '+' -> { parts.add(cur.toString()); cur.clear() }
                else -> cur.append(c)
            }
        }
        parts.add(cur.toString())
        return parts.firstOrNull { it.trim().startsWith("CN=", ignoreCase = true) }
            ?.trim()?.substring(3)?.trim()?.removeSurrounding("\"")?.takeIf { it.isNotEmpty() }
    }
}
