package com.jarvis.flutter

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/**
 * OverlayManager — Compact dark-navy bottom-sheet overlay drawn over other apps
 * when ASTRA wakes in the background.
 */
class OverlayManager private constructor(private val context: Context) {

    companion object {
        @Volatile
        private var instance: OverlayManager? = null

        fun getInstance(context: Context): OverlayManager {
            return instance ?: synchronized(this) {
                instance ?: OverlayManager(context.applicationContext).also { instance = it }
            }
        }
    }

    private val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val mainHandler = Handler(Looper.getMainLooper())

    private var overlayView: View? = null
    private var edgeGlowView: EdgeGlowView? = null
    private var isShowing = false
    private var hideRunnable: Runnable? = null
    private var userInteracted = false

    // UI elements
    private var overlayCard: View? = null
    private var sectionListening: LinearLayout? = null
    private var sectionAnswer: LinearLayout? = null
    private var imgAstraMark: ImageView? = null
    private var txtStatus: TextView? = null
    private var txtQuery: TextView? = null
    private var txtContent: TextView? = null
    private var layoutWaveform: LinearLayout? = null
    private var waveBars: List<View> = emptyList()
    private var btnClose: ImageView? = null
    private var btnOpenApp: View? = null
    private var btnFollowUpMic: ImageView? = null
    private var btnDone: View? = null

    var onOpenAppRequested: (() -> Unit)? = null
    var onFollowUpMicRequested: (() -> Unit)? = null
    var onDismissed: (() -> Unit)? = null

    fun hasPermission(): Boolean = Settings.canDrawOverlays(context)

    fun requestPermission() {
        if (!hasPermission()) {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                Uri.parse("package:${context.packageName}")
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
        }
    }

    fun isDeviceLocked(): Boolean {
        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        return km?.isKeyguardLocked == true
    }

    fun showOverlay(state: String = "listening", initialText: String = "Listening...") {
        if (state.equals("listening", ignoreCase = true)) {
            mainHandler.post { showEdgeGlow() }
        }
        if (isDeviceLocked()) {
            mainHandler.post {
                hideRunnable?.let { mainHandler.removeCallbacks(it) }
                hideRunnable = null
                userInteracted = false
                try {
                    val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
                    @Suppress("DEPRECATION")
                    val wl = pm?.newWakeLock(
                        PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
                        "astra:lockscreen_wake"
                    )
                    wl?.acquire(8000L)
                } catch (_: Exception) {}

                val lockIntent = Intent(context, LockScreenOverlayActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    putExtra("state", state)
                    putExtra("text", initialText)
                }
                context.startActivity(lockIntent)
            }
            return
        }

        if (!hasPermission()) return
        if (MainActivity.isAppInForeground) return

        mainHandler.post {
            if (MainActivity.isAppInForeground) return@post
            hideRunnable?.let { mainHandler.removeCallbacks(it) }
            hideRunnable = null
            userInteracted = false

            if (isShowing && overlayView != null) {
                overlayCard?.animate()?.setListener(null)?.cancel()
                overlayCard?.translationY = 0f
                overlayCard?.alpha = 1f
                updateOverlay(state, initialText)
                return@post
            }

            try {
                val inflater = LayoutInflater.from(context)
                val view = inflater.inflate(R.layout.jarvis_bottom_sheet_overlay, null)
                overlayView = view

                overlayCard = view.findViewById(R.id.overlay_card)
                sectionListening = view.findViewById(R.id.section_listening)
                sectionAnswer = view.findViewById(R.id.section_answer)
                imgAstraMark = view.findViewById(R.id.img_astra_mark)
                txtStatus = view.findViewById(R.id.txt_status)
                txtQuery = view.findViewById(R.id.txt_query)
                txtContent = view.findViewById(R.id.txt_content)
                layoutWaveform = view.findViewById(R.id.layout_waveform)
                waveBars = listOfNotNull(
                    view.findViewById(R.id.wave_1),
                    view.findViewById(R.id.wave_2),
                    view.findViewById(R.id.wave_3),
                    view.findViewById(R.id.wave_4),
                    view.findViewById(R.id.wave_5),
                    view.findViewById(R.id.wave_6),
                    view.findViewById(R.id.wave_7),
                )
                btnClose = view.findViewById(R.id.btn_close)
                btnOpenApp = view.findViewById(R.id.btn_open_app)
                btnFollowUpMic = view.findViewById(R.id.btn_followup_mic)
                btnDone = view.findViewById(R.id.btn_done)

                val dismissAction = {
                    hideOverlay()
                    onDismissed?.invoke()
                }

                btnClose?.setOnClickListener { dismissAction() }
                btnDone?.setOnClickListener { dismissAction() }

                btnOpenApp?.setOnClickListener {
                    hideOverlay()
                    onOpenAppRequested?.invoke()
                    val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                    }
                    if (launchIntent != null) {
                        context.startActivity(launchIntent)
                    }
                }

                btnFollowUpMic?.setOnClickListener {
                    cancelAutoHide()
                    updateOverlay("listening", "Listening...")
                    if (onFollowUpMicRequested != null) {
                        onFollowUpMicRequested?.invoke()
                    } else {
                        FreeWakeWordManager.getInstance(context).triggerBackgroundFollowUp()
                    }
                }

                // Swipe-down to dismiss + touch cancels auto-dismiss
                var downY = 0f
                overlayCard?.setOnTouchListener { _, event ->
                    when (event.action) {
                        MotionEvent.ACTION_DOWN -> {
                            downY = event.rawY
                            cancelAutoHide()
                            false
                        }
                        MotionEvent.ACTION_MOVE -> {
                            val dy = (event.rawY - downY).coerceAtLeast(0f)
                            overlayCard?.translationY = dy
                            dy > 12f
                        }
                        MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                            val dy = event.rawY - downY
                            if (dy > 110f) {
                                dismissAction()
                            } else {
                                overlayCard?.animate()?.translationY(0f)?.setDuration(150)?.start()
                            }
                            false
                        }
                        else -> false
                    }
                }

                // Dismiss on outside touch
                view.setOnTouchListener { _, event ->
                    if (event.action == MotionEvent.ACTION_OUTSIDE) {
                        dismissAction()
                        true
                    } else {
                        false
                    }
                }

                updateOverlay(state, initialText)

                val layoutType = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                } else {
                    @Suppress("DEPRECATION")
                    WindowManager.LayoutParams.TYPE_PHONE
                }

