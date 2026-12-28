package com.jarvis.flutter

/** Pure command parsing (no Android imports, so it can be tested on a PC). */
object HandsFreeParser {
    sealed class Cmd {
        data class Mode(val on: Boolean) : Cmd()
        data class Radio(val kind: String, val on: Boolean) : Cmd()
        data class Connect(val kind: String, val name: String) : Cmd()
        data class Play(val query: String, val app: String? = null) : Cmd()
        data class Media(val action: String) : Cmd()
        data class Message(val to: String, val body: String) : Cmd()
        data class Tap(val label: String) : Cmd()
        data class Type(val text: String) : Cmd()
        data class Open(val app: String) : Cmd()
        data class ReadLastMessage(val dummy: Boolean = true) : Cmd()
        data class ReplyLastMessage(val body: String) : Cmd()
        data class Navigate(val destination: String, val nearby: Boolean = false) : Cmd()
        data class WhereParked(val dummy: Boolean = true) : Cmd()
        data class CallContact(val target: String) : Cmd()
        data class SetTimer(val seconds: Int, val label: String = "") : Cmd()
        data class SetAlarm(val hour: Int, val minute: Int, val label: String = "") : Cmd()
        data class CallAction(val action: String) : Cmd()
        data class EmergencySos(val dummy: Boolean = true) : Cmd()
        data class Routine(val name: String) : Cmd()
        data class WakeBatteryMode(val drivingOrChargingOnly: Boolean) : Cmd()
    }

    fun clean(raw: String): String = raw.trim().lowercase()
        .replace(Regex("[.?!,]+"), " ").replace(Regex("\\s+"), " ").trim()
        .replace("wi-fi", "wifi").replace("wi fi", "wifi")
        .replace("blue tooth", "bluetooth")
        .replace("bit chord", "bitchord")
        .replace("whats app", "whatsapp")
        .removePrefix("hey astra ").removePrefix("astra ").removePrefix("please ").removeSuffix(" please")
        .trim()

    private fun stripLeadingArticle(s: String): String =
        s.trim().replace(Regex("^(?:my|the|a|an)\\s+"), "").trim()

    enum class DraftDecision {
        SEND,
        CANCEL,
        SET_BODY,
        REPROMPT_CONFIRM,
        CONTROL_WHILE_AWAITING_BODY,
    }

    private val noExact = setOf(
        "no", "nope", "nah", "cancel", "cancel it", "don't send", "dont send",
        "do not send", "don't send it", "dont send it", "do not send it",
        "stop", "abort", "never mind", "nevermind", "forget it", "skip"
    )
    private val noPattern = Regex(
        "^(?:no|nope|nah)(?:\\s+(?:please|thanks|thank you|cancel|cancel it|stop|abort|never ?mind|don'?t send(?: it)?|do not send(?: it)?))+$"
    )
    private val controlWords = setOf(
        "cancel", "cancel it", "cancel all", "stop", "abort", "emergency stop",
        "pause", "pause music", "pause the music", "pause song", "pause the song",
        "resume", "resume music", "continue", "next", "next song", "next track",
        "previous", "previous song", "previous track", "volume up", "volume down",
        "turn volume up", "turn volume down", "mute", "unmute", "quiet",
        "exit", "quit", "never mind", "nevermind", "hands free off", "handsfree off",
        "driving mode off", "stop hands free", "turn off hands free", "disable hands free",
        "stop driving mode", "turn off driving mode", "disable driving mode"
    )

    fun isYes(raw: String) = clean(raw) in setOf("yes", "yeah", "yep", "yes send", "send", "send it", "yes send it", "confirm", "sure", "okay", "ok")
    fun isNo(raw: String): Boolean {
        val t = clean(raw)
        return t in noExact || noPattern.matches(t)
    }

    /** True if the utterance is a control command and must never become a message body. */
    fun isControlCommand(raw: String): Boolean {
        val t = clean(raw)
        if (t.isEmpty()) return false
        return t in controlWords || isNo(t)
    }

    /** Decides how to handle a reply while a WhatsApp draft is pending. */
    fun evaluateDraftReply(pendingBody: String, transcript: String): DraftDecision {
        if (pendingBody.isEmpty()) {
            return when {
                isNo(transcript) -> DraftDecision.CANCEL
                isControlCommand(transcript) -> DraftDecision.CONTROL_WHILE_AWAITING_BODY
                else -> DraftDecision.SET_BODY
            }
        }
        return when {
            isYes(transcript) -> DraftDecision.SEND
            isNo(transcript) -> DraftDecision.CANCEL
            else -> DraftDecision.REPROMPT_CONFIRM
        }
    }

