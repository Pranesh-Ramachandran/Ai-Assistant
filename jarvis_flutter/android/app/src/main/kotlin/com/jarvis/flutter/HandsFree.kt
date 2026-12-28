package com.jarvis.flutter

import android.app.KeyguardManager
import android.app.SearchManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.AlarmClock
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.MediaStore
import android.provider.Settings
import android.telecom.TelecomManager
import android.view.KeyEvent
import android.view.accessibility.AccessibilityNodeInfo
import com.jarvis.flutter.HandsFreeParser.Cmd
import org.json.JSONObject

/** Runs parsed voice commands with multi-turn WhatsApp flow, contact aliases, BitChord play, and audio ducking. */
object HandsFree {
    data class PendingMessage(val displayName: String, val number: String, val body: String)

    private val main = Handler(Looper.getMainLooper())
    private var pending: PendingMessage? = null
    private var pendingAt = 0L
    private var awaitingWhatsappContact = false
    private var whatsappContextAt = 0L
    private var focusRequest: AudioFocusRequest? = null
    val recentHistory: ArrayDeque<String> = ArrayDeque()

    private fun recordHistory(heard: String, action: String) {
        recentHistory.addFirst("$heard -> $action")
        while (recentHistory.size > 20) recentHistory.removeLast()
    }

    private fun prefs(c: Context) = c.getSharedPreferences("astra_prefs", Context.MODE_PRIVATE)
    fun isOn(c: Context) = prefs(c).getBoolean("hands_free", false)

    fun isDrivingOrChargingOnly(c: Context): Boolean =
        prefs(c).getBoolean("wake_driving_or_charging_only", false)

    fun setDrivingOrChargingOnly(c: Context, enabled: Boolean) {
        prefs(c).edit().putBoolean("wake_driving_or_charging_only", enabled).apply()
    }

    fun isCharging(c: Context): Boolean {
        val status = c.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
            ?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        return status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
    }

