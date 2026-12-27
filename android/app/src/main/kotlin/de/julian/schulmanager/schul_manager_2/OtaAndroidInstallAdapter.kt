package de.julian.schulmanager.schul_manager_2

import android.content.Context
import android.content.IntentSender
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import java.io.Closeable

/**
 * Owns an uncommitted Android PackageInstaller session. The caller must keep
 * its explicit user action and workspace reservation active. No channel/UI
 * invokes this adapter yet. No source permission is requested by this code.
 *
 * A successful commit only submits the session to Android. The platform's
 * confirmation and final status are separate; never report commit as install.
 */
internal class OtaPreparedAndroidInstall internal constructor(
    private val installer: PackageInstaller,
    val sessionId: Int
) : Closeable {
    private var state = State.prepared
    private enum class State { prepared, submitted, closed }

    @Synchronized
    fun submit(confirmationStatus: IntentSender): Boolean {
        if (state != State.prepared) return false
        try {
            installer.openSession(sessionId).use { session ->
                session.commit(confirmationStatus)
                state = State.submitted
            }
            return true
        } catch (_: Exception) {
            close()
            return false
        }
    }

    /** Abandon only an unsubmitted session. The OS owns a submitted session
     * and will report user confirmation/cancellation to the status receiver. */
    @Synchronized
    override fun close() {
        if (state != State.prepared) return
        state = State.closed
        try {
            installer.abandonSession(sessionId)
        } catch (_: Exception) {
            // The session may already have expired or been removed by Android.
        }
    }
}

internal sealed class OtaAndroidPreparation {
    data class Ready(val prepared: OtaPreparedAndroidInstall) : OtaAndroidPreparation()
    data class Rejected(val status: String) : OtaAndroidPreparation()
}

internal object OtaAndroidInstallAdapter {
    /**
     * Stages bytes inside the normal Android package installer, not a shared
     * directory. This does not commit, show confirmation or modify the app.
     * Call off the UI thread after an explicit user action.
     */
    fun prepare(context: Context, path: String, expectedBytes: Long,
                expectedDigest: String, build: Long, versionName: String,
                installedBuild: Long, cancelled: () -> Boolean): OtaAndroidPreparation {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O)
            return OtaAndroidPreparation.Rejected("unsupported")
        if (cancelled()) return OtaAndroidPreparation.Rejected("cancelled")
        try {
            if (!context.packageManager.canRequestPackageInstalls())
                return OtaAndroidPreparation.Rejected("sourcePermissionRequired")
        } catch (_: Exception) {
            return OtaAndroidPreparation.Rejected("sourcePermissionRequired")
        }
        return OtaPackageInspection.withVerifiedApk(
            context, path, expectedBytes, expectedDigest, build, versionName, installedBuild,
            rejected = { OtaAndroidPreparation.Rejected(it) }
        ) { apk ->
            if (cancelled()) return@withVerifiedApk OtaAndroidPreparation.Rejected("cancelled")
            val installer = context.packageManager.packageInstaller
            // A recreated Activity cannot see the previous handoff object.
            // Never submit again while Android owns its confirmed session.
            if (installer.mySessions.any {
                    it.isSealed && it.appPackageName == context.packageName
                }) return@withVerifiedApk OtaAndroidPreparation.Rejected("busy")
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(OtaPackageInspection.expectedPackage)
            params.setSize(expectedBytes)
            params.setInstallReason(PackageManager.INSTALL_REASON_USER)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                params.setPackageSource(PackageInstaller.PACKAGE_SOURCE_DOWNLOADED_FILE)
            }
            val sessionId = installer.createSession(params)
            val prepared = OtaPreparedAndroidInstall(installer, sessionId)
            var retained = false
            try {
                val copied = installer.openSession(sessionId).use { session ->
                    apk.inputStream().buffered().use { input ->
                        session.openWrite("base.apk", 0, expectedBytes).use { output ->
                            val verified = OtaVerifiedStream.copy(input, output,
                                expectedBytes, expectedDigest, cancelled)
                            if (verified) session.fsync(output)
                            verified
                        }
                    }
                }
                if (!copied || cancelled()) {
                    OtaAndroidPreparation.Rejected(if (cancelled()) "cancelled" else "integrityFailed")
                } else {
                    retained = true
                    OtaAndroidPreparation.Ready(prepared)
                }
            } finally {
                if (!retained) prepared.close()
            }
        }
    }
}