    /** Parse one or more chained commands (e.g. "open whatsapp and message amma saying reached and safe"). */
    fun parseAll(raw: String, knownContacts: List<String> = emptyList()): List<Cmd> {
        val cleaned = clean(raw)
        if (cleaned.isEmpty()) return emptyList()
        // Keep durations like "set a timer for 1 minute and 30 seconds" intact
        parseTimer(cleaned)?.let { return listOf(it) }
        // Split chained commands only outside a message body (after "saying"/"that")
        val bodyMarker = Regex("\\b(?:saying|that)\\b").find(cleaned)
        val prefix = if (bodyMarker != null) cleaned.substring(0, bodyMarker.range.first) else cleaned
        val suffix = if (bodyMarker != null) cleaned.substring(bodyMarker.range.first) else ""
        val parts = prefix.split(Regex("\\s+(?:and then|then|and)\\s+")).toMutableList()
        if (suffix.isNotEmpty() && parts.isNotEmpty()) {
            parts[parts.lastIndex] = parts.last().trimEnd() + " " + suffix
        }
        if (parts.size > 1) {
            val parsed = parts.mapNotNull { parse(it, knownContacts) }
            if (parsed.size == parts.size) return parsed
        }
        return parse(cleaned, knownContacts)?.let { listOf(it) } ?: emptyList()
    }

    /**
     * Splits "amma i am on the way" into Message("amma", "i am on the way")
     * by matching the longest known contact name at the start of the text.
     */
    fun parseMessageWithContacts(targetAndBody: String, knownContacts: List<String>): Cmd.Message? {
        val t = clean(targetAndBody)
        if (t.isEmpty() || knownContacts.isEmpty()) return null
        val sorted = knownContacts.map { clean(it) }.filter { it.isNotEmpty() }.distinct()
            .sortedByDescending { it.length }
        for (name in sorted) {
            if (t == name) return Cmd.Message(name, "")
            if (t.startsWith("$name ")) {
                return Cmd.Message(name, t.removePrefix("$name ").trim())
            }
        }
        return null
    }

    private val numberWords = mapOf(
        "a" to 1, "an" to 1, "one" to 1, "two" to 2, "three" to 3, "four" to 4, "five" to 5,
        "six" to 6, "seven" to 7, "eight" to 8, "nine" to 9, "ten" to 10,
        "fifteen" to 15, "twenty" to 20, "thirty" to 30, "forty" to 40, "forty five" to 45
    )

    /** Parses spoken durations like "5 minutes", "1 hour 30 minutes", "10 seconds", or "a minute". */
    fun parseDurationSeconds(text: String): Int? {
        val t = clean(text)
            .replace(Regex("""\b(\d+)\s*h(?:ours?|rs?)\b"""), "$1 hours")
            .replace(Regex("""\b(\d+)\s*m(?:inutes?|ins?)\b"""), "$1 minutes")
            .replace(Regex("""\b(\d+)\s*s(?:econds?|ecs?)\b"""), "$1 seconds")
        var total = 0
        val unitRegex = Regex("""(\d+|forty five|a|an|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty)\s+(hour|hours|hr|hrs|minute|minutes|min|mins|second|seconds|sec|secs)\b""")
        var matched = false
        for (match in unitRegex.findAll(t)) {
            val rawNum = match.groupValues[1]
            val value = rawNum.toIntOrNull() ?: numberWords[rawNum] ?: continue
            val unit = match.groupValues[2]
            total += when {
                unit.startsWith("h") -> value * 3600
                unit.startsWith("m") -> value * 60
                else -> value
            }
            matched = true
        }
        return if (matched && total > 0) total else null
    }

    private fun parseTimer(t: String): Cmd.SetTimer? {
        val m1 = Regex("""(?:set )?(?:a )?timer (?:for )?(.+?)(?: (?:called|named|for) (.+))?""").matchEntire(t)
        if (m1 != null) {
            val secs = parseDurationSeconds(m1.groupValues[1]) ?: return null
            val label = m1.groupValues[2].trim()
            return Cmd.SetTimer(secs, label)
        }
        val m2 = Regex("""(?:set )?(?:a )?(.+?) timer(?: (?:called|named|for) (.+))?""").matchEntire(t)
        if (m2 != null) {
            val secs = parseDurationSeconds(m2.groupValues[1]) ?: return null
            val label = m2.groupValues[2].trim()
            return Cmd.SetTimer(secs, label)
        }
        return null
    }

