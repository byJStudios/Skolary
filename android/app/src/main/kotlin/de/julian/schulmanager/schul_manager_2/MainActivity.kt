package de.julian.schulmanager.schul_manager_2

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val requestCode = 0x5341
    private var channel: MethodChannel? = null
    private var otaInspectionChannel: MethodChannel? = null
    private var productDeviceChannel: MethodChannel? = null
    private var otaInspectionBusy = false
    private var otaHandoff: OtaAndroidHandoff? = null
    private var otaInstallChannel: MethodChannel? = null
    private var picker: MethodChannel.Result? = null
    private var selection: Pair<String, Uri>? = null
    private var writing = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        productDeviceChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "jstudios/skolary/product_device"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "diagnostics") {
                    result.success(productDiagnostics())
                } else if (call.method != "model") result.notImplemented()
                else {
                    val model = (android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL).trim()
                    result.success(if (model.matches(Regex("[A-Za-z0-9][A-Za-z0-9 ._()+/-]{0,79}"))) model else "Android")
                }
            }
        }
        otaInspectionChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "jstudios/skolary/ota_inspection"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method != "inspectAndroid") {
                    result.notImplemented()
                } else if (otaInspectionBusy) {
                    result.success("busy")
                } else {
                    val path = call.argument<String>("path")
                    val digest = call.argument<String>("sha256")
                    val bytes = call.argument<Number>("bytes")?.toLong()
                    val build = call.argument<Number>("build")?.toLong()
                    val installed = call.argument<Number>("installedBuild")?.toLong()
                    val version = call.argument<String>("version")
                    if (path == null || digest == null || bytes == null ||
                        build == null || installed == null || version == null) {
                        result.success("invalid")
                    } else {
                        val context = applicationContext
                        otaInspectionBusy = true
                        Thread {
                            val status = OtaPackageInspection.inspect(
                                context, path, bytes, digest, build, version, installed)
                            runOnUiThread {
                                otaInspectionBusy = false
                                if (otaInspectionChannel != null) result.success(status)
                            }
                        }.start()
                    }
                }
            }
        }
        if (BuildConfig.SKOLARY_OTA_INSTALL_HANDOFF) {
            val handoff = OtaAndroidHandoff(this)
            otaHandoff = handoff
            android.util.Log.i("SkolaryOTA", "handoff_channel_registered")
            otaInstallChannel = MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                "jstudios/skolary/ota_install"
            ).also { channel -> channel.setMethodCallHandler(handoff::handle) }
        }
        channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "de.julian.schulmanager/save_document"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "choose" -> {
                        val name = call.argument<String>("name")
                        val mime = call.argument<String>("mime")
                        if (picker != null || selection != null || writing) {
                            result.error("BUSY", "A save is already active.", null)
                        } else if (name == null || !name.matches(Regex("[A-Za-z0-9._-]{1,180}")) ||
                            (mime !in setOf("application/pdf", "application/zip", "application/octet-stream") &&
                                !(mime == "application/json" && name.endsWith(".skolaryshare")))) {
                            result.error("INVALID", "Invalid document.", null)
                        } else {
                            picker = result
                            try {
                                startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = mime
                                    putExtra(Intent.EXTRA_TITLE, name)
                                    addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                                }, requestCode)
                            } catch (_: Exception) {
                                picker = null
                                result.error("PICKER", "Save dialog unavailable.", null)
                            }
                        }
                    }
                    "write" -> {
                        val selected = selection
                        val token = call.argument<String>("token")
                        val bytes = call.argument<ByteArray>("bytes")
                        if (selected == null || token != selected.first || writing ||
                            bytes == null || bytes.isEmpty()) {
                            result.error("INVALID", "No valid save destination.", null)
                        } else {
                            selection = null
                            writing = true
                            val resolver = applicationContext.contentResolver
                            // I/O is off the UI thread, including provider close.
                            Thread {
                                val ok = try {
                                    val stream = resolver.openOutputStream(selected.second, "wt")
                                        ?: throw IllegalStateException("Output unavailable")
                                    stream.use { it.write(bytes); it.flush() }
                                    true
                                } catch (_: Exception) {
                                    false
                                }
                                runOnUiThread {
                                    writing = false
                                    if (ok) result.success(true)
                                    else result.error("WRITE", "Document could not be saved.", null)
                                }
                            }.start()
                        }
                    }
                    "discard" -> {
                        if (selection?.first == call.argument<String>("token")) selection = null
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        if (BuildConfig.SKOLARY_OTA_INSTALL_HANDOFF) OtaReplacement.onVisible(this)
        otaHandoff?.setResumed(true)
    }

    override fun onPause() {
        otaHandoff?.setResumed(false)
        super.onPause()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != this.requestCode) return
        val pending = picker ?: return
        picker = null
        if (resultCode != Activity.RESULT_OK) {
            pending.success(null)
            return
        }
        val uri = data?.data
        if (uri == null || uri.scheme != "content") {
            pending.error("INVALID", "Invalid document destination.", null)
            return
        }
        val token = UUID.randomUUID().toString()
        selection = token to uri
        pending.success(token)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        productDeviceChannel?.setMethodCallHandler(null)
        productDeviceChannel = null
        otaInstallChannel?.setMethodCallHandler(null)
        otaInstallChannel = null
        otaHandoff?.close()
        otaHandoff = null
        otaInspectionChannel?.setMethodCallHandler(null)
        otaInspectionChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        picker?.success(null)
        picker = null
        selection = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
