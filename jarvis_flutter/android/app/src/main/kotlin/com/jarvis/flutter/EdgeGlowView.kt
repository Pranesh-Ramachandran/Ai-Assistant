package com.jarvis.flutter

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.view.View

/**
 * Lightweight glowing border shown along screen edges ONLY while ASTRA is listening.
 * Zero background battery cost: animation stops and view is detached when idle.
 */
class EdgeGlowView(context: Context) : View(context) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var glowAlpha = 0.65f
    private var animator: ValueAnimator? = null
    private var glowPx = 36f * resources.displayMetrics.density

    private var leftGrad: LinearGradient? = null
    private var rightGrad: LinearGradient? = null
    private var bottomGrad: LinearGradient? = null

    private val cStrong = Color.argb(190, 0, 212, 255)   // cyan
    private val cSoft = Color.argb(120, 99, 102, 241)    // indigo
    private val cClear = Color.argb(0, 0, 212, 255)

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w <= 0 || h <= 0) return
        leftGrad = LinearGradient(0f, 0f, glowPx, 0f, intArrayOf(cStrong, cSoft, cClear), floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP)
        rightGrad = LinearGradient(w.toFloat(), 0f, w - glowPx, 0f, intArrayOf(cStrong, cSoft, cClear), floatArrayOf(0f, 0.45f, 1f), Shader.TileMode.CLAMP)
        bottomGrad = LinearGradient(0f, h.toFloat(), 0f, h - glowPx * 1.4f, intArrayOf(cStrong, cSoft, cClear), floatArrayOf(0f, 0.4f, 1f), Shader.TileMode.CLAMP)
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0 || h <= 0) return

        paint.alpha = (glowAlpha * 255).toInt().coerceIn(0, 255)

        leftGrad?.let {
            paint.shader = it
            canvas.drawRect(0f, 0f, glowPx, h, paint)
        }
        rightGrad?.let {
            paint.shader = it
            canvas.drawRect(w - glowPx, 0f, w, h, paint)
        }
        bottomGrad?.let {
            paint.shader = it
            canvas.drawRect(0f, h - glowPx * 1.4f, w, h, paint)
        }
    }

    fun startPulse() {
        if (animator?.isRunning == true) return
        animator = ValueAnimator.ofFloat(0.35f, 0.90f).apply {
            duration = 1100L
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            addUpdateListener {
                glowAlpha = it.animatedValue as Float
                invalidate()
            }
            start()
        }
    }

    fun stopPulse() {
        animator?.cancel()
        animator = null
    }

    override fun onDetachedFromWindow() {
        stopPulse()
        super.onDetachedFromWindow()
    }
}
