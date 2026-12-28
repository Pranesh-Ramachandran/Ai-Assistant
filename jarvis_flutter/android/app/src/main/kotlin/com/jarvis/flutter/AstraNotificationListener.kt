package com.jarvis.flutter

import android.app.Notification
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * On-device NotificationListenerService for reading incoming WhatsApp/SMS messages aloud
 * and replying by voice via RemoteInput.
 *
 * Privacy & safety:
 * - Message content stays 100% on the phone (never uploaded to any server or LLM).
 * - OTPs, PINs, passwords, and bank/UPI security codes are NEVER read aloud.
 */
class AstraNotificationListener : NotificationListenerService() {

    data class IncomingMessage(
        val sender: String,
        val text: String,
        val pkg: String,
        val timestamp: Long,
        val isSensitive: Boolean,
        val replyAction: Notification.Action?,
        val remoteInput: RemoteInput?,
    )

    companion object {
        @Volatile
        var lastMessage: IncomingMessage? = null
            private set

        private val ALLOWED_PKGS = setOf(
            "com.whatsapp",
            "com.whatsapp.w4b",
            "com.google.android.apps.messaging",
            "com.android.mms",
            "com.samsung.android.messaging",
        )

        private val SENSITIVE_REGEX = Regex(
            """\b(otp|one[\s-]?time|verification\s+code|verify|cvv|pin|password|passcode|2fa|secret\s+code|bank\s+alert|debited|credited)\b""",
            RegexOption.IGNORE_CASE
        )

        fun isSensitiveContent(text: String): Boolean {
            if (SENSITIVE_REGEX.containsMatchIn(text)) return true
            // Also block standalone 4-8 digit codes accompanied by "code" / "use" / "is"
            if (Regex("""\b(?:code|use|enter)\b.{0,20}\b\d{4,8}\b""", RegexOption.IGNORE_CASE).containsMatchIn(text)) {
                return true
            }
            return false
        }

        /** Reply directly through the notification's RemoteInput without opening the app. */
        fun sendQuickReply(context: Context, messageText: String): Boolean {
            val msg = lastMessage ?: return false
            val action = msg.replyAction ?: return false
            val ri = msg.remoteInput ?: return false
            return try {
                val intent = Intent()
                val bundle = Bundle().apply {
                    putCharSequence(ri.resultKey, messageText)
                }
                RemoteInput.addResultsToIntent(arrayOf(ri), intent, bundle)
                action.actionIntent.send(context, 0, intent)
                true
            } catch (_: PendingIntent.CanceledException) {
                false
            } catch (_: Exception) {
                false
            }
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        sbn ?: return
        if (sbn.packageName !in ALLOWED_PKGS) return
        val n = sbn.notification ?: return
        if ((n.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return

        val extras = n.extras ?: return
        val sender = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString()?.trim().orEmpty()
        if (sender.isEmpty() || text.isEmpty()) return

        // Find first inline reply action (RemoteInput)
        var replyAction: Notification.Action? = null
        var remoteInput: RemoteInput? = null
        n.actions?.forEach { action ->
            val ri = action.remoteInputs?.firstOrNull()
            if (ri != null && replyAction == null) {
                replyAction = action
                remoteInput = ri
            }
        }

        val sensitive = isSensitiveContent(text)
        lastMessage = IncomingMessage(
            sender = sender,
            text = if (sensitive) "" else text,
            pkg = sbn.packageName,
            timestamp = System.currentTimeMillis(),
            isSensitive = sensitive,
            replyAction = replyAction,
            remoteInput = remoteInput,
        )

        // Only auto-announce while Hands-Free / driving mode is on
        if (!HandsFree.isOn(this)) return

        val announcement = if (sensitive) {
            "New security message from $sender. I won't read it aloud for safety."
        } else {
            "Message from $sender. Say read it or reply."
        }
        WakeWordService.instance?.announceHandsFree(announcement)
    }
}
