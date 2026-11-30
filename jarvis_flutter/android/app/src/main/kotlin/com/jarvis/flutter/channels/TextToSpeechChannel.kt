package com.jarvis.flutter.channels

import android.content.Context
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.UUID

/**
 * On-device Android TextToSpeech channel for JARVIS.
 * Speaks responses through the Nothing Phone (2)'s stereo speakers.
 *
 * Flutter channel: com.jarvis.flutter/tts
 *
 * Methods:
 *   speak(text: String, ?utteranceId: String) → {success, utteranceId}
 *   stop() → {success}
 *   isSpeaking() → {success, data: {speaking: bool}}
 *   setLanguage(language: String) → {success}
 *   setPitch(pitch: Double) → {success}
 *   setSpeechRate(rate: Double) → {success}
 *   getAvailableLanguages() → {success, data: {languages: List<String>}}
 *   getEngines() → {success, data: {engines: List<String>}}
 */
object TextToSpeechChannel {
    private const val TAG = "JarvisTTS"
    private const val CHANNEL = "com.jarvis.flutter/tts"

    private var tts: TextToSpeech? = null
    private var defaultVoice: android.speech.tts.Voice? = null
    private var isInitialized = false
    private var methodChannel: MethodChannel? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger, context: Context) {
        val channel = MethodChannel(messenger, CHANNEL)
        methodChannel = channel

        // Initialize Android TTS engine
        tts = TextToSpeech(context.applicationContext) { status ->
            isInitialized = status == TextToSpeech.SUCCESS
            if (isInitialized) {
                // Set British English (JARVIS natural persona)
                tts?.language = Locale.UK

                // Route through Assistant audio stream for studio-clarity output
                try {
                    val audioAttributes = android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_ASSISTANT)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                    tts?.setAudioAttributes(audioAttributes)
                } catch (e: Exception) {
                    Log.w(TAG, "Could not set audio attributes: ${e.message}")
                }

                // Query and select the highest quality British male neural voice
                try {
                    val voices = tts?.voices ?: emptySet()
                    Log.i(TAG, "Found ${voices.size} TTS voices")

                    val gbVoices = voices.filter { v ->
                        val loc = v.locale
                        loc.language.equals("en", ignoreCase = true) &&
                        (loc.country.equals("GB", ignoreCase = true) || loc.country.equals("UK", ignoreCase = true))
                    }

                    // Best JARVIS voices in Google Speech Services:
                    // Priority: en-gb-x-rjs (deep British male), en-gb-x-gba, en-gb-x-gbd, male
                    val selectedVoice = gbVoices.firstOrNull { v ->
                        val name = v.name.lowercase()
                        (name.contains("rjs") || name.contains("gba") || name.contains("gbd") || name.contains("male"))
                    } ?: gbVoices.firstOrNull { !it.isNetworkConnectionRequired }
                      ?: gbVoices.firstOrNull()

                    if (selectedVoice != null) {
                        defaultVoice = selectedVoice
                        tts?.voice = selectedVoice
                        Log.i(TAG, "Selected natural JARVIS voice: ${selectedVoice.name}")
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Error selecting custom voice: ${e.message}")
                }

                // Natural human speech pace (1.0f = 100% natural pitch & cadence)
                tts?.setPitch(1.0f)
                tts?.setSpeechRate(1.0f)
                Log.i(TAG, "TTS initialized successfully. Engine: ${tts?.defaultEngine}")
            } else {
                Log.e(TAG, "TTS initialization failed with status: $status")
            }
        }

        // Set up utterance listener to send events back to Flutter
        tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {
                Log.d(TAG, "TTS started: $utteranceId")
                mainHandler.post {
                    channel.invokeMethod("onTtsStart", mapOf("utteranceId" to utteranceId))
                }
            }

            override fun onDone(utteranceId: String?) {
                Log.d(TAG, "TTS done: $utteranceId")
                mainHandler.post {
                    channel.invokeMethod("onTtsDone", mapOf("utteranceId" to utteranceId))
                }
            }

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {
                Log.e(TAG, "TTS error: $utteranceId")
                mainHandler.post {
                    channel.invokeMethod("onTtsError", mapOf(
                        "utteranceId" to utteranceId,
                        "error" to "Unknown TTS error"
                    ))
                }
            }

            override fun onError(utteranceId: String?, errorCode: Int) {
                Log.e(TAG, "TTS error: $utteranceId, code: $errorCode")
                mainHandler.post {
                    channel.invokeMethod("onTtsError", mapOf(
                        "utteranceId" to utteranceId,
                        "error" to "TTS error code: $errorCode"
                    ))
                }
            }
        })

        channel.setMethodCallHandler { call, result ->
            if (!isInitialized && call.method != "isInitialized") {
                result.success(mapOf("success" to false, "error" to "TTS not initialized"))
                return@setMethodCallHandler
            }

            when (call.method) {
                "speak" -> {
                    val text = call.argument<String>("text") ?: ""
                    if (text.isBlank()) {
                        result.success(mapOf("success" to false, "error" to "Empty text"))
                        return@setMethodCallHandler
                    }
                    val utteranceId = call.argument<String>("utteranceId")
                        ?: "jarvis_${UUID.randomUUID()}"
                    val params = Bundle().apply {
                        putString(TextToSpeech.Engine.KEY_PARAM_UTTERANCE_ID, utteranceId)
                    }

                    // Dynamically switch to Tamil voice if text contains Tamil characters
                    val hasTamil = text.any { it.code in 0x0B80..0x0BFF }
                    if (hasTamil) {
                        try {
                            tts?.language = Locale("ta", "IN")
                        } catch (e: Exception) {
                            Log.w(TAG, "Could not set Tamil locale: ${e.message}")
                        }
                    } else {
                        try {
                            tts?.language = Locale.UK
                            if (defaultVoice != null) {
                                tts?.voice = defaultVoice
                            }
                        } catch (e: Exception) {
                            Log.w(TAG, "Could not set English locale: ${e.message}")
                        }
                    }

                    tts?.speak(text, TextToSpeech.QUEUE_FLUSH, params, utteranceId)
                    result.success(mapOf("success" to true, "utteranceId" to utteranceId))
                }

                "stop" -> {
                    tts?.stop()
                    result.success(mapOf("success" to true))
                }

                "isSpeaking" -> {
                    val speaking = tts?.isSpeaking ?: false
                    result.success(mapOf(
                        "success" to true,
                        "data" to mapOf("speaking" to speaking)
                    ))
                }

                "isInitialized" -> {
                    result.success(mapOf(
                        "success" to true,
                        "data" to mapOf("initialized" to isInitialized)
                    ))
                }

                "setLanguage" -> {
                    val lang = call.argument<String>("language") ?: "en-US"
                    val parts = lang.split("-", "_")
                    val locale = if (parts.size >= 2)
                        Locale(parts[0], parts[1])
                    else
                        Locale(parts[0])
                    val r = tts?.setLanguage(locale)
                    val ok = r != TextToSpeech.LANG_MISSING_DATA && r != TextToSpeech.LANG_NOT_SUPPORTED
                    result.success(mapOf("success" to ok))
                }

                "setPitch" -> {
                    val pitch = (call.argument<Double>("pitch") ?: 1.0).toFloat()
                    tts?.setPitch(pitch.coerceIn(0.1f, 2.0f))
                    result.success(mapOf("success" to true))
                }

                "setSpeechRate" -> {
                    val rate = (call.argument<Double>("rate") ?: 1.0).toFloat()
                    tts?.setSpeechRate(rate.coerceIn(0.1f, 3.0f))
                    result.success(mapOf("success" to true))
                }

                "getAvailableLanguages" -> {
                    val languages = tts?.availableLanguages?.map { it.toLanguageTag() } ?: emptyList()
                    result.success(mapOf(
                        "success" to true,
                        "data" to mapOf("languages" to languages)
                    ))
                }

                "getEngines" -> {
                    val engines = tts?.engines?.map { it.name } ?: emptyList()
                    result.success(mapOf(
                        "success" to true,
                        "data" to mapOf("engines" to engines)
                    ))
                }

                "shutdown" -> {
                    tts?.stop()
                    tts?.shutdown()
                    isInitialized = false
                    result.success(mapOf("success" to true))
                }

                else -> result.notImplemented()
            }
        }
    }

    fun shutdown() {
        tts?.stop()
        tts?.shutdown()
        tts = null
        isInitialized = false
    }
}
