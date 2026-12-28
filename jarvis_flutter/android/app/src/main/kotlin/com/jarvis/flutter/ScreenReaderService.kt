package com.jarvis.flutter

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.accessibilityservice.GestureDescription
import android.graphics.Path
import android.os.Build
import android.os.Bundle
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject

/**
 * JARVIS Screen Reader & Automation Service
 *
 * 1. Screen Awareness & Visual Intelligence:
 *    Reads visible UI text trees so JARVIS can summarize articles, explain screens,
 *    and extract key information (phone numbers, addresses, dates).
 *
 * 2. Device & App Automation (Hands-Free Control):
 *    Executes UI macros via Accessibility actions and gesture dispatching
 *    (e.g., clicking buttons by text, scrolling, typing text, pressing back/home).
 */
class ScreenReaderService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: ScreenReaderService? = null
            private set

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var lastContext: ScreenContext = ScreenContext()
            private set

        @Volatile
        var isLockdownActive: Boolean = false
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        isRunning = true
        serviceInfo = serviceInfo.apply {
            feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
            flags = AccessibilityServiceInfo.FLAG_REPORT_VIEW_IDS or
                    AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS or
                    AccessibilityServiceInfo.FLAG_RETRIEVE_INTERACTIVE_WINDOWS or
                    AccessibilityServiceInfo.DEFAULT
            notificationTimeout = 100
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        event ?: return
        val pkg = event.packageName?.toString() ?: ""

        // Kiosk Anti-Escape Guard during Emergency Phone Lockdown
        if (isLockdownActive && pkg.isNotEmpty() && pkg != "com.jarvis.flutter") {
            val cls = event.className?.toString()?.lowercase() ?: ""
            val isBiometricUi = cls.contains("biometric") || cls.contains("fingerprint") || pkg.contains("biometric")
            if (!isBiometricUi) {
                try {
                    val launchIntent = android.content.Intent(this, MainActivity::class.java).apply {
                        addFlags(
                            android.content.Intent.FLAG_ACTIVITY_NEW_TASK or
                            android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                            android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP
                        )
                    }
                    startActivity(launchIntent)
                } catch (_: Exception) {}
                return
            }
        }

        // Battery optimization: do NOT walk/scrape the entire screen tree on every event.
        // Full text is collected on-demand via captureCurrentScreen() when ASTRA asks for it.
        if (pkg.isNotEmpty() && pkg != packageName) {
            lastContext = ScreenContext(
                packageName  = pkg,
                windowTitle  = event.className?.toString() ?: "",
                contentText  = "",
                eventType    = AccessibilityEvent.eventTypeToString(event.eventType),
                timestamp    = System.currentTimeMillis(),
            )
        }
    }

    override fun onInterrupt() {
        isRunning = false
    }

    override fun onDestroy() {
        super.onDestroy()
        if (instance == this) {
            instance = null
        }
        isRunning = false
    }

    // ── Screen Intelligence ──────────────────────────────────────────────────

    fun captureCurrentScreen(): ScreenContext {
        val root = rootInActiveWindow
        val text = if (root != null) collectText(root) else ""
        val ctx = ScreenContext(
            packageName = root?.packageName?.toString() ?: lastContext.packageName,
            windowTitle = root?.className?.toString() ?: lastContext.windowTitle,
            contentText = if (text.isNotEmpty()) text else lastContext.contentText,
            eventType = "ON_DEMAND_CAPTURE",
            timestamp = System.currentTimeMillis()
        )
        lastContext = ctx
        return ctx
    }

    private fun collectText(node: AccessibilityNodeInfo, depth: Int = 0): String {
        if (depth > 10) return ""
        val sb = StringBuilder()
        val text = node.text?.toString()?.trim()
        val desc = node.contentDescription?.toString()?.trim()
        if (!text.isNullOrEmpty()) sb.append(text).append(' ')
        if (!desc.isNullOrEmpty() && desc != text) sb.append(desc).append(' ')
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { child ->
                sb.append(collectText(child, depth + 1))
            }
        }
        return sb.toString()
    }

    // ── UI Automation & Macro Execution ──────────────────────────────────────

    /**
     * Click any UI node matching the given text or description.
     * Climbs up to the clickable parent if the matching node itself isn't clickable.
     */
    fun clickByText(query: String): Boolean {
        val root = rootInActiveWindow ?: return false
        val matchingNodes = mutableListOf<AccessibilityNodeInfo>()
        findNodesByText(root, query.lowercase().trim(), matchingNodes)

        for (node in matchingNodes) {
            var current: AccessibilityNodeInfo? = node
            while (current != null) {
                if (current.isClickable) {
                    val clicked = current.performAction(AccessibilityNodeInfo.ACTION_CLICK)
                    if (clicked) return true
                }
                current = current.parent
            }
        }
        return false
    }

    private fun findNodesByText(
        node: AccessibilityNodeInfo,
        query: String,
        outList: MutableList<AccessibilityNodeInfo>,
        depth: Int = 0
    ) {
        if (depth > 12) return
        val text = node.text?.toString()?.lowercase() ?: ""
        val desc = node.contentDescription?.toString()?.lowercase() ?: ""
        if (text.contains(query) || desc.contains(query)) {
            outList.add(node)
        }
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { child ->
                findNodesByText(child, query, outList, depth + 1)
            }
        }
    }

    /**
     * Scroll the current active window or scrollable container up or down.
     */
    fun scroll(direction: String): Boolean {
        val root = rootInActiveWindow
        if (root != null) {
            val action = if (direction.equals("up", ignoreCase = true)) {
                AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
            } else {
                AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
            }
            val scrollable = findFirstScrollable(root)
            if (scrollable != null) {
                val scrolled = scrollable.performAction(action)
                if (scrolled) return true
            }
        }

        // Gesture fallback
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val dm = resources.displayMetrics
            val startX = dm.widthPixels / 2f
            val startY = if (direction.equals("up", ignoreCase = true)) dm.heightPixels * 0.3f else dm.heightPixels * 0.7f
            val endY = if (direction.equals("up", ignoreCase = true)) dm.heightPixels * 0.7f else dm.heightPixels * 0.3f

            val path = Path().apply {
                moveTo(startX, startY)
                lineTo(startX, endY)
            }
            val stroke = GestureDescription.StrokeDescription(path, 0, 300)
            val gesture = GestureDescription.Builder().addStroke(stroke).build()
            return dispatchGesture(gesture, null, null)
        }
        return false
    }

    private fun findFirstScrollable(node: AccessibilityNodeInfo, depth: Int = 0): AccessibilityNodeInfo? {
        if (depth > 10) return null
        if (node.isScrollable) return node
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { child ->
                val found = findFirstScrollable(child, depth + 1)
                if (found != null) return found
            }
        }
        return null
    }

    /**
     * Type text into the currently focused editable field.
     */
    fun inputText(text: String): Boolean {
        val root = rootInActiveWindow ?: return false
        val focused = root.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
            ?: findFirstEditable(root)
            ?: return false

        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        return focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun findFirstEditable(node: AccessibilityNodeInfo, depth: Int = 0): AccessibilityNodeInfo? {
        if (depth > 10) return null
        if (node.isEditable) return node
        for (i in 0 until node.childCount) {
            node.getChild(i)?.let { child ->
                val found = findFirstEditable(child, depth + 1)
                if (found != null) return found
            }
        }
        return null
    }

    // ── Global System Navigation Actions ─────────────────────────────────────

    fun pressBack(): Boolean = performGlobalAction(GLOBAL_ACTION_BACK)

    fun pressHome(): Boolean = performGlobalAction(GLOBAL_ACTION_HOME)

    fun openNotifications(): Boolean = performGlobalAction(GLOBAL_ACTION_NOTIFICATIONS)

    fun openQuickSettings(): Boolean = performGlobalAction(GLOBAL_ACTION_QUICK_SETTINGS)

    fun takeScreenshot(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            performGlobalAction(GLOBAL_ACTION_TAKE_SCREENSHOT)
        } else {
            false
        }
    }
}

// ── Data class ────────────────────────────────────────────────────────────────

data class ScreenContext(
    val packageName : String = "",
    val windowTitle : String = "",
    val contentText : String = "",
    val eventType   : String = "",
    val timestamp   : Long   = 0L,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("packageName",  packageName)
        put("windowTitle",  windowTitle)
        put("contentText",  contentText.take(4000))
        put("eventType",    eventType)
        put("timestamp",    timestamp)
    }
}