    /** Parses spoken alarm times like "7 am", "6:30 pm", "6 30 pm", or "18:45" into 24-hour (hour, minute). */
    fun parseAlarmTime(text: String): Pair<Int, Int>? {
        val t = text.trim().lowercase()
            .replace(Regex("""\ba\.?m\.?\b"""), "am")
            .replace(Regex("""\bp\.?m\.?\b"""), "pm")
            .replace("o'clock", "")
            .replace("oclock", "")
            .replace(Regex("""\s+"""), " ")
            .trim()
        val m = Regex("""(\d{1,2})(?:[:\s](\d{2}))?\s*(am|pm)?""").find(t) ?: return null
        var hour = m.groupValues[1].toIntOrNull() ?: return null
        val minute = m.groupValues[2].toIntOrNull() ?: 0
        val mer = m.groupValues[3]
        if (minute !in 0..59) return null
        when (mer) {
            "am" -> {
                if (hour !in 1..12) return null
                if (hour == 12) hour = 0
            }
            "pm" -> {
                if (hour !in 1..12) return null
                if (hour < 12) hour += 12
            }
            else -> {
                if (hour !in 0..23) return null
            }
        }
        return hour to minute
    }

    private fun parseAlarm(t: String): Cmd.SetAlarm? {
        val m = Regex("""(?:set (?:an )?alarm (?:for|at)|alarm (?:for|at)|wake me up at) (.+?)(?: (?:called|named|for) (.+))?""").matchEntire(t)
            ?: return null
        val hm = parseAlarmTime(m.groupValues[1]) ?: return null
        val label = m.groupValues[2].trim()
        return Cmd.SetAlarm(hm.first, hm.second, label)
    }

