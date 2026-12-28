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

    fun isYes(raw: String) = clean(raw) in setOf("yes", "yeah", "yep", "yes send", "send", "send it", "yes send it", "confirm", "sure", "okay", "ok")
    fun isNo(raw: String) = clean(raw) in setOf("no", "nope", "cancel", "don't send", "dont send", "do not send", "stop", "never mind", "nevermind")

    /** Parse one or more chained commands (e.g. "turn on bluetooth and play music"). */
    fun parseAll(raw: String): List<Cmd> {
        val cleaned = clean(raw)
        if (cleaned.isEmpty()) return emptyList()
        // First try full string so message bodies containing "and" stay intact
        val parts = cleaned.split(Regex("\\s+(?:and then|then|and)\\s+"))
        if (parts.size > 1 && !cleaned.contains("saying") && !cleaned.contains("that")) {
            val parsed = parts.mapNotNull { parse(it) }
            if (parsed.size == parts.size) return parsed
        }
        return parse(cleaned)?.let { listOf(it) } ?: emptyList()
    }

    fun parse(raw: String): Cmd? {
        val t = clean(raw)
        fun m(p: String) = Regex(p).matchEntire(t)?.groupValues

        if (m("(?:turn on |start |enable )?(?:hands ?free|driving)(?: mode)?(?: on)?|i am driving|i'm driving") != null) return Cmd.Mode(true)
        if (m("(?:turn off |stop |disable |exit )(?:hands ?free|driving)(?: mode)?|(?:hands ?free|driving)(?: mode)? off") != null) return Cmd.Mode(false)

        m("(?:turn|switch) (on|off) (?:the )?(wifi|bluetooth)")?.let { return Cmd.Radio(it[2], it[1] == "on") }
        m("(?:turn |switch )?(?:the )?(wifi|bluetooth) (on|off)")?.let { return Cmd.Radio(it[1], it[2] == "on") }
        m("connect (?:to )?(?:the )?(?:my )?(wifi|bluetooth) (?:to )?(.+)")?.let { return Cmd.Connect(it[1], stripLeadingArticle(it[2])) }
        m("connect (?:to )?(.+?) (wifi|bluetooth)")?.let { return Cmd.Connect(it[2], stripLeadingArticle(it[1])) }

        m("(?:pause|stop)(?: the)?(?: music| song)?")?.let { if (t != "stop") return Cmd.Media("pause") }
        m("(?:resume|continue)(?: the)?(?: music| song)?")?.let { return Cmd.Media("play") }
        m("(?:play )?(?:the )?(next|previous) (?:song|track)")?.let { return Cmd.Media(it[1]) }

        // App-targeted playback: "play <song> on bitchord / spotify / youtube music"
        m("play (.+?) (?:on|in) (?:the )?(.+?)(?: app)?")?.let {
            val q = it[1].trim()
            val app = it[2].trim()
            return Cmd.Play(if (q in setOf("this song", "a song", "song", "music", "songs", "some music")) "" else q, app)
        }
        m("play(?: (.+))?")?.let {
            val q = it[1].trim()
            return if (q in setOf("", "music", "songs", "some music", "a song", "this song")) Cmd.Media("play") else Cmd.Play(q, null)
        }

        m("(?:send )?(?:a )?(?:whatsapp )?(?:message|text) (?:to )?(.+?) (?:saying|that) (.+)")?.let { return Cmd.Message(it[1], it[2]) }
        m("whatsapp (.+?) (?:saying|that) (.+)")?.let { return Cmd.Message(it[1], it[2]) }
        m("(?:send )?(?:a )?(?:whatsapp )?(?:message|text) (?:to )?(.+)")?.let { return Cmd.Message(it[1], "") }

        m("(?:tap|click|press)(?: on)? (.+)")?.let { return Cmd.Tap(it[1]) }
        m("type (.+)")?.let { return Cmd.Type(it[1]) }
        m("(?:open|launch) (?:the )?(.+?)(?: app)?")?.let { return Cmd.Open(it[1]) }
        return null
    }

    private val risky = Regex("\\b(pay|payment|send money|transfer|upi|gpay|google pay|phonepe|paytm|bhim|bank|banking|yono|otp|password|pin|cvv|buy|purchase|order|delete|erase|uninstall|reset)\\b")
    private val secrets = Regex("\\b(otp|password|pin|cvv)\\b")

    /** A message body is only risky if it carries a secret; "I'll pay you later" is fine. */
    fun isSensitive(cmd: Cmd): Boolean = when (cmd) {
        is Cmd.Message -> secrets.containsMatchIn(cmd.body)
        is Cmd.Tap -> risky.containsMatchIn(cmd.label)
        is Cmd.Type -> risky.containsMatchIn(cmd.text)
        is Cmd.Open -> risky.containsMatchIn(cmd.app)
        else -> false
    }

    fun isRiskyText(s: String) = risky.containsMatchIn(s.lowercase())
}
