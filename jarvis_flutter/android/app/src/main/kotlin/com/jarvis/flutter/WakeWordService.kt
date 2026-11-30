package com.jarvis.flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.core.app.NotificationCompat
import java.util.Locale
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel

/**
 * WakeWordService — Persistent Low-Power Foreground Service.
 *
 * Keeps JARVIS low-power VAD listening active even when the app is minimized
 * or closed. When "Hey Jarvis" is spoken, it vibrates, pops up the floating
 * assistant bottom sheet (OverlayManager), and triggers speech input.
 */
class WakeWordService : Service() {

    companion object {
        const val ENGINE_ID = "jarvis_flutter_engine"

        @Volatile
        var isRunning: Boolean = false
            private set

        private const val CHANNEL_ID = "jarvis_wake_word_channel"
        private const val NOTIFICATION_ID = 1001

        var instance: WakeWordService? = null
            private set
    }

    private var freeWakeWordManager: FreeWakeWordManager? = null
    private var overlayManager: OverlayManager? = null
    private var tts: TextToSpeech? = null
    private var ttsReady: Boolean = false
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate() {
        super.onCreate()
        instance = this
        isRunning = true
        startForegroundWithNotification()

        overlayManager = OverlayManager.getInstance(this)
        initBackgroundTts()
        startWakeDetection()
    }

    private fun initBackgroundTts() {
        try {
            tts = TextToSpeech(this) { status ->
                if (status == TextToSpeech.SUCCESS) {
                    tts?.language = Locale("en", "IN")
                    ttsReady = true
                    tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                        override fun onStart(utteranceId: String?) {}
                        override fun onDone(utteranceId: String?) {
                            mainHandler.post {
                                overlayManager?.hideOverlay(2200)
                            }
                        }
                        override fun onError(utteranceId: String?) {
                            mainHandler.post {
                                overlayManager?.hideOverlay(2200)
                            }
                        }
                    })
                }
            }
        } catch (_: Exception) {}
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (freeWakeWordManager == null) {
            startWakeDetection()
        }
        return START_STICKY
    }

    private fun startWakeDetection() {
        try {
            freeWakeWordManager = FreeWakeWordManager.getInstance(this).apply {
                onWakeWordDetected = { transcript ->
                    handleWakeDetected(transcript)
                }
                onBackgroundCommandResult = { transcript, reply ->
                    mainHandler.post {
                        try {
                            if (transcript.isNotBlank()) {
                                executeBackgroundDeviceActionIfAny(transcript)
                            }
                            if (ttsReady && reply.isNotBlank()) {
                                tts?.speak(reply, TextToSpeech.QUEUE_FLUSH, null, "astra_bg_${System.currentTimeMillis()}")
                            } else if (reply.isNotBlank()) {
                                overlayManager?.hideOverlay(2500)
                            }
                        } finally {
                            // Always ensure background mic loop stays active, even if STT failed
                            try {
                                if (freeWakeWordManager?.isListening() != true) {
                                    freeWakeWordManager?.start()
                                }
                            } catch (_: Exception) {}
                        }
                    }
                }
                start()
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun handleWakeDetected(transcript: String) {
        mainHandler.post {
            // 1. Haptic feedback
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
                    vm?.defaultVibrator?.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_HEAVY_CLICK))
                } else {
                    val v = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                    v?.vibrate(VibrationEffect.createOneShot(100, VibrationEffect.DEFAULT_AMPLITUDE))
                }
            } catch (_: Exception) {}

            // 2. Dispatch to Flutter engine if active
            try {
                val engine = FlutterEngineCache.getInstance().get(ENGINE_ID)
                if (engine != null) {
                    MethodChannel(engine.dartExecutor.binaryMessenger, "com.jarvis.flutter/wake_word")
                        .invokeMethod("onWakeWordDetected", mapOf("keyword" to "jarvis", "transcript" to transcript))
                }
            } catch (_: Exception) {}

            // 3. Show System-Level Floating Bottom-Sheet Overlay ONLY IF IN BACKGROUND!
            if (!MainActivity.isAppInForeground) {
                try {
                    overlayManager?.showOverlay("listening", "Listening to your voice...")
                } catch (e: Exception) {
                    e.printStackTrace()
                }
            }
        }
    }

    override fun onDestroy() {
        isRunning = false
        instance = null
        try {
            freeWakeWordManager?.stop()
            freeWakeWordManager = null
        } catch (_: Exception) {}
        try {
            tts?.stop()
            tts?.shutdown()
            tts = null
        } catch (_: Exception) {}
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Keep background wake-word listening alive even if app is swiped from Recents
        try {
            if (freeWakeWordManager?.isListening() != true) {
                startWakeDetection()
            }
        } catch (_: Exception) {}
        super.onTaskRemoved(rootIntent)
    }

    private fun executeBackgroundDeviceActionIfAny(transcript: String) {
        val low = transcript.trim().lowercase()
        val openMatch = Regex("""^(?:open|launch|start)\s+(?:the\s+app\s+|app\s+)?(.+)$""").find(low)
        if (openMatch != null) {
            val query = openMatch.groupValues[1].trim()
            val known = mapOf(
                "instagram" to "com.instagram.android",
                "whatsapp" to "com.whatsapp",
                "youtube" to "com.google.android.youtube",
                "spotify" to "com.spotify.music",
                "chrome" to "com.android.chrome",
                "maps" to "com.google.android.apps.maps",
                "camera" to "com.android.camera",
                "settings" to "com.android.settings"
            )
            try {
                val pm = packageManager
                val pkg = known[query] ?: pm.getInstalledApplications(0).firstOrNull {
                    pm.getApplicationLabel(it).toString().lowercase().contains(query)
                }?.packageName
                if (pkg != null) {
                    val launch = pm.getLaunchIntentForPackage(pkg)?.apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    if (launch != null) {
                        startActivity(launch)
                    }
                }
            } catch (_: Exception) {}
        }
    }

    // ── Foreground notification ────────────────────────────────────────────

    private fun startForegroundWithNotification() {
        createNotificationChannel()

        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, pendingFlags)

        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("ASTRA Active")
            .setContentText("Say \"Hey Astra\" anytime")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .build()

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(NOTIFICATION_ID, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "ASTRA Assistant",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps ASTRA active in the background for instant wake word"
                setShowBadge(false)
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(channel)
        }
    }
}
