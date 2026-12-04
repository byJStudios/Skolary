package de.julian.schulmanager.schul_manager_2

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import java.io.File

/** Android remains the final installer/verifier. Only the exact checked private APK
 * is made available to a caller; the temporary copy is removed on every exit. */
internal object OtaPackageInspection {
    const val expectedPackage = "de.julian.schulmanager.schul_manager_2"
    const val maxBytes = 1024L * 1024 * 1024

    @Suppress("DEPRECATION")
    private fun version(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode
        else info.versionCode.toLong()

    @Suppress("DEPRECATION")
    private fun signingCertificates(info: PackageInfo): List<String> {
        val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
            info.signingInfo?.apkContentsSigners else info.signatures
        return signatures?.map {
            OtaVerifiedStream.digest(it.toByteArray())
        }?.sorted() ?: emptyList()
    }

    fun inspect(context: Context, path: String, expectedBytes: Long,
                expectedDigest: String, build: Long, versionName: String,
                installedBuild: Long): String =
        withVerifiedApk(context, path, expectedBytes, expectedDigest, build,
            versionName, installedBuild, rejected = { it }, use = { "compatible" })

    fun <T> withVerifiedApk(
        context: Context, path: String, expectedBytes: Long, expectedDigest: String,
        build: Long, versionName: String, installedBuild: Long,
        rejected: (String) -> T, use: (File) -> T
    ): T {
        if (context.packageName != expectedPackage ||
            !OtaVerifiedStream.validExpectation(expectedBytes, expectedDigest) ||
            build <= installedBuild || installedBuild < 1 ||
            !versionName.matches(Regex("[0-9]+\\.[0-9]+\\.[0-9]+"))) return rejected("invalid")
        return try {
            val rawRoot = File(context.filesDir, "skolary_updates_v1/staging").absoluteFile
            val root = rawRoot.canonicalFile
            val raw = File(path).absoluteFile
            val parent = raw.parentFile ?: return rejected("invalid")
            val file = raw.canonicalFile
            if (raw.name != "verified.bin" || !parent.name.startsWith("skolary-ota-") ||
                (parent.parentFile != rawRoot && parent.parentFile != root) ||
                parent.canonicalFile != File(root, parent.name) ||
                file != File(File(root, parent.name), "verified.bin") ||
                !file.isFile || file.length() != expectedBytes) return rejected("integrityFailed")
            val inspection = File.createTempFile("skolary-inspect-", ".apk", context.cacheDir)
            try {
                val verified = file.inputStream().buffered().use { input ->
                    inspection.outputStream().buffered().use { output ->
                        OtaVerifiedStream.copy(input, output, expectedBytes, expectedDigest)
                    }
                }
                if (!verified) return rejected("integrityFailed")
                val manager = context.packageManager
                val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                    PackageManager.GET_SIGNING_CERTIFICATES else PackageManager.GET_SIGNATURES
                @Suppress("DEPRECATION")
                val current = manager.getPackageInfo(context.packageName, flags)
                @Suppress("DEPRECATION")
                val proposed = manager.getPackageArchiveInfo(inspection.path, flags)
                    ?: return rejected("invalid")
                if (proposed.packageName != expectedPackage) return rejected("packageMismatch")
                if (version(current) != installedBuild || version(proposed) != build ||
                    version(proposed) <= version(current) || proposed.versionName != versionName)
                    return rejected("versionMismatch")
                val installed = signingCertificates(current)
                val candidate = signingCertificates(proposed)
                if (installed.size != 1 || candidate != installed) return rejected("signerMismatch")
                use(inspection)
            } finally {
                inspection.delete()
            }
        } catch (_: Exception) {
            rejected("unavailable")
        }
    }
}