                val params = WindowManager.LayoutParams(
                    WindowManager.LayoutParams.MATCH_PARENT,
                    WindowManager.LayoutParams.WRAP_CONTENT,
                    layoutType,
                    WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                            WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                            WindowManager.LayoutParams.FLAG_DIM_BEHIND or
                            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT
                ).apply {
                    gravity = Gravity.BOTTOM
                    y = 0
                    dimAmount = 0.45f
                }

                windowManager.addView(view, params)
                isShowing = true

                // Slide up enter animation
                overlayCard?.translationY = 450f
                overlayCard?.alpha = 0f
                overlayCard?.animate()
                    ?.translationY(0f)
                    ?.alpha(1f)
                    ?.setDuration(260)
                    ?.setInterpolator(DecelerateInterpolator())
                    ?.start()
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
    }

    private fun cancelAutoHide() {
        userInteracted = true
        hideRunnable?.let { mainHandler.removeCallbacks(it) }
        hideRunnable = null
    }

    fun updateOverlay(
        state: String? = null,
        text: String? = null,
        amplitude: Float? = null,
        query: String? = null,
    ) {
        val lockActivity = LockScreenOverlayActivity.currentInstance
        if (lockActivity != null) {
            lockActivity.updateState(state, text, amplitude, query)
            return
        }
        if (!isShowing || overlayView == null) return

        mainHandler.post {
            if (state != null) {
                when (state.lowercase()) {
                    "listening" -> {
                        cancelAutoHide()
                        userInteracted = false
                        showEdgeGlow()
                        sectionListening?.visibility = View.VISIBLE
                        sectionAnswer?.visibility = View.GONE
                        layoutWaveform?.visibility = View.VISIBLE
                        txtStatus?.text = "Listening..."
                        txtStatus?.setTextColor(Color.parseColor("#FFC857"))
                    }
                    "processing", "thinking" -> {
                        hideEdgeGlow()
                        sectionListening?.visibility = View.VISIBLE
                        sectionAnswer?.visibility = View.GONE
                        layoutWaveform?.visibility = View.INVISIBLE
                        txtStatus?.text = if (!text.isNullOrBlank()) text else "Thinking..."
                        txtStatus?.setTextColor(Color.parseColor("#8FA8FF"))
                        imgAstraMark?.animate()?.rotationBy(180f)?.setDuration(550)?.start()
                    }
                    "speaking", "answer", "done" -> {
                        hideEdgeGlow()
                        sectionListening?.visibility = View.GONE
                        sectionAnswer?.visibility = View.VISIBLE
                        if (!query.isNullOrBlank()) {
                            txtQuery?.text = query
                            txtQuery?.visibility = View.VISIBLE
                        } else {
                            txtQuery?.visibility = View.GONE
                        }
                        if (!text.isNullOrBlank()) {
                            txtContent?.text = text
                        }
                    }
                }
            } else if (!text.isNullOrBlank() && sectionAnswer?.visibility == View.VISIBLE) {
                txtContent?.text = text
            }

            if (amplitude != null && sectionListening?.visibility == View.VISIBLE) {
                val norm = amplitude.coerceIn(0.05f, 1.0f)
                val factors = floatArrayOf(0.45f, 0.75f, 1.0f, 0.65f, 1.0f, 0.75f, 0.45f)
                waveBars.forEachIndexed { idx, bar ->
                    val targetScale = 0.4f + norm * factors[idx % factors.size] * 1.15f
                    bar.scaleY = targetScale
                }
            }
        }
    }

    fun hideOverlay(delayMs: Long = 0) {
        if (delayMs == 0L) {
            // Instant dismiss (swipe-down / Done / abort) also cancels pending HandsFree actions
            HandsFree.cancelPending(context)
        }
        if (delayMs > 0 && userInteracted) return
        hideRunnable?.let { mainHandler.removeCallbacks(it) }

        hideRunnable = Runnable {
            if (delayMs > 0 && userInteracted) return@Runnable
            hideEdgeGlow()
            LockScreenOverlayActivity.currentInstance?.let { lockAct ->
                lockAct.finish()
            }
            val view = overlayView ?: return@Runnable
            if (!isShowing) {
                cleanupView(view)
                return@Runnable
            }
            isShowing = false
            val card = overlayCard

            if (card != null) {
                card.animate()?.setListener(null)?.cancel()
                card.animate()
                    ?.translationY(450f)
                    ?.alpha(0f)
                    ?.setDuration(220)
                    ?.setInterpolator(AccelerateInterpolator())
                    ?.setListener(object : AnimatorListenerAdapter() {
                        override fun onAnimationEnd(animation: Animator) {
                            cleanupView(view)
                        }
                    })
                    ?.start()
            } else {
                cleanupView(view)
            }
        }

        if (delayMs > 0) {
            mainHandler.postDelayed(hideRunnable!!, delayMs)
        } else {
            mainHandler.post(hideRunnable!!)
        }
    }

    private fun showEdgeGlow() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && !Settings.canDrawOverlays(context)) return
            if (edgeGlowView != null) {
                edgeGlowView?.startPulse()
                return
            }
            val glow = EdgeGlowView(context)
            val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            }
            val params = WindowManager.LayoutParams(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT,
                type,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT
            )
            windowManager?.addView(glow, params)
            glow.startPulse()
            edgeGlowView = glow
        } catch (_: Exception) {}
    }

    private fun hideEdgeGlow() {
        val glow = edgeGlowView ?: return
        edgeGlowView = null
        try {
            glow.stopPulse()
            windowManager?.removeView(glow)
        } catch (_: Exception) {}
    }

    private fun cleanupView(view: View) {
        hideEdgeGlow()
        try {
            windowManager.removeView(view)
        } catch (_: Exception) {}
        if (overlayView === view) {
            overlayView = null
            overlayCard = null
            sectionListening = null
            sectionAnswer = null
            isShowing = false
        }
    }

    fun isShowing(): Boolean = isShowing || LockScreenOverlayActivity.currentInstance != null
}
