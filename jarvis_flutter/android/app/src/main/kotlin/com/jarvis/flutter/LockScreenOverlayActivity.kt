package com.jarvis.flutter

import android.app.Activity
import android.content.Intent
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView

/**
 * LockScreenOverlayActivity — Renders ASTRA's dark-navy bottom sheet over the Android lock screen
 * using setShowWhenLocked(true) + setTurnScreenOn(true), since TYPE_APPLICATION_OVERLAY cannot
 * draw above the Keyguard on Android 10+.
 */
class LockScreenOverlayActivity : Activity() {

    companion object {
        @Volatile
        var currentInstance: LockScreenOverlayActivity? = null
            private set
    }

    private var sectionListening: LinearLayout? = null
    private var sectionAnswer: LinearLayout? = null
    private var imgAstraMark: ImageView? = null
    private var txtStatus: TextView? = null
    private var txtQuery: TextView? = null
    private var txtContent: TextView? = null
    private var layoutWaveform: LinearLayout? = null
    private var waveBars: List<View> = emptyList()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.setBackgroundDrawable(ColorDrawable(Color.parseColor("#73000000")))

        setContentView(R.layout.jarvis_bottom_sheet_overlay)
        window.setLayout(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.WRAP_CONTENT)
        window.setGravity(Gravity.BOTTOM)

        currentInstance = this

        sectionListening = findViewById(R.id.section_listening)
        sectionAnswer = findViewById(R.id.section_answer)
        imgAstraMark = findViewById(R.id.img_astra_mark)
        txtStatus = findViewById(R.id.txt_status)
        txtQuery = findViewById(R.id.txt_query)
        txtContent = findViewById(R.id.txt_content)
        layoutWaveform = findViewById(R.id.layout_waveform)
        waveBars = listOfNotNull(
            findViewById(R.id.wave_1),
            findViewById(R.id.wave_2),
            findViewById(R.id.wave_3),
            findViewById(R.id.wave_4),
            findViewById(R.id.wave_5),
            findViewById(R.id.wave_6),
            findViewById(R.id.wave_7),
        )

        findViewById<View>(R.id.btn_close)?.setOnClickListener { finish() }
        findViewById<View>(R.id.btn_done)?.setOnClickListener { finish() }
        findViewById<View>(R.id.btn_open_app)?.setOnClickListener {
            val launch = packageManager.getLaunchIntentForPackage(packageName)?.apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            }
            if (launch != null) startActivity(launch)
            finish()
        }
        findViewById<View>(R.id.btn_followup_mic)?.setOnClickListener {
            updateState("listening", "Listening...", null, null)
            FreeWakeWordManager.getInstance(this).triggerBackgroundFollowUp()
        }

        val state = intent.getStringExtra("state") ?: "listening"
        val text = intent.getStringExtra("text") ?: "Listening..."
        val query = intent.getStringExtra("query")
        updateState(state, text, null, query)
    }

    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        if (intent != null) {
            val state = intent.getStringExtra("state") ?: "listening"
            val text = intent.getStringExtra("text") ?: "Listening..."
            val query = intent.getStringExtra("query")
            updateState(state, text, null, query)
        }
    }

    fun updateState(state: String?, text: String?, amplitude: Float?, query: String?) {
        runOnUiThread {
            if (state != null) {
                when (state.lowercase()) {
                    "listening" -> {
                        sectionListening?.visibility = View.VISIBLE
                        sectionAnswer?.visibility = View.GONE
                        layoutWaveform?.visibility = View.VISIBLE
                        txtStatus?.text = "Listening (Voice ID)..."
                        txtStatus?.setTextColor(Color.parseColor("#FFC857"))
                    }
                    "processing", "thinking" -> {
                        sectionListening?.visibility = View.VISIBLE
                        sectionAnswer?.visibility = View.GONE
                        layoutWaveform?.visibility = View.INVISIBLE
                        txtStatus?.text = if (!text.isNullOrBlank()) text else "Verifying Voice ID..."
                        txtStatus?.setTextColor(Color.parseColor("#8FA8FF"))
                        imgAstraMark?.animate()?.rotationBy(180f)?.setDuration(550)?.start()
                    }
                    "speaking", "answer", "done" -> {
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
                    bar.scaleY = 0.4f + norm * factors[idx % factors.size] * 1.15f
                }
            }
        }
    }

    override fun onDestroy() {
        if (currentInstance === this) {
            currentInstance = null
        }
        super.onDestroy()
    }
}
