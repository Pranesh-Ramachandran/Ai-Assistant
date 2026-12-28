package com.jarvis.flutter

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.SearchManager
import android.app.Service
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.ContactsContract
import android.provider.MediaStore
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.view.KeyEvent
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
    private val powerReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            updateWakeListeningState()
        }
    }

    fun updateWakeListeningState() {
        mainHandler.post {
            try {
                if (HandsFree.shouldListenNow(this)) {
                    freeWakeWordManager?.start()
                    updateNotificationText("Say \"Hey Astra\" anytime")
                } else {
                    freeWakeWordManager?.stop()
                    updateNotificationText("Paused (driving or charging only)")
                }
            } catch (_: Exception) {}
        }
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        isRunning = true
        startForegroundWithNotification()

        try {
            val filter = IntentFilter().apply {
                addAction(Intent.ACTION_POWER_CONNECTED)
                addAction(Intent.ACTION_POWER_DISCONNECTED)
            }
            registerReceiver(powerReceiver, filter)
        } catch (_: Exception) {}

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
                        override fun onStart(utteranceId: String?) {
                            freeWakeWordManager?.setTtsSpeaking(true)
                            HandsFree.duckAudio(this@WakeWordService, true)
                        }
                        override fun onDone(utteranceId: String?) {
                            freeWakeWordManager?.setTtsSpeaking(false)
                            mainHandler.post {
                                handleTtsUtteranceDone(utteranceId ?: "")
                            }
                        }
                        override fun onError(utteranceId: String?) {
                            freeWakeWordManager?.setTtsSpeaking(false)
                            HandsFree.duckAudio(this@WakeWordService, false)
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
                    // Always listen silently for 5s with edge glow (no verbose prompt, turns off automatically if silent)
                    overlayManager?.updateOverlay(state = "listening", text = "Listening...")
                    HandsFree.duckAudio(this, true)
                    freeWakeWordManager?.triggerBackgroundFollowUp(5000L)
                    return
                } else {
                    HandsFree.duckAudio(this, false)
                    overlayManager?.hideOverlay(1200)
                }
            }
            utteranceId.startsWith("astra_followup_prompt_") -> {
                if (!MainActivity.isAppInForeground && overlayManager?.isShowing() == true) {
                    overlayManager?.updateOverlay(state = "listening", text = "Listening...")
                    freeWakeWordManager?.triggerBackgroundFollowUp(5000L)
                }
            }
            utteranceId.startsWith("astra_goodbye_") -> {
                HandsFree.duckAudio(this, false)
                overlayManager?.hideOverlay(400)
            }
            else -> {
                HandsFree.duckAudio(this, false)
                overlayManager?.hideOverlay(1200)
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
            freeWakeWordManager?.setTtsSpeaking(true)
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

    fun announceHandsFree(text: String) {
        mainHandler.post {
            overlayManager?.showOverlay("speaking", text)
            overlayManager?.updateOverlay(state = "speaking", text = text)
            if (ttsReady) {
                freeWakeWordManager?.setTtsSpeaking(true)
                HandsFree.duckAudio(this, true)
                tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "astra_reply_${System.currentTimeMillis()}")
            } else {
                overlayManager?.hideOverlay(2500)
            }
        }
    }

    private fun respond(query: String, text: String) {
        overlayManager?.showOverlay("speaking", text)
        overlayManager?.updateOverlay(state = "speaking", text = text, query = query)
        if (ttsReady) {
            freeWakeWordManager?.setTtsSpeaking(true)
            tts?.speak(text, TextToSpeech.QUEUE_ADD, null, "astra_reply_${System.currentTimeMillis()}")
        }
    }

    private fun startWakeDetection() {
        try {
            freeWakeWordManager = FreeWakeWordManager.getInstance(this).apply {
                onWakeWordDetected = { transcript ->
                    handleWakeDetected(transcript)
                }
                onBackgroundFollowUpTimeout = {
                    mainHandler.post {
                        // User didn't speak within 5s: release audio focus and silently dismiss overlay + glow
                        HandsFree.duckAudio(this@WakeWordService, false)
                        overlayManager?.hideOverlay(0)
                    }
                }
                onBackgroundCommandResult = { transcript, reply ->
                    mainHandler.post {
                        try {
                            val handled = transcript.isNotBlank() &&
                                HandsFree.handle(this@WakeWordService, transcript) { text ->
                                    mainHandler.post { respond(transcript, text) }
                                }
                            if (handled) return@post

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
                                freeWakeWordManager?.setTtsSpeaking(true)
                                tts?.speak(finalReply, TextToSpeech.QUEUE_FLUSH, null, "$uttPrefix${System.currentTimeMillis()}")
                            } else if (finalReply.isNotBlank()) {
                                overlayManager?.hideOverlay(2500)
                            } else {
                                // Empty reply (e.g. offline non-command or noise): close quietly instead of spamming
                                HandsFree.duckAudio(this@WakeWordService, false)
                                overlayManager?.hideOverlay(0)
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
            unregisterReceiver(powerReceiver)
        } catch (_: Exception) {}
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
            .replace(Regex("^(?:(?:hey\\s+)?(?:astra|jarvis)\\s+)?(?:(?:can|could|would)\\s+you\\s+|please\\s+)*"), "")
            .trim()
        val openMatch = Regex("""^(?:open|launch|start)\s+(?:the\s+app\s+|app\s+)?(.+)$""").find(low)
        if (openMatch != null) {
            val query = openMatch.groupValues[1].trim().replace(Regex("""[?.!]+$"""), "")
            val compactQuery = query.replace(Regex("""\s+"""), "")
            val known = mapOf(
                "astra" to packageName,
                "jarvis" to packageName,
                "instagram" to "com.instagram.android",
                "whatsapp" to "com.whatsapp",
                "youtube" to "com.google.android.youtube",
                "youtube music" to "com.google.android.apps.youtube.music",
                "spotify" to "com.spotify.music",
                "apple music" to "com.apple.android.music",
                "bitchord" to "com.music.bitchord",
                "bit chord" to "com.music.bitchord",
                "discord" to "com.discord",
                "chrome" to "com.android.chrome",
                "maps" to "com.google.android.apps.maps",
                "camera" to "com.android.camera",
                "settings" to "com.android.settings"
            )
            try {
                val pm = packageManager
                val pkg = known[query] ?: known[compactQuery] ?: pm.getInstalledApplications(0).firstOrNull {
                    val label = pm.getApplicationLabel(it).toString().lowercase()
                    label.contains(query) || label.replace(Regex("""\s+"""), "").contains(compactQuery)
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

        val playMatch = Regex("""^(?:play|listen\s+to)\s+(.+)$""").find(low)
        if (playMatch != null) {
            val songQuery = playMatch.groupValues[1].trim().replace(Regex("""[?.!]+$"""), "")
            val genericSongs = setOf("song", "a song", "music", "some music", "track", "my music", "songs")
            val am = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (songQuery in genericSongs) {
                try {
                    am?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY))
                    am?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PLAY))
                } catch (_: Exception) {}
                val pm = packageManager
                val musicPkgs = listOf("com.music.bitchord", "com.spotify.music", "com.google.android.apps.youtube.music", "com.apple.android.music")
                val targetPkg = musicPkgs.firstOrNull { pm.getLaunchIntentForPackage(it) != null }
                if (targetPkg != null) {
                    pm.getLaunchIntentForPackage(targetPkg)?.apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }?.let { startActivity(it) }
                }
                return "Playing music now."
            }
            if (songQuery.isNotBlank()) {
                try {
                    val searchIntent = Intent(MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH).apply {
                        putExtra(MediaStore.EXTRA_MEDIA_FOCUS, "vnd.android.cursor.item/*")
                        putExtra(SearchManager.QUERY, songQuery)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    if (searchIntent.resolveActivity(packageManager) != null) {
                        startActivity(searchIntent)
                        return "Playing $songQuery."
                    }
                } catch (_: Exception) {}
                try {
                    val webIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://music.youtube.com/search?q=${Uri.encode(songQuery)}")).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(webIntent)
                    return "Searching for $songQuery."
                } catch (_: Exception) {}
            }
        }

        if (low.contains("bluetooth") || Regex("""^(?:connect|pair)\s+(?:to\s+)?(?:the\s+)?(.+)$""").matches(low)) {
            val isBluetoothReq = low.contains("bluetooth") || low.startsWith("pair ") || low.startsWith("connect ")
            if (isBluetoothReq) {
                return handleBluetoothAction(low)
            }
        }

        val callMatch = Regex("""^(?:please\s+)?(?:make\s+a\s+call\s+to|call|phone|dial|ring)\s+(?:my\s+|the\s+)?(.+)$""").find(low)
        if (callMatch != null) {
            val rawTarget = callMatch.groupValues[1].trim()
                .replace(Regex("""[?.!]+$"""), "")
                .replace(Regex("""\s+(?:please|now|for\s+me|on\s+speaker)$"""), "")
                .trim()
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
                return "I couldn't find a contact named $rawTarget."
            }
        }
        return null
    }

    private fun handleBluetoothAction(low: String): String {
        val btManager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter: BluetoothAdapter? = btManager?.adapter
        val hasBtPerm = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            checkSelfPermission(android.Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

        if (adapter != null && adapter.isEnabled && hasBtPerm) {
            try {
                val deviceQuery = low
                    .replace(Regex("""^(?:connect|pair)\s+(?:to\s+)?(?:the\s+)?(?:my\s+)?"""), "")
                    .replace(Regex("""\b(?:bluetooth|devices?|audio|headset|headphones|earphones|earbuds|buds|neckband|speakers?)\b"""), "")
                    .trim()
                val bonded = adapter.bondedDevices
                if (!bonded.isNullOrEmpty()) {
                    val targetDevice = if (deviceQuery.isNotBlank()) {
                        bonded.firstOrNull { it.name?.lowercase()?.contains(deviceQuery) == true }
                    } else {
                        bonded.firstOrNull()
                    }
                    if (targetDevice != null) {
                        val deviceName = targetDevice.name ?: "Bluetooth device"
                        adapter.getProfileProxy(this, object : BluetoothProfile.ServiceListener {
                            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
                                try {
                                    val connectMethod = proxy.javaClass.getMethod("connect", BluetoothDevice::class.java)
                                    connectMethod.invoke(proxy, targetDevice)
                                } catch (_: Exception) {}
                                try {
                                    adapter.closeProfileProxy(profile, proxy)
                                } catch (_: Exception) {}
                            }
                            override fun onServiceDisconnected(profile: Int) {}
                        }, BluetoothProfile.A2DP)
                        return "Connecting to $deviceName."
                    }
                }
            } catch (_: Exception) {}
        }

        return try {
            val intent = Intent(Settings.ACTION_BLUETOOTH_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            "Opening Bluetooth settings."
        } catch (_: Exception) {
            "Couldn't open Bluetooth settings."
        }
    }

    private fun resolveContactForBackgroundCall(target: String): Pair<String, String>? {
        val targetLow = target.lowercase().trim()
        val aliases = when (targetLow) {
            "brother", "bro" -> listOf("brother", "bro", "anna", "thambi")
            "sister", "sis" -> listOf("sister", "sis", "akka", "thangachi")
            "mom", "mother", "amma", "mummy" -> listOf("mom", "mother", "amma", "mummy")
            "dad", "father", "appa", "papa", "daddy" -> listOf("dad", "father", "appa", "papa", "daddy")
            else -> listOf(targetLow)
        }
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
                    if (number.isNotBlank() && aliases.any { a -> k.lowercase().contains(a) || displayName.lowercase().contains(a) }) {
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
                for (candidate in aliases) {
                    val selection = "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} LIKE ?"
                    val selectionArgs = arrayOf("%$candidate%")
                    contentResolver.query(uri, projection, selection, selectionArgs, null)?.use { cursor ->
                        val nameIdx = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
                        val numIdx = cursor.getColumnIndex(ContactsContract.CommonDataKinds.Phone.NUMBER)
                        var fallback: Pair<String, String>? = null
                        while (cursor.moveToNext() && nameIdx != -1 && numIdx != -1) {
                            val name = cursor.getString(nameIdx) ?: continue
                            val num = cursor.getString(numIdx) ?: continue
                            val nameLow = name.lowercase()
                            if (nameLow == candidate || nameLow.startsWith(candidate)) {
                                return name to num
                            }
                            if (fallback == null) {
                                fallback = name to num
                            }
                        }
                        if (fallback != null) return fallback
                    }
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

    private fun updateNotificationText(contentText: String) {
        try {
            val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, pendingFlags)
            val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
                .setContentTitle("ASTRA Active")
                .setContentText(contentText)
                .setSmallIcon(android.R.drawable.ic_btn_speak_now)
                .setContentIntent(pendingIntent)
                .setOngoing(true)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .build()
            val nm = getSystemService(NotificationManager::class.java)
            nm.notify(NOTIFICATION_ID, notification)
        } catch (_: Exception) {}
    }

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
