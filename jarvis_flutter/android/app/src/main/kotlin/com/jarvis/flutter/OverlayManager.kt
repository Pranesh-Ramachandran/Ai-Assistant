package com.jarvis.flutter

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.LayoutInflater
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.view.animation.AccelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.widget.ImageView
import android.widget.TextView

/**
 * OverlayManager — Manages the Siri / Gemini style floating bottom-sheet window
 * drawn directly over any active app using WindowManager.TYPE_APPLICATION_OVERLAY.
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
    private var isShowing = false
    private var hideRunnable: Runnable? = null

    // UI elements
    private var txtTitle: TextView? = null
    private var txtStatus: TextView? = null
    private var txtContent: TextView? = null
    private var imgOrb: View? = null
    private var btnClose: ImageView? = null
    private var btnOpenApp: ImageView? = null
    private var overlayCard: View? = null

    var onOpenAppRequested: (() -> Unit)? = null
    var onDismissed: (() -> Unit)? = null

    fun hasPermission(): Boolean {
        return Settings.canDrawOverlays(context)
    }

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

    /**
     * Show the floating bottom-sheet overlay with slide-up animation.
     */
    fun showOverlay(state: String = "listening", initialText: String = "Listening to your voice...") {
        if (!hasPermission()) return
        // Do not display system overlay when app is already open and in the foreground!
        if (MainActivity.isAppInForeground) return

        mainHandler.post {
            if (MainActivity.isAppInForeground) return@post
            hideRunnable?.let { mainHandler.removeCallbacks(it) }
            hideRunnable = null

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
                txtTitle = view.findViewById(R.id.txt_title)
                txtStatus = view.findViewById(R.id.txt_status)
                txtContent = view.findViewById(R.id.txt_content)
                imgOrb = view.findViewById(R.id.img_orb)
                btnClose = view.findViewById(R.id.btn_close)
                btnOpenApp = view.findViewById(R.id.btn_open_app)

                btnClose?.setOnClickListener {
                    hideOverlay()
                    onDismissed?.invoke()
                }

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

                // Dismiss on outside touch
                view.setOnTouchListener { _, event ->
                    if (event.action == MotionEvent.ACTION_OUTSIDE) {
                        hideOverlay()
                        onDismissed?.invoke()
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
                            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT
                ).apply {
                    gravity = Gravity.BOTTOM
                    y = 0
                }

                windowManager.addView(view, params)
                isShowing = true

                // Slide up enter animation
                overlayCard?.translationY = 500f
                overlayCard?.alpha = 0f
                overlayCard?.animate()
                    ?.translationY(0f)
                    ?.alpha(1f)
                    ?.setDuration(280)
                    ?.setInterpolator(DecelerateInterpolator())
                    ?.start()

            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
    }

    /**
     * Update the overlay text and state colors in real time.
     */
    fun updateOverlay(state: String? = null, text: String? = null, amplitude: Float? = null) {
        if (!isShowing || overlayView == null) return

        mainHandler.post {
            hideRunnable?.let { mainHandler.removeCallbacks(it) }

            if (text != null && text.isNotEmpty()) {
                txtContent?.text = text
            }

            if (state != null) {
                when (state.lowercase()) {
                    "listening" -> {
                        txtStatus?.text = "LISTENING..."
                        txtStatus?.setTextColor(Color.parseColor("#00E5FF"))
                        imgOrb?.animate()?.scaleX(1.1f)?.scaleY(1.1f)?.setDuration(200)?.start()
                    }
                    "processing", "thinking" -> {
                        txtStatus?.text = "THINKING..."
                        txtStatus?.setTextColor(Color.parseColor("#B388FF"))
                        imgOrb?.animate()?.scaleX(0.95f)?.scaleY(0.95f)?.setDuration(200)?.start()
                    }
                    "speaking" -> {
                        txtStatus?.text = "ASTRA SPEAKING"
                        txtStatus?.setTextColor(Color.parseColor("#00E676"))
                    }
                    "idle", "done" -> {
                        txtStatus?.text = "STANDBY"
                        txtStatus?.setTextColor(Color.parseColor("#90A4AE"))
                    }
                }
            }

            if (amplitude != null && amplitude > 0.05f) {
                val scale = 1.0f + (amplitude.coerceIn(0f, 1f) * 0.35f)
                imgOrb?.scaleX = scale
                imgOrb?.scaleY = scale
            }
        }
    }

    /**
     * Hide the overlay with a smooth slide-down animation.
     */
    fun hideOverlay(delayMs: Long = 0) {
        hideRunnable?.let { mainHandler.removeCallbacks(it) }

        hideRunnable = Runnable {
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
                    ?.translationY(500f)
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

    private fun cleanupView(view: View) {
        try {
            windowManager.removeView(view)
        } catch (_: Exception) {}
        if (overlayView === view) {
            overlayView = null
            overlayCard = null
            isShowing = false
        }
    }

    fun isShowing(): Boolean = isShowing
}
