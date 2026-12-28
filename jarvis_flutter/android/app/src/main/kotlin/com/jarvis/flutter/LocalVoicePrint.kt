package com.jarvis.flutter

import android.content.Context
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.PI
import kotlin.math.sqrt

/**
 * Lightweight on-device speaker fingerprint (pure Kotlin, zero native models).
 * Uses 16 Goertzel spectral bands (100Hz–3600Hz) + zero-crossing rate to build
 * a unit-normalized acoustic profile stored locally in SharedPreferences.
 *
 * When enrolled, wake-word detection during media playback checks cosine
 * similarity against the owner's voice so TV/Reels/other voices are rejected
 * even when the laptop server is offline.
 */
object LocalVoicePrint {
    private const val PREFS = "astra_prefs"
    private const val KEY = "astra_voice_print_v1"
    private const val SAMPLE_RATE = 16000
    private val FREQS = doubleArrayOf(
        110.0, 150.0, 200.0, 260.0, 340.0, 440.0, 560.0, 700.0,
        880.0, 1100.0, 1380.0, 1720.0, 2120.0, 2580.0, 3100.0, 3600.0
    )

    fun isEnrolled(context: Context): Boolean = load(context) != null

    fun clear(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(KEY).apply()
    }

    /** Extract a 17-dim L2-normalized spectral + ZCR voice vector from 16kHz PCM. */
    fun extract(samples: ShortArray): FloatArray? {
        if (samples.size < SAMPLE_RATE / 4) return null
        val frameSize = 512
        val hop = 256
        val accum = DoubleArray(FREQS.size + 1)
        var voicedFrames = 0

        var start = 0
        while (start + frameSize <= samples.size) {
            var sumSq = 0.0
            var zc = 0
            for (i in 0 until frameSize) {
                val s = samples[start + i].toDouble() / 32768.0
                sumSq += s * s
                if (i > 0) {
                    val prev = samples[start + i - 1]
                    val curr = samples[start + i]
                    if ((prev >= 0 && curr < 0) || (prev < 0 && curr >= 0)) zc++
                }
            }
            val rms = sqrt(sumSq / frameSize)
            if (rms > 0.008) {
                voicedFrames++
                for (b in FREQS.indices) {
                    val omega = 2.0 * PI * FREQS[b] / SAMPLE_RATE
                    val coeff = 2.0 * cos(omega)
                    var q1 = 0.0
                    var q2 = 0.0
                    for (i in 0 until frameSize) {
                        val s = samples[start + i].toDouble() / 32768.0
                        val q0 = coeff * q1 - q2 + s
                        q2 = q1
                        q1 = q0
                    }
                    val power = max(1e-9, q1 * q1 + q2 * q2 - q1 * q2 * coeff)
                    accum[b] += ln(power)
                }
                accum[FREQS.size] += zc.toDouble() / frameSize
            }
            start += hop
        }

        if (voicedFrames < 3) return null
        val vec = FloatArray(accum.size)
        var normSq = 0.0
        for (i in accum.indices) {
            val v = accum[i] / voicedFrames
            vec[i] = v.toFloat()
            normSq += v * v
        }
        val norm = sqrt(normSq)
        if (norm < 1e-6) return null
        for (i in vec.indices) vec[i] = (vec[i] / norm).toFloat()
        return vec
    }

    /** Enroll or blend a new voice sample into the stored owner profile. */
    fun enroll(context: Context, samples: ShortArray): Boolean {
        val vec = extract(samples) ?: return false
        val existing = load(context)
        val merged = if (existing != null && existing.size == vec.size) {
            val out = FloatArray(vec.size)
            var normSq = 0.0
            for (i in vec.indices) {
                val m = existing[i] * 0.6f + vec[i] * 0.4f
                out[i] = m
                normSq += (m * m).toDouble()
            }
            val n = sqrt(normSq).toFloat().coerceAtLeast(1e-6f)
            for (i in out.indices) out[i] /= n
            out
        } else {
            vec
        }
        val encoded = merged.joinToString(",") { "%.5f".format(it) }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY, encoded).apply()
        return true
    }

    /** Cosine similarity in [0, 1] against the stored owner voice vector (returns 1.0 if not enrolled). */
    fun similarity(context: Context, samples: ShortArray): Float {
        val enrolled = load(context) ?: return 1.0f
        val candidate = extract(samples) ?: return 0.0f
        if (enrolled.size != candidate.size) return 0.0f
        var dot = 0.0
        for (i in enrolled.indices) dot += enrolled[i] * candidate[i]
        return dot.toFloat().coerceIn(0f, 1f)
    }

    private fun load(context: Context): FloatArray? {
        val raw = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null) ?: return null
        val parts = raw.split(",")
        if (parts.size != FREQS.size + 1) return null
        return try {
            FloatArray(parts.size) { parts[it].toFloat() }
        } catch (_: Exception) {
            null
        }
    }
}
