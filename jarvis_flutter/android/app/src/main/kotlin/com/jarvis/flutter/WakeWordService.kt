package com.jarvis.flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.ContactsContract
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.core.app.NotificationCompat
import org.json.JSONObject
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
                                handleTtsUtteranceDone(utteranceId ?: "")
                            }
                        }
                        override fun onError(utteranceId: String?) {
                            mainHandler.post {
                                overlayManager?.hideOverlay(1500)
                            }
                        }
                    })
                }
            }
        } catch (_: Exception) {}
    }

    private var lastBackgroundAnnounceAt: Long = 0L

    private fun handleTtsUtteranceDone(utteranceId: String) {
        when {
            utteranceId.startsWith("astra_reply_") -> {
                if (!MainActivity.isAppInForeground && overlayManager?.isShowing() == true) {
                    val prompt = "Sir, you need anything else?"
                    overlayManager?.updateOverlay(state = "speaking", text = prompt)
                    if (ttsReady) {
                        tts?.speak(prompt, TextToSpeech.QUEUE_FLUSH, null, "astra_followup_prompt_${System.currentTimeMillis()}")
                    } else {
                        overlayManager?.updateOverlay(state = "listening", text = "Listening...")
                        freeWakeWordManager?.triggerBackgroundFollowUp(5000L)
                    }
                } else {
                    overlayManager?.hideOverlay(1800)
                }
            }
            utteranceId.startsWith("astra_followup_prompt_") -> {
                if (!MainActivity.isAppInForeground && overlayManager?.isShowing() == true) {
                    overlayManager?.updateOverlay(state = "listening", text = "Listening...")
                    freeWakeWordManager?.triggerBackgroundFollowUp(5000L)
                }
            }
            utteranceId.startsWith("astra_goodbye_") -> {
                overlayManager?.hideOverlay(400)
            }
            else -> {
                overlayManager?.hideOverlay(1800)
            }
        }
    }

    private fun speakStandbySignoff(showOnOverlay: Boolean) {
        val now = System.currentTimeMillis()
        if (now - lastBackgroundAnnounceAt < 6000L) return
        lastBackgroundAnnounceAt = now

        val msg = "Call Astra any moment you need help, sir."
        if (showOnOverlay && overlayManager?.isShowing() == true) {
            overlayManager?.updateOverlay(state = "speaking", text = msg)
        }
        if (ttsReady) {
            tts?.speak(msg, TextToSpeech.QUEUE_FLUSH, null, "astra_goodbye_$now")
        } else if (showOnOverlay) {
            overlayManager?.hideOverlay(1200)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (freeWakeWordManager == null) {
            startWakeDetection()
        }
        if (intent?.action == "com.jarvis.flutter.ANNOUNCE_BACKGROUND") {
            mainHandler.postDelayed({
                if (!MainActivity.isAppInForeground && overlayManager?.isShowing() != true) {
                    speakStandbySignoff(showOnOverlay = false)
                }
            }, 350L)
        }
        return START_STICKY
    }

    private fun startWakeDetection() {
        try {
            freeWakeWordManager = FreeWakeWordManager.getInstance(this).apply {
                onWakeWordDetected = { transcript ->
                    handleWakeDetected(transcript)
                }
                onBackgroundFollowUpTimeout = {
                    mainHandler.post {
                        speakStandbySignoff(showOnOverlay = true)
                    }
                }
                onBackgroundCommandResult = { transcript, reply ->
                    mainHandler.post {
                        try {
                            val clean = transcript.trim().lowercase().replace(Regex("[^a-z\\s']"), "")
                            val isDismissal = clean in setOf(
                                "no", "nope", "nothing", "none", "no thanks", "no thank you",
                                "that's all", "thats all", "i'm good", "im good", "done", "bye", "cancel", "stop"
                            )
                            if (isDismissal) {
                                speakStandbySignoff(showOnOverlay = true)
                                return@post
                            }
                            val localReply = if (transcript.isNotBlank()) {
                                executeBackgroundDeviceActionIfAny(transcript)
                            } else {
                                null
                            }
                            val finalReply = localReply ?: reply
                            if (localReply != null) {
                                overlayManager?.updateOverlay(state = "speaking", text = finalReply, query = transcript)
                            }
                            val uttPrefix = if (transcript.isBlank()) "astra_goodbye_" else "astra_reply_"
                            if (ttsReady && finalReply.isNotBlank()) {
                                tts?.speak(finalReply, TextToSpeech.QUEUE_FLUSH, null, "$uttPrefix${System.currentTimeMillis()}")
                            } else if (finalReply.isNotBlank()) {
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

    private fun executeBackgroundDeviceActionIfAny(transcript: String): String? {
        val low = transcript.trim().lowercase()
        val openMatch = Regex("""^(?:open|launch|start)\s+(?:the\s+app\s+|app\s+)?(.+)$""").find(low)
        if (openMatch != null) {
            val query = openMatch.groupValues[1].trim()
            val known = mapOf(
                "astra" to packageName,
                "jarvis" to packageName,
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
                        return "Opening $query."
                    }
                }
            } catch (_: Exception) {}
            return null
        }

        val callMatch = Regex("""^(?:please\s+)?(?:call|phone|dial|ring)\s+(?:my\s+|the\s+)?(.+)$""").find(low)
        if (callMatch != null) {
            val rawTarget = callMatch.groupValues[1].trim().replace(Regex("""[?.!]+$"""), "")
            if (rawTarget.isNotBlank()) {
                val resolved = resolveContactForBackgroundCall(rawTarget)
                if (resolved != null) {
                    val (displayName, number) = resolved
                    val cleanNumber = number.replace(Regex("[^+0-9*#]"), "")
                    if (cleanNumber.isNotEmpty()) {
                        val telUri = Uri.parse("tel:$cleanNumber")
                        val canCall = checkSelfPermission(android.Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
                        val intent = Intent(if (canCall) Intent.ACTION_CALL else Intent.ACTION_DIAL, telUri).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        try {
                            startActivity(intent)
                            return "Calling $displayName now."
                        } catch (_: Exception) {}
                    }
                }
            }
        }
        return null
    }

    private fun resolveContactForBackgroundCall(target: String): Pair<String, String>? {
        val targetLow = target.lowercase().trim()
        // 1. Check Flutter QuickContactsService SharedPreferences
        try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val raw = prefs.getString("flutter.jarvis_quick_contacts_v1", null)
            if (!raw.isNullOrBlank()) {
                val json = JSONObject(raw)
                val keys = json.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val obj = json.optJSONObject(k) ?: continue
                    val displayName = obj.optString("displayName", k)
                    val number = obj.optString("number", "")
                    if (number.isNotBlank() && (k.lowercase().contains(targetLow) || displayName.lowercase().contains(targetLow))) {
                        return displayName to number
                    }
                }
            }
        } catch (_: Exception) {}

        // 2. Check Android ContactsContract if READ_CONTACTS is granted
        if (checkSelfPermission(android.Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED) {
            try {
                val uri = ContactsContract.CommonDataKinds.Phone.CONTENT_URI
                val projection = arrayOf(
                    ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                    ContactsContract.CommonDataKinds.Phone.NUMBER
                )
                val selection = "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?"
                val selectionArgs = arrayOf("%$target%")
                contentResolver.query(uri, projection, selection, selectionArgs, null)?.use { cursor ->
                    val nameIdx = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
                    val numIdx = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
                    var fallback: Pair<String, String>? = null
                    while (cursor.moveToNext() && nameIdx != -1 && numIdx != -1) {
                        val name = cursor.getString(nameIdx) ?: continue
                        val num = cursor.getString(numIdx) ?: continue
                        val nameLow = name.lowercase()
                        if (nameLow == targetLow || nameLow.startsWith(targetLow)) {
                            return name to num
                        }
                        if (fallback == null) {
                            fallback = name to num
                        }
                    }
                    if (fallback != null) return fallback
                }
            } catch (_: Exception) {}
        }

        // 3. Direct phone number digits
        val digits = target.replace(Regex("[^+0-9]"), "")
        if (digits.length >= 5) {
            return target to digits
        }
        return null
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
