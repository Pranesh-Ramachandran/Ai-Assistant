package com.jarvis.flutter.channels

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.ContextCompat
import com.jarvis.flutter.util.ChannelResponse
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class PermissionsChannel(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.jarvis.flutter/permissions"

        fun register(messenger: BinaryMessenger, context: Context): PermissionsChannel {
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            val handler = PermissionsChannel(context)
            channel.setMethodCallHandler(handler)
            return handler
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkPermission" -> {
                val perm = call.argument<String>("permission") ?: ""
                val granted = ContextCompat.checkSelfPermission(context, perm) == PackageManager.PERMISSION_GRANTED
                result.success(ChannelResponse.success(mapOf("permission" to perm, "granted" to granted)))
            }

            "openAppSettings" -> {
                try {
                    val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                        data = Uri.fromParts("package", context.packageName, null)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(intent)
                    result.success(ChannelResponse.success(true))
                } catch (e: Exception) {
                    result.success(ChannelResponse.error("SETTINGS_ERROR", e.message ?: "Failed to open app settings"))
                }
            }

            else -> result.notImplemented()
        }
    }
}

