package de.julian.schulmanager.schul_manager_2

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

/** One explicit foreground self-update. No privileged installer, no
 * automatic permission changes. A submitted session is owned by Android. */
internal class OtaAndroidHandoff(private val activity: Activity) {
    private var resumed = false
    private var closed = false
    private var work: Attempt? = null
    private val handler = Handler(Looper.getMainLooper())

    private class Attempt(val result: MethodChannel.Result) {
        val cancelled = AtomicBoolean(false)
        var prepared: OtaPreparedAndroidInstall? = null
        var receiver: BroadcastReceiver? = null
        var callback: PendingIntent? = null
        var submitted = false
        var confirmationOpened = false
        var deadline: Runnable? = null
    }

    fun setResumed(value: Boolean) {
        resumed = value
        val current = work ?: return
        if (!value && !current.submitted) current.cancelled.set(true)
        if (value && current.submitted) {
            handler.postDelayed({
                if (work === current && resumed && current.submitted &&
                    sessionEnded(current)) finish(current, "ended")
            }, 1200)
        }
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "sourcePermission" -> result.success(
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) "unsupported"
                else if (activity.packageManager.canRequestPackageInstalls()) "allowed"
                else "sourcePermissionRequired")
            "openSourceSettings" -> {
                if (closed || !resumed || work != null ||
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    result.success(false)
                    return
                }
                try {
                    activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:" + activity.packageName)))
                    result.success(true)
                } catch (_: Exception) { result.success(false) }
            }
            "installAndroid" -> install(call, result)
            "cancelAndroid" -> {
                val current = work
                if (current == null) result.success(true)
                else if (!current.submitted) {
                    current.cancelled.set(true)
                    result.success(true)
                } else {
                    val abandoned = abandonSubmitted(current)
                    if (abandoned) finish(current, "cancelled")
                    result.success(abandoned)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun install(call: MethodCall, result: MethodChannel.Result) {
        if (closed || !resumed || work != null) {
            android.util.Log.i("SkolaryOTA", "handoff_rejected: resumed=" + resumed + " closed=" + closed + " busy=" + (work != null))
            result.success("busy")
            return
        }
        val path = call.argument<String>("path")
        val digest = call.argument<String>("sha256")
        val bytes = call.argument<Number>("bytes")?.toLong()
        val build = call.argument<Number>("build")?.toLong()
        val installed = call.argument<Number>("installedBuild")?.toLong()
        val version = call.argument<String>("version")
        if (path == null || digest == null || bytes == null ||
            build == null || installed == null || version == null) {
            result.success("invalid")
            return
        }
        val attempt = Attempt(result)
        work = attempt
        val context = activity.applicationContext
        Thread {
            val preparation = OtaAndroidInstallAdapter.prepare(context,
                path, bytes, digest, build, version, installed, attempt.cancelled::get)
            activity.runOnUiThread {
                if (preparation is OtaAndroidPreparation.Ready) {
                    if (closed || work !== attempt || !resumed || attempt.cancelled.get()) {
                        preparation.prepared.close()
                        finish(attempt, "cancelled")
                    } else {
                        attempt.prepared = preparation.prepared
                        submit(attempt)
                    }
                } else if (preparation is OtaAndroidPreparation.Rejected) {
                    finish(attempt, preparation.status)
                }
            }
        }.start()
    }

    private fun submit(attempt: Attempt) {
        val prepared = attempt.prepared ?: return finish(attempt, "unavailable")
        val action = activity.packageName + ".OTA_STATUS." + UUID.randomUUID().toString()
        val receiver = object : BroadcastReceiver() {
            @Suppress("DEPRECATION")
            override fun onReceive(context: Context, intent: Intent) {
                if (closed || work !== attempt || intent.action != action ||
                    intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1) != prepared.sessionId) return
                val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, Int.MIN_VALUE)
                android.util.Log.i("SkolaryOTA", "session_status id=" + prepared.sessionId + " code=" + status)
                when (status) {
                    PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                        if (attempt.confirmationOpened) return
                        if (!resumed) {
                            if (abandonSubmitted(attempt)) finish(attempt, "cancelled")
                            return
                        }
                        val confirm = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU)
                            intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                        else intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                        if (confirm == null) {
                            if (abandonSubmitted(attempt)) finish(attempt, "unavailable")
                            return
                        }
                        try {
                            activity.startActivity(confirm)
                            attempt.confirmationOpened = true
                            android.util.Log.i("SkolaryOTA", "handoff_confirmation_opened")
                        } catch (_: Exception) {
                            if (abandonSubmitted(attempt)) finish(attempt, "unavailable")
                        }
                    }
                    PackageInstaller.STATUS_SUCCESS -> finish(attempt, "completed")
                    PackageInstaller.STATUS_FAILURE_ABORTED -> finish(attempt, "cancelled")
                    else -> finish(attempt, "failed")
                }
            }
        }
        try {
            attempt.receiver = receiver
            ContextCompat.registerReceiver(activity, receiver, IntentFilter(action),
                ContextCompat.RECEIVER_NOT_EXPORTED)
            val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
            val callback = PendingIntent.getBroadcast(activity, prepared.sessionId,
                Intent(action).setPackage(activity.packageName), flags)
            attempt.callback = callback
            attempt.submitted = prepared.submit(callback.intentSender)
            if (!attempt.submitted) {
                finish(attempt, "failed")
            } else {
                android.util.Log.i("SkolaryOTA", "session_submitted id=" + prepared.sessionId)
                // A missing callback before confirmation must not leave the
                // old workspace locked forever. Only release after the OS
                // accepts abandonment or the session no longer exists.
                val deadline = Runnable {
                    if (work === attempt && !attempt.confirmationOpened &&
                        abandonSubmitted(attempt)) finish(attempt, "unavailable")
                }
                attempt.deadline = deadline
                handler.postDelayed(deadline, 30000)
            }
        } catch (_: Exception) {
            finish(attempt, "unavailable")
        }
    }

    private fun sessionEnded(attempt: Attempt): Boolean = try {
        val id = attempt.prepared?.sessionId
        id != null && activity.packageManager.packageInstaller.getSessionInfo(id) == null
    } catch (_: Exception) { false }

    private fun abandonSubmitted(attempt: Attempt): Boolean = try {
        val id = attempt.prepared?.sessionId ?: throw IllegalStateException()
        activity.packageManager.packageInstaller.abandonSession(id)
        true
    } catch (_: Exception) { sessionEnded(attempt) }

    private fun finish(attempt: Attempt, status: String) {
        if (work !== attempt) return
        android.util.Log.i("SkolaryOTA", "handoff_result: " + status)
        work = null
        attempt.cancelled.set(true)
        attempt.deadline?.let { handler.removeCallbacks(it) }
        attempt.receiver?.let { try { activity.unregisterReceiver(it) } catch (_: Exception) {} }
        attempt.callback?.cancel()
        attempt.prepared?.close()
        if (!closed) attempt.result.success(status)
    }

    fun close() {
        closed = true
        val attempt = work ?: return
        // Activity teardown is not a user cancellation after OS confirmation.
        if (attempt.submitted && !attempt.confirmationOpened) abandonSubmitted(attempt)
        finish(attempt, "cancelled")
    }
}