    fun parse(raw: String, knownContacts: List<String> = emptyList()): Cmd? {
        val t = clean(raw)
        fun m(p: String) = Regex(p).matchEntire(t)?.groupValues

        parseTimer(t)?.let { return it }
        parseAlarm(t)?.let { return it }

        // Incoming / active call handling
        if (m("(?:answer|pick up|accept)(?: (?:the )?call)?") != null) return Cmd.CallAction("answer")
        if (m("(?:decline|reject|hang up|end)(?: (?:the )?call)?") != null) return Cmd.CallAction("decline")

        // Emergency SOS
        if (m("(?:emergency|sos|help me emergency|call emergency|trigger sos)") != null) return Cmd.EmergencySos()

        // Routines
        if (m("(?:good morning|morning routine|start my day)") != null) return Cmd.Routine("morning")
        if (m("(?:good night|night routine|bedtime)") != null) return Cmd.Routine("night")

        // Battery-saver wake toggle
        if (m("(?:listen only when driving(?: or charging)?|driving only wake(?: word)?|wake battery saver on|battery saver wake on)") != null) {
            return Cmd.WakeBatteryMode(true)
        }
        if (m("(?:always listen|wake battery saver off|battery saver wake off)") != null) {
            return Cmd.WakeBatteryMode(false)
        }

        if (m("(?:turn on |start |enable )?(?:hands ?free|driving)(?: mode)?(?: on)?|i am driving|i'm driving") != null) return Cmd.Mode(true)
        if (m("(?:turn off |stop |disable |exit )(?:hands ?free|driving)(?: mode)?|(?:hands ?free|driving)(?: mode)? off") != null) return Cmd.Mode(false)

        m("(?:turn|switch) (on|off) (?:the )?(wifi|bluetooth)")?.let { return Cmd.Radio(it[2], it[1] == "on") }
        m("(?:turn |switch )?(?:the )?(wifi|bluetooth) (on|off)")?.let { return Cmd.Radio(it[1], it[2] == "on") }
        m("connect (?:to )?(?:the )?(?:my )?(wifi|bluetooth) (?:to )?(.+)")?.let { return Cmd.Connect(it[1], stripLeadingArticle(it[2])) }
        m("connect (?:to )?(.+?) (wifi|bluetooth)")?.let { return Cmd.Connect(it[2], stripLeadingArticle(it[1])) }

        m("(?:pause|stop)(?: the)?(?: music| song)?")?.let { if (t != "stop") return Cmd.Media("pause") }
        m("(?:resume|continue)(?: the)?(?: music| song)?")?.let { return Cmd.Media("play") }
        m("(?:play )?(?:the )?(next|previous)(?: (?:song|track))?")?.let { return Cmd.Media(it[1]) }
        m("(?:turn )?volume (up|down)|(?:increase|raise) (?:the )?volume|(?:decrease|lower) (?:the )?volume")?.let {
            val isUp = t.contains("up") || t.contains("increase") || t.contains("raise")
            return Cmd.Media(if (isUp) "volume_up" else "volume_down")
        }

        // App-targeted playback: "play <song> on bitchord / spotify / youtube music"
        m("play (.+?) (?:on|in) (?:the )?(.+?)(?: app)?")?.let {
            val q = it[1].trim()
            val app = it[2].trim()
            val cleanQuery = if (q in setOf("this song", "a song", "song", "music", "songs", "some music", "something")) "" else q
            if (app in setOf("background", "the background")) {
                return if (cleanQuery.isEmpty()) Cmd.Media("play") else Cmd.Play(cleanQuery, null)
            }
            return Cmd.Play(cleanQuery, app)
        }
        m("play(?: (.+))?")?.let {
            val q = it[1].trim()
            return if (q in setOf("", "music", "songs", "some music", "a song", "this song", "something")) Cmd.Media("play") else Cmd.Play(q, null)
        }

        m("(?:send )?(?:a )?(?:whatsapp )?(?:message|text) (?:to )?(.+?) (?:saying|that) (.+)")?.let { return Cmd.Message(it[1], it[2]) }
        m("whatsapp (.+?) (?:saying|that) (.+)")?.let { return Cmd.Message(it[1], it[2]) }
        m("(?:send )?(?:a )?(?:whatsapp )?(?:message|text) (?:to )?(.+)")?.let {
            val rest = it[1].trim()
            parseMessageWithContacts(rest, knownContacts)?.let { msg -> return msg }
            return Cmd.Message(rest, "")
        }

        m("(?:tap|click|press)(?: on)? (.+)")?.let { return Cmd.Tap(it[1]) }
        m("type (.+)")?.let { return Cmd.Type(it[1]) }

        // Incoming message read-aloud & quick voice reply (stays on device)
        if (m("(?:read it|read(?: the)?(?: last)? message|what did (?:they|he|she) say)") != null) return Cmd.ReadLastMessage()
        m("(?:reply|tell (?:them|him|her))(?: saying| that)? (.+)")?.let { return Cmd.ReplyLastMessage(it[1]) }

        // Navigation & parking memory
        if (m("where (?:did i park|is my car|did i leave my car)|find my car|parked location") != null) return Cmd.WhereParked()
        m("(?:take me to|navigate to|route to|directions to) (.+)")?.let { return Cmd.Navigate(it[1], false) }
        m("find (?:a |an )?(.+?)(?: nearby| near me)")?.let { return Cmd.Navigate(it[1], true) }

        // Tamil / Tanglish everyday commands
        m("(.+?)[\\s-]+(?:ku|ukku) call pannu")?.let { return Cmd.CallContact(it[1].trim()) }
        m("(.+?) open pannu")?.let { return Cmd.Open(it[1].trim()) }
        if (m("paattu podu|pattu podu|music podu") != null) return Cmd.Media("play")
        if (m("niruthu|paattu niruthu") != null) return Cmd.Media("pause")

        m("(?:open|launch) (?:the )?(.+?)(?: app)?")?.let { return Cmd.Open(it[1]) }
        return null
    }

    private val risky = Regex("\\b(pay|payment|send money|transfer|upi|gpay|google pay|phonepe|paytm|bhim|bank|banking|yono|otp|password|pin|cvv|buy|purchase|order|delete|erase|uninstall|reset)\\b")
    private val secrets = Regex("\\b(otp|password|pin|cvv)\\b")

    /** A message body is only risky if it carries a secret; "I'll pay you later" is fine. */
    fun isSensitive(cmd: Cmd): Boolean = when (cmd) {
        is Cmd.Message -> secrets.containsMatchIn(cmd.body)
        is Cmd.ReplyLastMessage -> secrets.containsMatchIn(cmd.body)
        is Cmd.Tap -> risky.containsMatchIn(cmd.label)
        is Cmd.Type -> risky.containsMatchIn(cmd.text)
        is Cmd.Open -> risky.containsMatchIn(cmd.app)
        else -> false
    }

    fun isRiskyText(s: String) = risky.containsMatchIn(s.lowercase())
}
