package com.jarvis.flutter.channels

import android.content.Context
import android.content.Intent
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import com.jarvis.flutter.util.ChannelResponse
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class SystemControlChannel(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.jarvis.flutter/system_control"

        fun register(messenger: BinaryMessenger, context: Context): SystemControlChannel {
            val channel = MethodChannel(messenger, CHANNEL_NAME)
            val handler = SystemControlChannel(context)
            channel.setMethodCallHandler(handler)
            return handler
        }
    }

    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val cameraManager = context.getSystemService(Context.CAMERA_SERVICE) as CameraManager
    private var isTorchOn: Boolean = false

    init {
        // Register torch callback to track state if supported
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                cameraManager.registerTorchCallback(object : CameraManager.TorchCallback() {
                    override fun onTorchModeChanged(cameraId: String, enabled: Boolean) {
                        isTorchOn = enabled
                    }
                }, null)
            } catch (_: Exception) {}
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setMediaVolume" -> {
                val vol = call.argument<Int>("volume")
                if (vol == null) {
                    result.success(ChannelResponse.error("INVALID_ARGUMENT", "volume parameter required"))
                    return
                }
                val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val clamped = vol.coerceIn(0, max)
                audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, clamped, 0)
                result.success(ChannelResponse.success(mapOf("volume" to clamped, "max_volume" to max)))
            }

            "getMediaVolume" -> {
                val current = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                result.success(ChannelResponse.success(mapOf("volume" to current, "max_volume" to max)))
            }

            "adjustVolume" -> {
                val direction = call.argument<String>("direction") ?: "up"
                val flag = AudioManager.FLAG_SHOW_UI
                when (direction.lowercase().trim()) {
                    "up", "raise", "increase" -> {
                        audioManager.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, flag)
                    }
                    "down", "lower", "decrease" -> {
                        audioManager.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, flag)
                    }
                    "mute" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            audioManager.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_MUTE, flag)
                        } else {
                            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, 0, flag)
                        }
                    }
                    "unmute" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            audioManager.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_UNMUTE, flag)
                        }
                    }
                }
                val cur = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
                val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                result.success(ChannelResponse.success(mapOf("volume" to cur, "max_volume" to max)))
            }

            "setVolumePercent" -> {
                val percent = call.argument<Int>("percent") ?: 50
                val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                val target = ((percent / 100.0) * max).toInt().coerceIn(0, max)
                audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, AudioManager.FLAG_SHOW_UI)
                result.success(ChannelResponse.success(mapOf("volume" to target, "max_volume" to max, "percent" to percent)))
            }

            "adjustBrightness" -> {
                val direction = call.argument<String>("direction") ?: "up"
                try {
                    if (Settings.System.canWrite(context)) {
                        val current = Settings.System.getInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, 128)
                        val step = 51 // ~20%
                        val newBrightness = when (direction.lowercase().trim()) {
                            "up", "raise", "increase", "brighter" -> (current + step).coerceIn(10, 255)
                            else -> (current - step).coerceIn(10, 255)
                        }
                        Settings.System.putInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, newBrightness)
                        val percent = ((newBrightness / 255.0) * 100).toInt()
                        result.success(ChannelResponse.success(mapOf("brightness" to newBrightness, "percent" to percent)))
                    } else {
                        val intent = Intent(Settings.ACTION_DISPLAY_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        context.startActivity(intent)
                        result.success(ChannelResponse.success(mapOf("opened_settings" to true, "message" to "Opened display settings")))
                    }
                } catch (e: Exception) {
                    result.success(ChannelResponse.error("BRIGHTNESS_ERROR", e.message ?: "Could not adjust brightness"))
                }
            }

            "setBrightness" -> {
                val percent = call.argument<Int>("percent") ?: 50
                try {
                    if (Settings.System.canWrite(context)) {
                        val brightnessVal = ((percent / 100.0) * 255).toInt().coerceIn(0, 255)
                        Settings.System.putInt(context.contentResolver, Settings.System.SCREEN_BRIGHTNESS, brightnessVal)
                        result.success(ChannelResponse.success(mapOf("brightness" to brightnessVal, "percent" to percent)))
                    } else {
                        val intent = Intent(Settings.ACTION_DISPLAY_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        context.startActivity(intent)
                        result.success(ChannelResponse.success(mapOf("opened_settings" to true, "message" to "Opened display settings")))
                    }
                } catch (e: Exception) {
                    result.success(ChannelResponse.error("BRIGHTNESS_ERROR", e.message ?: "Could not adjust brightness"))
                }
            }

            "toggleFlashlight" -> {
                val enable = call.argument<Boolean>("on") ?: !isTorchOn
                try {
                    val camId = getFlashCameraId()
                    if (camId == null) {
                        result.success(ChannelResponse.error("NOT_AVAILABLE", "Flashlight hardware not found"))
                        return
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        cameraManager.setTorchMode(camId, enable)
                        isTorchOn = enable
                        result.success(ChannelResponse.success(mapOf("flashlight_on" to enable)))
                    } else {
                        result.success(ChannelResponse.error("UNSUPPORTED", "Android version below Marshmallow"))
                    }
                } catch (e: Exception) {
                    result.success(ChannelResponse.error("CAMERA_ERROR", e.message ?: "Failed to toggle flashlight"))
                }
            }

            "getFlashlightState" -> {
                val available = getFlashCameraId() != null
                result.success(ChannelResponse.success(mapOf("available" to available, "is_on" to isTorchOn)))
            }

            "openSettings" -> {
                val screen = call.argument<String>("screen") ?: ""
                try {
                    val action = when (screen.lowercase().trim()) {
                        "wifi" -> Settings.ACTION_WIFI_SETTINGS
                        "bluetooth" -> Settings.ACTION_BLUETOOTH_SETTINGS
                        "display" -> Settings.ACTION_DISPLAY_SETTINGS
                        "sound", "volume" -> Settings.ACTION_SOUND_SETTINGS
                        "battery" -> Settings.ACTION_BATTERY_SAVER_SETTINGS
                        "accessibility" -> Settings.ACTION_ACCESSIBILITY_SETTINGS
                        "apps", "applications" -> Settings.ACTION_APPLICATION_SETTINGS
                        "notifications" -> "android.settings.ALL_APPS_NOTIFICATION_SETTINGS"
                        "location" -> Settings.ACTION_LOCATION_SOURCE_SETTINGS
                        "security" -> Settings.ACTION_SECURITY_SETTINGS
                        "developer" -> Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS
                        "nfc" -> Settings.ACTION_NFC_SETTINGS
                        "airplane_mode" -> Settings.ACTION_AIRPLANE_MODE_SETTINGS
                        else -> Settings.ACTION_SETTINGS
                    }
                    val intent = Intent(action).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(intent)
                    result.success(ChannelResponse.success(mapOf("opened_screen" to screen)))
                } catch (e: Exception) {
                    result.success(ChannelResponse.error("SETTINGS_ERROR", e.message ?: "Could not open settings"))
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun getFlashCameraId(): String? {
        try {
            for (id in cameraManager.cameraIdList) {
                val chars = cameraManager.getCameraCharacteristics(id)
                val hasFlash = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
                val facing = chars.get(CameraCharacteristics.LENS_FACING)
                if (hasFlash && facing == CameraCharacteristics.LENS_FACING_BACK) {
                    return id
                }
            }
        } catch (_: Exception) {}
        return null
    }
}