    fun getBatteryPercent(c: Context): Int {
        val intent = c.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED)) ?: return -1
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
        return if (level >= 0 && scale > 0) (level * 100) / scale else -1
    }

    /** True if the background wake-word mic should run right now (respects driving/charging battery toggle). */
    fun shouldListenNow(c: Context): Boolean {
        if (!isDrivingOrChargingOnly(c)) return true
        return isOn(c) || isCharging(c)
    }

    fun getSosNumber(c: Context): String = prefs(c).getString("sos_number", "").orEmpty()

    fun setSosNumber(c: Context, number: String) {
        prefs(c).edit().putString("sos_number", number.trim()).apply()
    }

    @Volatile
    private var sosCountdownActive: Boolean = false

    /** Emergency Pilot abort: cancels queued retries, SOS countdown, WhatsApp drafts, and audio ducking immediately. */
    fun cancelPending(c: Context? = null) {
        main.removeCallbacksAndMessages(null)
        sosCountdownActive = false
        pending = null
        awaitingWhatsappContact = false
        c?.let { duckAudio(it, false) }
    }

    /** Temporarily duck background music/navigation while ASTRA listens or speaks. */
    fun duckAudio(c: Context, duck: Boolean) {
        val am = c.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                if (duck) {
                    val req = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                        .setAudioAttributes(
                            AudioAttributes.Builder()
                                .setUsage(AudioAttributes.USAGE_ASSISTANT)
                                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                                .build()
                        )
                        .build()
                        .also { focusRequest = it }
                    am.requestAudioFocus(req)
                } else {
                    focusRequest?.let { am.abandonAudioFocusRequest(it) }
                }
            }
        } catch (_: Exception) {}
    }

    /** Returns false if this isn't a local command, so the server reply is used instead. */
    fun handle(c: Context, transcript: String, say: (String) -> Unit): Boolean {
        val now = System.currentTimeMillis()
        val quickClean = HandsFreeParser.clean(transcript)
        if (quickClean in setOf("abort", "cancel all", "emergency stop") ||
            (sosCountdownActive && quickClean in setOf("cancel", "stop", "no"))) {
            cancelPending(c)
            recordHistory(transcript, "aborted pending action")
            say("Stopped, sir.")
            return true
        }
        if (quickClean in setOf("enroll my voice", "learn my voice", "save my voice", "train my voice")) {
            val samples = FreeWakeWordManager.lastCommandSamples
            if (samples != null && LocalVoicePrint.enroll(c, samples)) {
                say("Voice print updated on this phone, sir. Say it once more in a quiet spot to make it stronger.")
            } else {
                say("I couldn't get a clear sample. Try saying enroll my voice again.")
            }
            return true
        }
        if (quickClean in setOf("reset voice print", "clear voice print", "forget my voice")) {
            LocalVoicePrint.clear(c)
            say("On-device voice print cleared, sir.")
            return true
        }

        // 1. Multi-turn WhatsApp draft confirmation
        val waiting = pending?.takeIf { now - pendingAt < 30_000 }
        if (waiting != null) {
            when (HandsFreeParser.evaluateDraftReply(waiting.body, transcript)) {
                HandsFreeParser.DraftDecision.CANCEL -> {
                    pending = null
                    say("Cancelled, sir.")
                    return true
                }
                HandsFreeParser.DraftDecision.SEND -> {
                    pending = null
                    runCatching { send(c, waiting, say) }.onFailure { say("I couldn't open WhatsApp.") }
                    return true
                }
                HandsFreeParser.DraftDecision.REPROMPT_CONFIRM -> {
                    pending = waiting
                    pendingAt = now
                    say("Sorry, say yes to send to ${waiting.displayName}, or no to cancel.")
                    return true
                }
                HandsFreeParser.DraftDecision.CONTROL_WHILE_AWAITING_BODY -> {
                    pending = null
                    val cmd = HandsFreeParser.parse(transcript)
                    if (cmd != null) {
                        run(c, cmd, say)
                    } else {
                        say("Message cancelled, sir.")
                    }
                    return true
                }
                HandsFreeParser.DraftDecision.SET_BODY -> {
                    setDraftWithResolved(waiting.displayName, waiting.number, transcript.trim(), say)
                    return true
                }
            }
        }
        pending = null

        // 2. Conversational WhatsApp follow-up: user just opened WhatsApp and now says a contact name
        if (awaitingWhatsappContact && now - whatsappContextAt < 20_000) {
            val cleaned = HandsFreeParser.clean(transcript)
            if (HandsFreeParser.isNo(cleaned)) {
                awaitingWhatsappContact = false
                say("Okay, sir.")
                return true
            }
            if (HandsFreeParser.parse(transcript) == null && cleaned.split(" ").size <= 3) {
                val resolved = resolveContact(c, cleaned)
                when (resolved) {
                    is ContactMatcher.MatchResult.Exact -> {
                        awaitingWhatsappContact = false
                        setDraftWithResolved(resolved.contact.displayName, resolved.contact.number, "", say)
                        return true
                    }
                    is ContactMatcher.MatchResult.Ambiguous -> {
                        val names = resolved.candidates.take(3).joinToString(", ") { it.displayName }
                        say("I found $names. Say the full contact name, sir.")
                        awaitingWhatsappContact = true
                        whatsappContextAt = now
                        return true
                    }
                    is ContactMatcher.MatchResult.NotFound -> Unit
                }
            }
            awaitingWhatsappContact = false
        }

        // 3. Parse single or chained commands ("turn on bluetooth and play music")
        val lower = transcript.lowercase()
        val knownNames = if (lower.contains("message") || lower.contains("text") || lower.contains("whatsapp")) {
            loadKnownContactNames(c)
        } else {
            emptyList()
        }
        val cmds = HandsFreeParser.parseAll(transcript, knownNames)
        if (cmds.isEmpty()) return false

        val first = cmds.first()
        if (first is Cmd.Mode) {
            prefs(c).edit().putBoolean("hands_free", first.on).apply()
            say(if (first.on) "Hands free on, sir. I'm listening." else "Hands free off.")
            return true
        }

        val locked = (c.getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager).isKeyguardLocked
        if (locked && cmds.any { it !is Cmd.Media }) {
            say("Unlock your phone for that, sir.")
            return true
        }

        // Keep biometric gate for payment/banking apps, OTPs, passwords, buying, and deleting
        for (cmd in cmds) {
            val inMoneyApp = (cmd is Cmd.Tap || cmd is Cmd.Type) &&
                isMoneyPackage(ScreenReaderService.instance?.rootInActiveWindow?.packageName?.toString())
            if (inMoneyApp || HandsFreeParser.isSensitive(cmd)) {
                say("That needs your fingerprint. Only do it when you're safely stopped.")
                BiometricGateActivity.request(c) { ok ->
                    if (ok) main.postDelayed({ run(c, cmd, say) }, 500) else say("Not verified, so I didn't do it.")
                }
                return true
            }
        }

        // Execute commands sequentially with a tiny gap for multi-step commands
        cmds.forEachIndexed { idx, cmd ->
            if (idx == 0) run(c, cmd, say)
            else main.postDelayed({ run(c, cmd, say) }, idx * 900L)
        }
        return true
    }

    private fun isMoneyPackage(p: String?) = p != null &&
        listOf("paisa", "phonepe", "paytm", "bank", "upi", "sbi", "dreamplug").any { p.contains(it, true) }

    private fun resolveAppPackage(c: Context, rawName: String): Pair<String, String>? {
        val query = rawName.trim().lowercase()
        val compact = query.replace(Regex("""\s+"""), "")
        val known = mapOf(
            "astra" to c.packageName,
            "jarvis" to c.packageName,
            "youtube" to "com.google.android.youtube",
            "youtube music" to "com.google.android.apps.youtube.music",
            "spotify" to "com.spotify.music",
            "apple music" to "com.apple.android.music",
            "bitchord" to "com.music.bitchord",
            "discord" to "com.discord",
            "whatsapp" to "com.whatsapp",
            "instagram" to "com.instagram.android",
            "maps" to "com.google.android.apps.maps",
            "chrome" to "com.android.chrome",
            "settings" to "com.android.settings",
            "camera" to "com.android.camera",
        )
        val pm = c.packageManager
        val knownPkg = known[query] ?: known[compact]
        if (knownPkg != null && pm.getLaunchIntentForPackage(knownPkg) != null) {
            return rawName to knownPkg
        }
        val apps = pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
        val match = apps.firstOrNull {
            val lbl = it.loadLabel(pm).toString().lowercase()
            lbl == query || lbl.replace(Regex("""\s+"""), "") == compact
        } ?: apps.firstOrNull {
            val lbl = it.loadLabel(pm).toString().lowercase()
            lbl.contains(query) || lbl.replace(Regex("""\s+"""), "").contains(compact)
        }
        return match?.let { it.loadLabel(pm).toString() to it.activityInfo.packageName }
    }

    private fun run(c: Context, cmd: Cmd, say: (String) -> Unit) {
        try {
            when (cmd) {
                is Cmd.Mode -> Unit
                is Cmd.Media -> media(c, cmd.action, say)
                is Cmd.Play -> playSong(c, cmd.query, cmd.app, say)
                is Cmd.Radio -> {
                    val action = if (cmd.kind == "wifi" && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        Settings.Panel.ACTION_INTERNET_CONNECTIVITY
                    } else {
                        settingsAction(cmd.kind)
                    }
                    start(c, Intent(action))
                    val labelKey = if (cmd.kind == "wifi") "wi-fi" else "bluetooth"
                    retry(
                        say = say,
                        fail = "I opened ${cmd.kind} settings but couldn't flip the switch.",
                        attempt = {
                            val sw = find { node ->
                                if (!node.isCheckable) return@find false
                                val parentText = node.parent?.let { p ->
                                    (0 until p.childCount).joinToString(" ") { idx -> p.getChild(idx)?.text?.toString().orEmpty() }
                                }.orEmpty().lowercase()
                                val selfText = "${node.text?.toString().orEmpty()} ${node.contentDescription?.toString().orEmpty()}".lowercase()
                                parentText.contains(labelKey) || parentText.contains(cmd.kind) || selfText.contains(labelKey) || selfText.contains(cmd.kind)
                            } ?: find { it.isCheckable } ?: return@retry false
                            sw.isChecked == cmd.on || click(sw)
                        },
                        done = {
                            val verified = if (cmd.kind == "wifi") {
                                val wm = c.applicationContext.getSystemService(Context.WIFI_SERVICE) as? android.net.wifi.WifiManager
                                wm?.isWifiEnabled == cmd.on
                            } else {
                                val bm = c.getSystemService(Context.BLUETOOTH_SERVICE) as? android.bluetooth.BluetoothManager
                                bm?.adapter?.isEnabled == cmd.on
                            }
                            if (verified) {
                                say("${cmd.kind} ${if (cmd.on) "on" else "off"}, sir.")
                            } else {
                                say("I tapped the ${cmd.kind} switch, but couldn't confirm it changed.")
                            }
                        }
                    )
                }
                is Cmd.Connect -> {
                    start(c, Intent(settingsAction(cmd.kind)))
                    retry(say, "I couldn't find ${cmd.name} in the list.", {
                        find { it.text?.toString()?.contains(cmd.name, true) == true }?.let { click(it) } == true
                    }) { say("Tapped ${cmd.name}, sir. It should connect if it's saved.") }
                }
                is Cmd.Message -> draft(c, cmd, say)
                is Cmd.Tap -> say(if (ScreenReaderService.instance?.clickByText(cmd.label) == true) "Tapped." else "I couldn't find ${cmd.label}.")
                is Cmd.Type -> say(if (ScreenReaderService.instance?.inputText(cmd.text) == true) "Typed." else "I couldn't find a text box.")
                is Cmd.Open -> open(c, cmd.app, say)
                is Cmd.ReadLastMessage -> {
                    val msg = AstraNotificationListener.lastMessage
                    when {
                        msg == null -> say("No recent messages, sir.")
                        msg.isSensitive -> say("Security message from ${msg.sender}. I won't read it aloud.")
                        else -> say("${msg.sender} says: ${msg.text}")
                    }
                    recordHistory("read message", msg?.sender ?: "none")
                }
                is Cmd.ReplyLastMessage -> {
                    val msg = AstraNotificationListener.lastMessage
                    if (msg == null) {
                        say("No recent message to reply to, sir.")
                    } else if (AstraNotificationListener.sendQuickReply(c, cmd.body)) {
                        say("Replied to ${msg.sender}, sir.")
                        recordHistory("reply ${msg.sender}", cmd.body)
                    } else {
                        say("Couldn't send quick reply. Enable ASTRA Message Reader in notification access.")
                    }
                }
                is Cmd.Navigate -> {
                    val uri = if (cmd.nearby) {
                        Uri.parse("geo:0,0?q=${Uri.encode(cmd.destination)}")
                    } else {
                        Uri.parse("google.navigation:q=${Uri.encode(cmd.destination)}")
                    }
                    start(c, Intent(Intent.ACTION_VIEW, uri).setPackage("com.google.android.apps.maps"))
                    say(if (cmd.nearby) "Searching for ${cmd.destination} nearby in Maps, sir." else "Starting route to ${cmd.destination}, sir.")
                    recordHistory("navigate", cmd.destination)
                }
                is Cmd.WhereParked -> {
                    val loc = CarBluetoothReceiver.getParkedLocation(c)
                    if (loc == null) {
                        say("I don't have a saved parking pin yet, sir.")
                    } else {
                        val (lat, lon, ts) = loc
                        val timeStr = java.text.SimpleDateFormat("h:mm a", java.util.Locale.getDefault()).format(java.util.Date(ts))
                        start(c, Intent(Intent.ACTION_VIEW, Uri.parse("geo:$lat,$lon?q=$lat,$lon(Parked+Car)")).setPackage("com.google.android.apps.maps"))
                        say("Opening your car location saved at $timeStr, sir.")
                    }
                }
                is Cmd.CallContact -> {
                    when (val resolved = resolveContact(c, cmd.target)) {
                        is ContactMatcher.MatchResult.Exact -> {
                            val canCall = c.checkSelfPermission(android.Manifest.permission.CALL_PHONE) == PackageManager.PERMISSION_GRANTED
                            start(c, Intent(if (canCall) Intent.ACTION_CALL else Intent.ACTION_DIAL, Uri.parse("tel:${resolved.contact.number}")))
                            say("Calling ${resolved.contact.displayName}, sir.")
                            recordHistory("call", resolved.contact.displayName)
                        }
                        is ContactMatcher.MatchResult.Ambiguous -> {
                            val names = resolved.candidates.take(3).joinToString(", ") { it.displayName }
                            say("Which one do you mean: $names? Say the full contact name.")
                        }
                        is ContactMatcher.MatchResult.NotFound -> {
                            say("I couldn't find ${cmd.target} in your contacts, sir.")
                        }
                    }
                }
                is Cmd.SetTimer -> {
                    val intent = Intent(AlarmClock.ACTION_SET_TIMER).apply {
                        putExtra(AlarmClock.EXTRA_LENGTH, cmd.seconds)
                        putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                        if (cmd.label.isNotBlank()) putExtra(AlarmClock.EXTRA_MESSAGE, cmd.label)
                    }
                    if (intent.resolveActivity(c.packageManager) != null) {
                        start(c, intent)
                        val desc = formatDuration(cmd.seconds)
                        say(if (cmd.label.isNotBlank()) "Timer set for $desc for ${cmd.label}, sir." else "Timer set for $desc, sir.")
                        recordHistory("timer", "$desc ${cmd.label}".trim())
                    } else {
                        say("I couldn't find a clock app to set that timer, sir.")
                    }
                }
                is Cmd.SetAlarm -> {
                    val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                        putExtra(AlarmClock.EXTRA_HOUR, cmd.hour)
                        putExtra(AlarmClock.EXTRA_MINUTES, cmd.minute)
                        putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                        if (cmd.label.isNotBlank()) putExtra(AlarmClock.EXTRA_MESSAGE, cmd.label)
                    }
                    if (intent.resolveActivity(c.packageManager) != null) {
                        start(c, intent)
                        val cal = java.util.Calendar.getInstance().apply {
                            set(java.util.Calendar.HOUR_OF_DAY, cmd.hour)
                            set(java.util.Calendar.MINUTE, cmd.minute)
                        }
                        val timeStr = java.text.SimpleDateFormat("h:mm a", java.util.Locale.getDefault()).format(cal.time)
                        say(if (cmd.label.isNotBlank()) "Alarm set for $timeStr for ${cmd.label}, sir." else "Alarm set for $timeStr, sir.")
                        recordHistory("alarm", "$timeStr ${cmd.label}".trim())
                    } else {
                        say("I couldn't find a clock app to set that alarm, sir.")
                    }
                }
                is Cmd.CallAction -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                        say("Voice call control requires Android 9 or newer, sir.")
                        return
                    }
                    if (c.checkSelfPermission(android.Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) {
                        say("Please allow Phone call permission for ASTRA to ${cmd.action} calls, sir.")
                        return
                    }
                    val tm = c.getSystemService(Context.TELECOM_SERVICE) as? TelecomManager
                    if (tm == null) {
                        say("Couldn't access the phone service, sir.")
                        return
                    }
                    @Suppress("DEPRECATION")
                    if (cmd.action == "answer") {
                        tm.acceptRingingCall()
                        say("Answering call, sir.")
                        recordHistory("call", "answered")
                    } else {
                        tm.endCall()
                        say("Call declined, sir.")
                        recordHistory("call", "declined")
                    }
                }
                is Cmd.EmergencySos -> {
                    val number = getSosNumber(c).ifBlank { "112" }
                    sosCountdownActive = true
                    say("Emergency SOS to $number in 5 seconds. Say cancel or abort to stop.")
                    recordHistory("sos", "countdown started ($number)")
                    main.postDelayed({
                        if (!sosCountdownActive) return@postDelayed
                        sosCountdownActive = false
                        // Use ACTION_DIAL for safety unless user explicitly configured a personal number with CALL_PHONE
                        val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$number"))
                        start(c, intent)
                        say("Opening emergency dialer for $number, sir.")
                        recordHistory("sos", "opened dialer ($number)")
                    }, 5000L)
                }
                is Cmd.Routine -> {
                    val cal = java.util.Calendar.getInstance()
                    val timeStr = java.text.SimpleDateFormat("h:mm a", java.util.Locale.getDefault()).format(cal.time)
                    val dateStr = java.text.SimpleDateFormat("EEEE, MMMM d", java.util.Locale.getDefault()).format(cal.time)
                    val pct = getBatteryPercent(c)
                    val batText = if (pct >= 0) "Battery is at $pct percent." else ""
                    if (cmd.name == "morning") {
                        val lastMsg = AstraNotificationListener.lastMessage
                        val msgText = if (lastMsg != null && !lastMsg.isSensitive) {
                            " You have a recent message from ${lastMsg.sender}."
                        } else ""
                        say("Good morning, sir. It's $timeStr on $dateStr. $batText$msgText")
                        recordHistory("routine", "morning")
                    } else {
                        prefs(c).edit().putBoolean("hands_free", false).apply()
                        media(c, "pause") {}
                        say("Good night, sir. Hands-free mode off and music paused. $batText")
                        recordHistory("routine", "night")
                    }
                }
                is Cmd.WakeBatteryMode -> {
                    setDrivingOrChargingOnly(c, cmd.drivingOrChargingOnly)
                    WakeWordService.instance?.updateWakeListeningState()
                    val msg = if (cmd.drivingOrChargingOnly) {
                        "Battery saver wake enabled. I'll listen only when driving or charging, sir."
                    } else {
                        "Always-listen wake mode enabled, sir."
                    }
                    say(msg)
                    recordHistory("wake mode", if (cmd.drivingOrChargingOnly) "driving/charging" else "always")
                }
            }
        } catch (_: Exception) {
            say("That didn't work, sir.")
        }
    }

    private fun playSong(c: Context, query: String, appName: String?, say: (String) -> Unit) {
        val target = appName?.let { resolveAppPackage(c, it) }
        val targetPkg = target?.second
        val targetLabel = target?.first ?: appName

        if (query.isBlank() && targetPkg != null) {
            c.packageManager.getLaunchIntentForPackage(targetPkg)?.let { start(c, it) }
            val am = c.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            am?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY))
            am?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PLAY))
            say("Playing on $targetLabel, sir.")
            return
        }

        val searchIntent = Intent(MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH).apply {
            putExtra(MediaStore.EXTRA_MEDIA_FOCUS, "vnd.android.cursor.item/*")
            putExtra(SearchManager.QUERY, query)
            if (targetPkg != null) setPackage(targetPkg)
        }
        if (searchIntent.resolveActivity(c.packageManager) != null) {
            start(c, searchIntent)
            say(if (targetLabel != null) "Playing $query on $targetLabel, sir." else "Playing $query, sir.")
            return
        }

        if (targetPkg != null) {
            c.packageManager.getLaunchIntentForPackage(targetPkg)?.let { start(c, it) }
            say("Opened $targetLabel for $query, sir.")
            return
        }

        start(c, Intent(Intent.ACTION_VIEW, Uri.parse("https://music.youtube.com/search?q=${Uri.encode(query)}")))
        say("Searching for $query, sir.")
    }

    private fun settingsAction(kind: String) =
        if (kind == "wifi") Settings.ACTION_WIFI_SETTINGS else Settings.ACTION_BLUETOOTH_SETTINGS

    private fun formatDuration(totalSeconds: Int): String {
        val h = totalSeconds / 3600
        val m = (totalSeconds % 3600) / 60
        val s = totalSeconds % 60
        return buildList {
            if (h > 0) add("$h ${if (h == 1) "hour" else "hours"}")
            if (m > 0) add("$m ${if (m == 1) "minute" else "minutes"}")
            if (s > 0) add("$s ${if (s == 1) "second" else "seconds"}")
        }.joinToString(" ")
    }

    private fun start(c: Context, i: Intent) = c.startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))

    private fun media(c: Context, action: String, say: (String) -> Unit) {
        val am = c.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        when (action) {
            "volume_up" -> {
                am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI)
                say("Volume up, sir.")
                return
            }
            "volume_down" -> {
                am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI)
                say("Volume down, sir.")
                return
            }
        }
        val code = when (action) {
            "pause" -> KeyEvent.KEYCODE_MEDIA_PAUSE
            "next" -> KeyEvent.KEYCODE_MEDIA_NEXT
            "previous" -> KeyEvent.KEYCODE_MEDIA_PREVIOUS
            else -> KeyEvent.KEYCODE_MEDIA_PLAY
        }
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, code))
        am.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, code))
        say("Done, sir.")
    }

    private fun open(c: Context, name: String, say: (String) -> Unit) {
        val resolved = resolveAppPackage(c, name)
        val launch = resolved?.let { c.packageManager.getLaunchIntentForPackage(it.second) }
        if (launch == null) { say("I couldn't find $name, sir."); return }
        start(c, launch)
        if (resolved.second.contains("whatsapp", true)) {
            awaitingWhatsappContact = true
            whatsappContextAt = System.currentTimeMillis()
            say("Opened WhatsApp, sir.")
        } else {
            say("Opened ${resolved.first}, sir.")
        }
    }

    private fun setDraftWithResolved(displayName: String, number: String, body: String, say: (String) -> Unit) {
        pending = PendingMessage(displayName, number, body)
        pendingAt = System.currentTimeMillis()
        say(if (body.isEmpty()) "What should I tell $displayName?" else "To $displayName: $body. Send it?")
    }

    /** Resolve contact strictly BEFORE confirming so read-back uses saved name and exact number. */
    private fun draft(c: Context, m: Cmd.Message, say: (String) -> Unit) {
        when (val resolved = resolveContact(c, m.to)) {
            is ContactMatcher.MatchResult.Exact ->
                setDraftWithResolved(resolved.contact.displayName, resolved.contact.number, m.body, say)
            is ContactMatcher.MatchResult.Ambiguous -> {
                val names = resolved.candidates.take(3).joinToString(", ") { it.displayName }
                say("Which one do you mean: $names? Say the full contact name.")
            }
            is ContactMatcher.MatchResult.NotFound ->
                say("I couldn't find ${m.to} in your contacts.")
        }
    }

    private fun resolveContact(c: Context, name: String): ContactMatcher.MatchResult {
        val raw = loadAllContacts(c, name)
        return ContactMatcher.resolve(name, raw)
    }

    /** Loads display names and quick-contact keys for contact-aware message parsing. */
    private fun loadKnownContactNames(c: Context): List<String> {
        val names = mutableSetOf<String>()
        try {
            val qp = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val raw = qp.getString("flutter.jarvis_quick_contacts_v1", null)
            if (!raw.isNullOrBlank()) {
                val json = JSONObject(raw)
                val keys = json.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    names.add(k)
                    json.optJSONObject(k)?.optString("displayName")?.takeIf { it.isNotBlank() }?.let { names.add(it) }
                }
            }
        } catch (_: Exception) {}
        if (c.checkSelfPermission(android.Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED) {
            c.contentResolver.query(
                Phone.CONTENT_URI,
                arrayOf(Phone.DISPLAY_NAME),
                null,
                null,
                null
            )?.use {
                while (it.moveToNext()) {
                    it.getString(0)?.takeIf { s -> s.isNotBlank() }?.let { names.add(it) }
                }
            }
        }
        return names.toList()
    }

    /** Loads matching candidates from QuickContacts + Android ContactsContract for ContactMatcher. */
    private fun loadAllContacts(c: Context, query: String): List<ContactMatcher.ContactEntry> {
        val aliases = ContactMatcher.aliasesFor(query)
        val found = mutableListOf<ContactMatcher.ContactEntry>()

        // 1. QuickContactsService prefs
        try {
            val qp = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val raw = qp.getString("flutter.jarvis_quick_contacts_v1", null)
            if (!raw.isNullOrBlank()) {
                val json = JSONObject(raw)
                val keys = json.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val obj = json.optJSONObject(k) ?: continue
                    val displayName = obj.optString("displayName", k)
                    val number = obj.optString("number", "")
                    if (number.isNotBlank() && aliases.any { a -> k.lowercase().contains(a) || displayName.lowercase().contains(a) }) {
                        found.add(ContactMatcher.ContactEntry(displayName, number))
                    }
                }
            }
        } catch (_: Exception) {}

        // 2. Android ContactsContract
        if (c.checkSelfPermission(android.Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED) {
            for (alias in aliases) {
                c.contentResolver.query(
                    Phone.CONTENT_URI,
                    arrayOf(Phone.DISPLAY_NAME, Phone.NUMBER),
                    "${Phone.DISPLAY_NAME} LIKE ?",
                    arrayOf("%$alias%"),
                    null
                )?.use {
                    while (it.moveToNext()) {
                        val disp = it.getString(0).orEmpty()
                        val num = it.getString(1).orEmpty()
                        if (disp.isNotBlank() && num.isNotBlank()) {
                            found.add(ContactMatcher.ContactEntry(disp, num))
                        }
                    }
                }
            }
        }
        return found
    }

    private fun send(c: Context, m: PendingMessage, say: (String) -> Unit) {
        val pm = c.packageManager
        val waPkg = when {
            pm.getLaunchIntentForPackage("com.whatsapp") != null -> "com.whatsapp"
            pm.getLaunchIntentForPackage("com.whatsapp.w4b") != null -> "com.whatsapp.w4b"
            else -> {
                say("WhatsApp isn't installed, sir.")
                return
            }
        }
        start(
            c,
            Intent(Intent.ACTION_VIEW, Uri.parse("https://wa.me/${m.number}?text=${Uri.encode(m.body)}"))
                .setPackage(waPkg)
        )
        retry(say, "The message is typed in WhatsApp but I couldn't press send.", {
            find(waPkg) { it.viewIdResourceName == "$waPkg:id/send" }?.let { click(it) } == true
        }) { say("Sent to ${m.displayName}, sir.") }
    }

    private fun retry(say: (String) -> Unit, fail: String, attempt: () -> Boolean, left: Int = 6, done: () -> Unit = { say("Done, sir.") }) {
        main.postDelayed({
            when {
                ScreenReaderService.instance == null -> say("Turn on ASTRA Screen Reader in accessibility settings first.")
                attempt() -> done()
                left > 1 -> retry(say, fail, attempt, left - 1, done)
                else -> say(fail)
            }
        }, 700)
    }

    /** Searches every window, because our own overlay may be the active one. */
    private fun find(pkg: String? = null, test: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo? {
        val service = ScreenReaderService.instance ?: return null
        fun walk(n: AccessibilityNodeInfo, d: Int): AccessibilityNodeInfo? {
            if (test(n)) return n
            if (d > 25) return null
            for (i in 0 until n.childCount) n.getChild(i)?.let { child -> walk(child, d + 1)?.let { return it } }
            return null
        }
        for (root in service.windows.mapNotNull { it.root }) {
            val p = root.packageName?.toString()
            if (p == service.packageName || (pkg != null && p != pkg)) continue
            walk(root, 0)?.let { return it }
        }
        return null
    }

    private fun click(node: AccessibilityNodeInfo): Boolean {
        var n: AccessibilityNodeInfo? = node
        while (n != null && !n.isClickable) n = n.parent
        return n?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true
    }
}
