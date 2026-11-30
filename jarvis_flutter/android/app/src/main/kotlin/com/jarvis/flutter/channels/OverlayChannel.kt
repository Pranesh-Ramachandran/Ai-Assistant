package com.jarvis.flutter.channels

import android.content.Context
import com.jarvis.flutter.OverlayManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * OverlayChannel — MethodChannel for Flutter to control the floating system overlay.
 * Channel: "com.jarvis.flutter/overlay"
 */
class OverlayChannel(
    private val context: Context,
    private val overlayManager: OverlayManager
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.jarvis.flutter/overlay"

        fun register(messenger: BinaryMessenger, context: Context, overlayManager: OverlayManager): MethodChannel {
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            val handler = OverlayChannel(context, overlayManager)
            channel.setMethodCallHandler(handler)

            // Let native notify Flutter if overlay is dismissed or user asked to open full app
            overlayManager.onOpenAppRequested = {
                channel.invokeMethod("onOverlayAppRequested", null)
            }
            overlayManager.onDismissed = {
                channel.invokeMethod("onOverlayDismissed", null)
            }

            return channel
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> {
                result.success(overlayManager.hasPermission())
            }
            "requestPermission" -> {
                overlayManager.requestPermission()
                result.success(true)
            }
            "show" -> {
                val state = call.argument<String>("state") ?: "listening"
                val text = call.argument<String>("text") ?: "Listening to your voice..."
                overlayManager.showOverlay(state, text)
                result.success(true)
            }
            "update" -> {
                val state = call.argument<String>("state")
                val text = call.argument<String>("text")
                val amplitude = (call.argument<Double>("amplitude"))?.toFloat()
                overlayManager.updateOverlay(state, text, amplitude)
                result.success(true)
            }
            "hide" -> {
                val delayMs = (call.argument<Int>("delayMs") ?: 0).toLong()
                overlayManager.hideOverlay(delayMs)
                result.success(true)
            }
            "isShowing" -> {
                result.success(overlayManager.isShowing())
            }
            else -> result.notImplemented()
        }
    }
}
