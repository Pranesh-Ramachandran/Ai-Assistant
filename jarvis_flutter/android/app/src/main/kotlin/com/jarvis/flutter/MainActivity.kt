package com.jarvis.flutter

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import com.jarvis.flutter.channels.BatteryChannel
import com.jarvis.flutter.channels.DeviceInfoChannel
import com.jarvis.flutter.channels.PermissionsChannel
import com.jarvis.flutter.channels.SystemControlChannel
import com.jarvis.flutter.channels.TextToSpeechChannel
import com.jarvis.flutter.channels.SpeechRecognizerChannel
import com.jarvis.flutter.channels.LocationChannel
import com.jarvis.flutter.channels.AppControlChannel
import com.jarvis.flutter.channels.OverlayChannel
import com.jarvis.flutter.channels.BiometricChannel
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {

    companion object {
        @Volatile
        var isAppInForeground: Boolean = false
            private set
    }

    override fun onResume() {
        super.onResume()
        isAppInForeground = true
        try {
            OverlayManager.getInstance(this).hideOverlay(0)
        } catch (_: Exception) {}
    }

    override fun onPause() {
        isAppInForeground = false
        super.onPause()
    }

    private val WAKE_WORD_CHANNEL = "com.jarvis.flutter/wake_word"
    private val APP_CONTROL_CHANNEL = "com.jarvis.flutter/app_control"
    private val EMERGENCY_CHANNEL = "com.jarvis.flutter/emergency"
    private val SCREEN_READER_CHANNEL = "com.jarvis.flutter/screen_reader"
    private val SHARE_CHANNEL = "com.jarvis.flutter/share"

    private var shareChannel: MethodChannel? = null
    private var pendingSharedPayload: Map<String, Any>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShareIntent(intent, fromNewIntent = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent, fromNewIntent = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialSharedFile" -> {
                        val payload = pendingSharedPayload
                        pendingSharedPayload = null
                        result.success(payload)
                    }
                    else -> result.notImplemented()
                }
            }
        }

        // Cache engine so WakeWordService can use it
        FlutterEngineCache.getInstance().put(WakeWordService.ENGINE_ID, flutterEngine)

        // Free Built-in Wake Word & Service Channel (Flutter ↔ Kotlin)
        val wakeWordChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WAKE_WORD_CHANNEL)
        val freeWakeWordManager = FreeWakeWordManager.getInstance(this)
        freeWakeWordManager.onWakeWordDetected = { transcript ->
            wakeWordChannel.invokeMethod(
                "onWakeWordDetected",
                mapOf("keyword" to "jarvis", "transcript" to transcript)
            )
        }
        freeWakeWordManager.onLogMessage = { tag, msg ->
            wakeWordChannel.invokeMethod(
                "onLogMessage",
                mapOf("tag" to tag, "message" to msg)
            )
        }

        wakeWordChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startFreeWakeWord" -> {
                    val serverUrl = call.argument<String>("serverUrl")
                    if (!serverUrl.isNullOrBlank()) {
                        freeWakeWordManager.setServerUrl(serverUrl)
                    }
                    startWakeWordService()
                    freeWakeWordManager.start()
                    result.success(true)
                }
                "stopFreeWakeWord" -> {
                    if (freeWakeWordManager.isBusy()) {
                        result.success(false)
                    } else {
                        freeWakeWordManager.stop()
                        stopService(Intent(this, WakeWordService::class.java))
                        result.success(true)
                    }
                }
                "isFreeWakeWordRunning" -> {
                    result.success(freeWakeWordManager.isListening() || WakeWordService.isRunning)
                }
                "startService" -> {
                    val announce = call.argument<Boolean>("announce") ?: false
                    startWakeWordService(announce = announce)
                    result.success(true)
                }
                "stopService" -> {
                    stopService(Intent(this, WakeWordService::class.java))
                    result.success(true)
                }
                "isRunning" -> result.success(WakeWordService.isRunning)
                "requestOverlayPermission" -> {
                    requestOverlayPermission()
                    result.success(null)
                }
                "hasOverlayPermission" -> {
                    result.success(Settings.canDrawOverlays(this))
                }
                "getCommandHistory" -> {
                    result.success(HandsFree.recentHistory.toList())
                }
                "clearCommandHistory" -> {
                    HandsFree.recentHistory.clear()
                    result.success(true)
                }
                "getDrivingOrChargingOnly" -> {
                    result.success(HandsFree.isDrivingOrChargingOnly(this))
                }
                "setDrivingOrChargingOnly" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    HandsFree.setDrivingOrChargingOnly(this, enabled)
                    WakeWordService.instance?.updateWakeListeningState()
                    result.success(true)
                }
                "getSosNumber" -> {
                    result.success(HandsFree.getSosNumber(this))
                }
                "setSosNumber" -> {
                    val number = call.argument<String>("number") ?: ""
                    HandsFree.setSosNumber(this, number)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // App control channel (open apps, calls, navigation, alarms)
        AppControlChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)

        // Emergency Mobile Lockdown Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EMERGENCY_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startLockTask" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                startLockTask()
                                result.success(true)
                            } else {
                                result.success(false)
                            }
                        } catch (e: Exception) {
                            result.error("LOCK_TASK_ERROR", e.message, null)
                        }
                    }
                    "stopLockTask" -> {
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                                stopLockTask()
                                result.success(true)
                            } else {
                                result.success(false)
                            }
                        } catch (e: Exception) {
                            result.error("STOP_LOCK_TASK_ERROR", e.message, null)
                        }
                    }
                    "lockDevice" -> {
                        // Safe personal-phone action: return to Home screen (no privileged DeviceAdmin needed)
                        val intent = Intent(Intent.ACTION_MAIN).apply {
                            addCategory(Intent.CATEGORY_HOME)
                            flags = Intent.FLAG_ACTIVITY_NEW_TASK
                        }
                        startActivity(intent)
                        result.success(true)
                    }
                    "setPhoneLockdown" -> {
                        val active = call.argument<Boolean>("active") ?: false
                        ScreenReaderService.isLockdownActive = active
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        // Register Native Hardware & Device Inspection Channels
        DeviceInfoChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
        BatteryChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
        SystemControlChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
        PermissionsChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)

        // On-device TTS & STT for direct phone audio (no PC relay)
        TextToSpeechChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
        SpeechRecognizerChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)
        LocationChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)

        // System-level Floating Bottom Sheet Overlay (shared singleton)
        val overlayManager = OverlayManager.getInstance(this)
        OverlayChannel.register(flutterEngine.dartExecutor.binaryMessenger, this, overlayManager)

        // Native Biometric Security (Fingerprint & Face Authentication)
        BiometricChannel.register(flutterEngine.dartExecutor.binaryMessenger, this)

        // Screen Reader / Phone Context & Automation Channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SCREEN_READER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getScreenContext" -> {
                        val service = ScreenReaderService.instance
                        val ctx = service?.captureCurrentScreen() ?: ScreenReaderService.lastContext
                        result.success(ctx.toJson().toString())
                    }
                    "isAccessibilityEnabled" -> {
                        result.success(ScreenReaderService.isRunning)
                    }
                    "openAccessibilitySettings" -> {
                        startActivity(
                            Intent(android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        )
                        result.success(null)
                    }
                    "click" -> {
                        val text = call.argument<String>("text") ?: ""
                        val service = ScreenReaderService.instance
                        result.success(service?.clickByText(text) ?: false)
                    }
                    "scroll" -> {
                        val direction = call.argument<String>("direction") ?: "down"
                        val service = ScreenReaderService.instance
                        result.success(service?.scroll(direction) ?: false)
                    }
                    "input" -> {
                        val text = call.argument<String>("text") ?: ""
                        val service = ScreenReaderService.instance
                        result.success(service?.inputText(text) ?: false)
                    }
                    "back" -> {
                        val service = ScreenReaderService.instance
                        result.success(service?.pressBack() ?: false)
                    }
                    "home" -> {
                        val service = ScreenReaderService.instance
                        result.success(service?.pressHome() ?: false)
                    }
                    "notifications" -> {
                        val service = ScreenReaderService.instance
                        result.success(service?.openNotifications() ?: false)
                    }
                    "quickSettings" -> {
                        val service = ScreenReaderService.instance
                        result.success(service?.openQuickSettings() ?: false)
                    }
                    "screenshot" -> {
                        val service = ScreenReaderService.instance
                        result.success(service?.takeScreenshot() ?: false)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startWakeWordService(announce: Boolean = false) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                checkSelfPermission(android.Manifest.permission.BLUETOOTH_CONNECT) != android.content.pm.PackageManager.PERMISSION_GRANTED
            ) {
                requestPermissions(arrayOf(android.Manifest.permission.BLUETOOTH_CONNECT), 2042)
            }
            val intent = Intent(this, WakeWordService::class.java).apply {
                if (announce) action = "com.jarvis.flutter.ANNOUNCE_BACKGROUND"
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(intent)
            } else {
                startService(intent)
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun requestOverlayPermission() {
        if (!Settings.canDrawOverlays(this)) {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:$packageName")
            )
            startActivity(intent)
        }
    }

    private fun handleShareIntent(intent: Intent?, fromNewIntent: Boolean) {
        if (intent == null || intent.action != Intent.ACTION_SEND) return
        try {
            val streamUri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM)
            }

            var payload: Map<String, Any>? = null
            if (streamUri != null) {
                val bytes = contentResolver.openInputStream(streamUri)?.use { it.readBytes() }
                if (bytes != null && bytes.isNotEmpty()) {
                    val name = resolveDisplayName(streamUri) ?: "shared_document"
                    payload = mapOf("name" to name, "bytes" to bytes)
                }
            } else {
                val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
                if (!sharedText.isNullOrBlank()) {
                    payload = mapOf(
                        "name" to "shared_note.txt",
                        "bytes" to sharedText.toByteArray(Charsets.UTF_8)
                    )
                }
            }

            if (payload != null) {
                if (fromNewIntent && shareChannel != null) {
                    shareChannel?.invokeMethod("onSharedFile", payload)
                } else {
                    pendingSharedPayload = payload
                }
            }
        } catch (_: Exception) {}
    }

    private fun resolveDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else null
            }
        } catch (_: Exception) {
            uri.lastPathSegment
        }
    }

    override fun onDestroy() {
        try {
            flutterEngine?.plugins?.remove(
                com.JayKayCooperations.nothing_glyph_interface.NothingGlyphInterfacePlugin::class.java
            )
        } catch (_: Throwable) {}
        super.onDestroy()
    }

    private fun openApp(packageName: String, result: MethodChannel.Result) {
        try {
            val intent = this.packageManager.getLaunchIntentForPackage(packageName)
            if (intent != null) {
                startActivity(intent)
                result.success(true)
            } else {
                result.success(false)
            }
        } catch (e: Exception) {
            result.error("OPEN_APP_ERROR", e.message, null)
        }
    }
}
