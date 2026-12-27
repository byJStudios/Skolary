package de.julian.schulmanager.schul_manager_2

import android.app.ActivityManager
import android.content.Context
import android.os.Build

internal fun Context.productDiagnostics(): Map<String, Any> {
    val info = ActivityManager.MemoryInfo()
    val data = mutableMapOf<String, Any>(
        "manufacturer" to Build.MANUFACTURER,
        "product" to Build.PRODUCT,
        "os" to "Android ${Build.VERSION.RELEASE}",
        "api" to Build.VERSION.SDK_INT,
        "architecture" to Build.SUPPORTED_ABIS.joinToString(" / ")
    )
    if (Build.VERSION.SDK_INT >= 31) {
        val soc = Build.SOC_MODEL
        if (soc != Build.UNKNOWN) data["cpu"] = soc
    }
    runCatching {
        (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(info)
        data["ramMiB"] = (info.totalMem / 1048576L).toInt()
    }
    return data
}
