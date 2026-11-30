package com.jarvis.flutter.channels

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import android.os.Environment
import android.os.StatFs
import com.jarvis.flutter.util.ChannelResponse
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class DeviceInfoChannel(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.jarvis.flutter/device_info"

        fun register(messenger: BinaryMessenger, context: Context): DeviceInfoChannel {
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            val handler = DeviceInfoChannel(context)
            channel.setMethodCallHandler(handler)
            return handler
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDeviceInfo" -> result.success(ChannelResponse.success(getDeviceInfo()))
            "getMemoryInfo" -> result.success(ChannelResponse.success(getMemoryInfo()))
            "getStorageInfo" -> result.success(ChannelResponse.success(getStorageInfo()))
            else -> result.notImplemented()
        }
    }

    private fun getDeviceInfo(): Map<String, Any?> {
        val nothingVersion = getSystemProperty("ro.nothing.version")
            ?: getSystemProperty("ro.nothing.os.version")

        return mapOf(
            "model" to Build.MODEL,
            "manufacturer" to Build.MANUFACTURER,
            "brand" to Build.BRAND,
            "device" to Build.DEVICE,
            "product" to Build.PRODUCT,
            "hardware" to Build.HARDWARE,
            "board" to Build.BOARD,
            "android_version" to Build.VERSION.RELEASE,
            "sdk_version" to Build.VERSION.SDK_INT,
            "display_build" to Build.DISPLAY,
            "fingerprint" to Build.FINGERPRINT,
            "supported_abis" to Build.SUPPORTED_ABIS.toList(),
            "nothing_os_version" to nothingVersion,
            "is_nothing_phone" to (Build.MANUFACTURER.equals("Nothing", ignoreCase = true) ||
                    Build.BRAND.equals("Nothing", ignoreCase = true) ||
                    nothingVersion != null)
        )
    }

    private fun getMemoryInfo(): Map<String, Any?> {
        val actManager = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        val memInfo = ActivityManager.MemoryInfo()
        actManager.getMemoryInfo(memInfo)

        val totalMb = memInfo.totalMem / (1024 * 1024)
        val availMb = memInfo.availMem / (1024 * 1024)
        val usedMb = totalMb - availMb
        val usedPercent = if (totalMb > 0) ((usedMb.toDouble() / totalMb.toDouble()) * 100.0) else 0.0

        return mapOf(
            "total_ram_mb" to totalMb,
            "available_ram_mb" to availMb,
            "used_ram_mb" to usedMb,
            "used_percent" to Math.round(usedPercent * 10.0) / 10.0,
            "is_low_memory" to memInfo.lowMemory,
            "threshold_mb" to (memInfo.threshold / (1024 * 1024))
        )
    }

    private fun getStorageInfo(): Map<String, Any?> {
        return try {
            val path = Environment.getDataDirectory()
            val stat = StatFs(path.path)
            val blockSize = stat.blockSizeLong
            val totalBlocks = stat.blockCountLong
            val availableBlocks = stat.availableBlocksLong

            val totalBytes = totalBlocks * blockSize
            val availBytes = availableBlocks * blockSize
            val usedBytes = totalBytes - availBytes

            val totalGb = Math.round((totalBytes.toDouble() / (1024.0 * 1024.0 * 1024.0)) * 10.0) / 10.0
            val availGb = Math.round((availBytes.toDouble() / (1024.0 * 1024.0 * 1024.0)) * 10.0) / 10.0
            val usedGb = Math.round((usedBytes.toDouble() / (1024.0 * 1024.0 * 1024.0)) * 10.0) / 10.0

            mapOf(
                "total_gb" to totalGb,
                "available_gb" to availGb,
                "used_gb" to usedGb,
                "path" to path.path
            )
        } catch (e: Exception) {
            mapOf("error" to (e.message ?: "Could not query storage"))
        }
    }

    private fun getSystemProperty(key: String): String? {
        return try {
            val c = Class.forName("android.os.SystemProperties")
            val get = c.getMethod("get", String::class.java)
            val value = get.invoke(null, key) as? String
            if (!value.isNullOrBlank()) value else null
        } catch (_: Exception) {
            null
        }
    }
}

