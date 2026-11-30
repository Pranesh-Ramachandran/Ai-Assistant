package com.jarvis.flutter.channels

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import android.os.Handler
import android.os.Looper

/**
 * On-device Android SpeechRecognizer channel for JARVIS.
 * Captures and transcribes speech using the phone's microphone.
 *
 * Flutter channel: com.jarvis.flutter/stt
 *
 * Methods:
 *   startListening(?language: String, ?partialResults: bool) → {success}
 *   stopListening() → {success}
 *   cancelListening() → {success}
 *   isAvailable() → {success, data: {available: bool}}
 *
 * Events (Kotlin → Flutter):
 *   onSttPartialResult({text: String})
 *   onSttResult({text: String, confidence: double})
 *   onSttError({error: String, code: int})
 *   onSttStateChanged({state: String})
 */
object SpeechRecognizerChannel {
    private const val TAG = "JarvisSTT"
    private const val CHANNEL = "com.jarvis.flutter/stt"

    private var speechRecognizer: SpeechRecognizer? = null
    private var methodChannel: MethodChannel? = null
    private var isListening = false
    private var recognizerDirty = false
    private var retryUsed = false
    private var lastContext: Context? = null
    private var lastLanguage: String = "en-US"
    private var lastPartial: Boolean = true
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger, context: Context) {
        val channel = MethodChannel(messenger, CHANNEL)
        methodChannel = channel

        // Pre-warm SpeechRecognizer so foreground wake -> listen has minimal latency
        mainHandler.post {
            ensureRecognizer(context.applicationContext)
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startListening" -> {
                    val language = call.argument<String>("language") ?: "en-US"
                    val partial = call.argument<Boolean>("partialResults") ?: true
                    mainHandler.post {
                        startListening(context, language, partial)
                    }
                    result.success(mapOf("success" to true))
                }

                "stopListening" -> {
                    mainHandler.post {
                        speechRecognizer?.stopListening()
                    }
                    result.success(mapOf("success" to true))
                }

                "cancelListening" -> {
                    mainHandler.post {
                        speechRecognizer?.cancel()
                        isListening = false
                    }
                    result.success(mapOf("success" to true))
                }

                "isAvailable" -> {
                    val available = SpeechRecognizer.isRecognitionAvailable(context)
                    result.success(mapOf(
                        "success" to true,
                        "data" to mapOf("available" to available)
                    ))
                }

                "isListening" -> {
                    result.success(mapOf(
                        "success" to true,
                        "data" to mapOf("listening" to isListening)
                    ))
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun startListening(context: Context, language: String, partialResults: Boolean) {
        // Ensure background wake-word detector yields microphone to user speech input
        var stoppedWake = false
        try {
            val wakeMgr = com.jarvis.flutter.FreeWakeWordManager.getInstance(context)
            if (wakeMgr.isListening()) {
                wakeMgr.stop()
                stoppedWake = true
            }
        } catch (_: Exception) {}

        val delayMs = if (stoppedWake) 150L else 0L
        retryUsed = false
        mainHandler.postDelayed({
            startListeningInternal(context, language, partialResults)
        }, delayMs)
    }

    private fun startListeningInternal(context: Context, language: String, partialResults: Boolean) {
        lastContext = context.applicationContext
        lastLanguage = language
        lastPartial = partialResults

        if (recognizerDirty) {
            try {
                speechRecognizer?.destroy()
            } catch (_: Exception) {}
            speechRecognizer = null
            recognizerDirty = false
        }

        val recognizer = ensureRecognizer(context.applicationContext)
        if (recognizer == null) {
            Log.e(TAG, "SpeechRecognizer unavailable")
            return
        }

        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, partialResults)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 3)
            // Multilingual: allow recognition of Tamil and English
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, language)
            putExtra("android.speech.extra.EXTRA_ADDITIONAL_LANGUAGES", arrayOf("ta-IN", "en-IN", "en-US"))
            // Silence detection timing
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 2000L)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_MINIMUM_LENGTH_MILLIS, 1200L)
        }

        recognizerDirty = true
        Log.i(TAG, "Starting on-device speech recognition (language: $language)")
        recognizer.startListening(intent)
    }

    private fun ensureRecognizer(appContext: Context): SpeechRecognizer? {
        if (speechRecognizer != null) return speechRecognizer
        if (!SpeechRecognizer.isRecognitionAvailable(appContext)) return null
        speechRecognizer = SpeechRecognizer.createSpeechRecognizer(appContext).apply {
            setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    isListening = true
                    Log.d(TAG, "Ready for speech")
                    try {
                        val tg = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 40)
                        tg.startTone(ToneGenerator.TONE_PROP_BEEP, 85)
                        mainHandler.postDelayed({ tg.release() }, 150L)
                    } catch (_: Exception) {}
                    mainHandler.post {
                        methodChannel?.invokeMethod("onSttStateChanged", mapOf("state" to "ready"))
                    }
                }

                override fun onBeginningOfSpeech() {
                    Log.d(TAG, "Speech started")
                    mainHandler.post {
                        methodChannel?.invokeMethod("onSttStateChanged", mapOf("state" to "speech_started"))
                    }
                }

                override fun onRmsChanged(rmsdB: Float) {
                    // Send amplitude for Orb visualization (normalize 0-12 dB range → 0.0-1.0)
                    val normalized = ((rmsdB + 2f).coerceIn(0f, 12f)) / 12f
                    mainHandler.post {
                        methodChannel?.invokeMethod("onSttRmsChanged", mapOf("rms" to normalized.toDouble()))
                    }
                }

                override fun onBufferReceived(buffer: ByteArray?) {}

                override fun onEndOfSpeech() {
                    isListening = false
                    Log.d(TAG, "Speech ended")
                    mainHandler.post {
                        methodChannel?.invokeMethod("onSttStateChanged", mapOf("state" to "speech_ended"))
                    }
                }

                override fun onError(error: Int) {
                    isListening = false
                    if ((error == SpeechRecognizer.ERROR_RECOGNIZER_BUSY || error == SpeechRecognizer.ERROR_CLIENT) && !retryUsed) {
                        retryUsed = true
                        Log.w(TAG, "Recognizer busy/client error ($error) — recreating and retrying in 180ms")
                        try {
                            speechRecognizer?.destroy()
                        } catch (_: Exception) {}
                        speechRecognizer = null
                        recognizerDirty = false
                        val ctx = lastContext
                        if (ctx != null) {
                            mainHandler.postDelayed({
                                startListeningInternal(ctx, lastLanguage, lastPartial)
                            }, 180L)
                            return
                        }
                    }
                    val errorMsg = when (error) {
                        SpeechRecognizer.ERROR_AUDIO -> "Audio recording error"
                        SpeechRecognizer.ERROR_CLIENT -> "Client side error"
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "Insufficient permissions"
                        SpeechRecognizer.ERROR_NETWORK -> "Network error"
                        SpeechRecognizer.ERROR_NETWORK_TIMEOUT -> "Network timeout"
                        SpeechRecognizer.ERROR_NO_MATCH -> "No speech recognized"
                        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "Recognizer busy"
                        SpeechRecognizer.ERROR_SERVER -> "Server error"
                        SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "No speech input"
                        else -> "Unknown error ($error)"
                    }
                    Log.e(TAG, "STT error: $errorMsg")
                    mainHandler.post {
                        methodChannel?.invokeMethod("onSttError", mapOf(
                            "error" to errorMsg,
                            "code" to error
                        ))
                    }
                }

                override fun onResults(results: Bundle?) {
                    isListening = false
                    val matches = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val confidences = results?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)
                    val text = matches?.firstOrNull() ?: ""
                    val confidence = confidences?.firstOrNull()?.toDouble() ?: 0.0
                    Log.i(TAG, "STT result: \"$text\" (confidence: $confidence)")
                    mainHandler.post {
                        methodChannel?.invokeMethod("onSttResult", mapOf(
                            "text" to text,
                            "confidence" to confidence
                        ))
                    }
                }

                override fun onPartialResults(partialResults: Bundle?) {
                    val matches = partialResults?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)
                    val text = matches?.firstOrNull() ?: ""
                    if (text.isNotEmpty()) {
                        mainHandler.post {
                            methodChannel?.invokeMethod("onSttPartialResult", mapOf("text" to text))
                        }
                    }
                }

                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
        }
        return speechRecognizer
    }

    fun destroy() {
        mainHandler.post {
            speechRecognizer?.destroy()
            speechRecognizer = null
            isListening = false
        }
    }
}
