package com.jarvis.flutter

import android.content.Context
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import org.json.JSONObject
import org.vosk.Model
import org.vosk.Recognizer
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * FreeWakeWordManager — 100% Silent, Zero-Beep, Zero-Key Wake-Word Detection
 *
 * Architecture:
 * 1. AudioRecord runs on a low-priority background thread with 16kHz 16-bit PCM.
 *    Completely silent — ZERO system dings, beeps, or chimes.
 * 2. Maintains an 80KB (2.0s) circular pre-roll buffer in memory.
 * 3. Human voice energy (VAD) triggers a fast 1.6-second snapshot verification
 *    against the local neural server (/api/wake/verify) or acoustic pattern.
 * 4. On detection: immediately fires onWakeWordDetected, haptics, and hands mic to Flutter STT.
 */
class FreeWakeWordManager private constructor(private val context: Context) {

    companion object {
        private const val TAG = "FreeWakeWord"
        private const val SAMPLE_RATE = 16000
        @Volatile
        var lastCommandSamples: ShortArray? = null
        private const val CHANNEL_CONFIG = AudioFormat.CHANNEL_IN_MONO
        private const val AUDIO_FORMAT = AudioFormat.ENCODING_PCM_16BIT
        private const val BUFFER_SECONDS = 2.0
        private const val CHUNK_SIZE = 1024 // 64ms

        @Volatile
        private var instance: FreeWakeWordManager? = null

        fun getInstance(context: Context): FreeWakeWordManager {
            return instance ?: synchronized(this) {
                instance ?: FreeWakeWordManager(context.applicationContext).also { instance = it }
            }
        }
    }

    private val isRunning = AtomicBoolean(false)
    private val isVerifying = AtomicBoolean(false)
    private val isAwaitingCommandCapture = AtomicBoolean(false)
    private val isCapturingCommand = AtomicBoolean(false)
    private val isProcessingCommand = AtomicBoolean(false)
    private val isTtsSpeaking = AtomicBoolean(false)
    @Volatile
    private var localVoskModel: Model? = null
    private val voskInitStarted = AtomicBoolean(false)
    @Volatile
    private var commandNoSpeechTimeoutMs: Long = 3000L
    @Volatile
    private var isFollowUpCapture: Boolean = false
    private val preCommandLock = Any()
    private val preCommandBuffer = ArrayList<Short>(SAMPLE_RATE * 2)
    private var audioRecord: AudioRecord? = null
    private var recordThread: Thread? = null
    private val executor = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("astra_prefs", Context.MODE_PRIVATE)
    private var configuredServerUrl: String = "http://192.168.31.69:7890"
    @Volatile
    private var lastWorkingServerUrl: String =
        prefs.getString("last_working_server_url", "http://192.168.31.69:7890") ?: "http://192.168.31.69:7890"

    var onWakeWordDetected: ((transcript: String) -> Unit)? = null
    var onBackgroundCommandResult: ((transcript: String, reply: String) -> Unit)? = null
    var onBackgroundFollowUpTimeout: (() -> Unit)? = null
    var onLogMessage: ((tag: String, msg: String) -> Unit)? = null

    fun isListening(): Boolean = isRunning.get()
    fun isBusy(): Boolean = isCapturingCommand.get() || isAwaitingCommandCapture.get() || isProcessingCommand.get() || isTtsSpeaking.get()

    fun setTtsSpeaking(speaking: Boolean) {
        isTtsSpeaking.set(speaking)
    }

    fun triggerBackgroundFollowUp(noSpeechTimeoutMs: Long = 5000L) {
        if (isCapturingCommand.get() || isAwaitingCommandCapture.get() || isProcessingCommand.get()) {
            return
        }
        if (!isRunning.get()) {
            start()
        }
        synchronized(preCommandLock) {
            preCommandBuffer.clear()
        }
        commandNoSpeechTimeoutMs = noSpeechTimeoutMs
        isFollowUpCapture = true
        isTtsSpeaking.set(false)
        isAwaitingCommandCapture.set(false)
        isCapturingCommand.set(true)
        log("CMD", "Follow-up listening active for ${noSpeechTimeoutMs}ms...")
    }

    fun setServerUrl(url: String) {
        if (url.isNotBlank()) {
            configuredServerUrl = url.trimEnd('/')
        }
    }

    fun start() {
        if (!HandsFree.shouldListenNow(context)) {
            log("KWS", "Wake-word mic paused (driving/charging-only battery mode).")
            return
        }
        initOnDeviceVosk()
        if (isRunning.getAndSet(true)) return
        log("KWS", "Starting silent AudioRecord wake-word loop...")
        startAudioLoop()
    }

    private fun initOnDeviceVosk() {
        if (!voskInitStarted.compareAndSet(false, true)) return
        executor.execute {
            try {
                val assetName = "vosk-model-small-en-in-0.4"
                val destDir = File(context.filesDir, assetName)
                val marker = File(destDir, ".unpacked_v1")
                if (!marker.exists()) {
                    log("KWS", "Unpacking on-device Vosk model for offline wake word...")
                    copyAssetFolder(assetName, destDir)
                    marker.writeText("ok")
                }
                localVoskModel = Model(destDir.absolutePath)
                log("KWS", "On-device Vosk wake-word engine READY (zero server dependency!)")
            } catch (e: Exception) {
                log("WARN", "On-device Vosk init failed (will use server fallback): ${e.message}")
            }
        }
    }

    private fun copyAssetFolder(assetPath: String, destDir: File) {
        val children = context.assets.list(assetPath) ?: emptyArray()
        if (children.isEmpty()) {
            destDir.parentFile?.mkdirs()
            context.assets.open(assetPath).use { input ->
                FileOutputStream(destDir).use { output ->
                    input.copyTo(output)
                }
            }
        } else {
            destDir.mkdirs()
            for (child in children) {
                copyAssetFolder("$assetPath/$child", File(destDir, child))
            }
        }
    }

    fun stop() {
        if (!isRunning.getAndSet(false)) return
        isAwaitingCommandCapture.set(false)
        isCapturingCommand.set(false)
        log("KWS", "Stopping silent AudioRecord wake-word loop...")
        stopAudioRecord()
        // Wait briefly for recordThread to exit AudioRecord.read() so SpeechRecognizer gets clean mic ownership
        try {
            recordThread?.join(250)
        } catch (_: InterruptedException) {}
        recordThread = null
    }

    private fun log(tag: String, msg: String) {
        Log.i(TAG, "[$tag] $msg")
        mainHandler.post {
            onLogMessage?.invoke(tag, msg)
        }
    }

    private fun startAudioLoop() {
        try {
            val minBufSize = AudioRecord.getMinBufferSize(SAMPLE_RATE, CHANNEL_CONFIG, AUDIO_FORMAT)
            val bufferSize = Math.max(minBufSize, 8192)

            audioRecord = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                SAMPLE_RATE,
                CHANNEL_CONFIG,
                AUDIO_FORMAT,
                bufferSize
            )

            if (audioRecord?.state != AudioRecord.STATE_INITIALIZED) {
                log("ERROR", "AudioRecord initialization failed (state != INITIALIZED)")
                return
            }

            // Enable hardware Automatic Gain Control (AGC) on Qualcomm Snapdragon for far-field 5-10m speech
            val sessionId = audioRecord?.audioSessionId ?: 0
            if (sessionId != 0) {
                try {
                    if (android.media.audiofx.AutomaticGainControl.isAvailable()) {
                        android.media.audiofx.AutomaticGainControl.create(sessionId)?.apply {
                            enabled = true
                        }
                        log("KWS", "Hardware AGC active for far-field microphone capture")
                    }
                } catch (e: Exception) {
                    log("WARN", "AGC initialization: ${e.message}")
                }
            }

            audioRecord?.startRecording()
            log("KWS", "AudioRecord recording active. Listening silently.")

            recordThread = Thread({
                val ringBufferSize = (SAMPLE_RATE * BUFFER_SECONDS).toInt()
                val ringBuffer = ShortArray(ringBufferSize)
                var writePos = 0

                val chunk = ShortArray(CHUNK_SIZE)
                var ambientRms = 20.0
                var speechFrames = 0
                var silenceFrames = 0
                var inUtterance = false
                var maxUtteranceRms = 0.0
                var lastVerifyTime = 0L
                var streamRec: Recognizer? = null
                var streamRecChunks = 0
                var quietStreakChunks = 0

                val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                while (isRunning.get()) {
                    if (isCapturingCommand.get()) {
                        try { streamRec?.close() } catch (_: Exception) {}
                        streamRec = null
                        streamRecChunks = 0
                        // Capture full user voice command directly from ForegroundService AudioRecord (Android 14 safe!)
                        captureCommandFromActiveMic(audioRecord, ambientRms)
                        speechFrames = 0
                        silenceFrames = 0
                        inUtterance = false
                        maxUtteranceRms = 0.0
                        lastVerifyTime = System.currentTimeMillis()
                        continue
                    }

                    val read = audioRecord?.read(chunk, 0, chunk.size) ?: -1
                    if (read > 0) {
                        // If awaiting command capture (during overlay settle), buffer audio instead of losing it
                        if (isAwaitingCommandCapture.get()) {
                            synchronized(preCommandLock) {
                                for (i in 0 until read) {
                                    preCommandBuffer.add(chunk[i])
                                }
                            }
                            continue
                        }

                        // While processing a command or speaking TTS, pause wake-word VAD so ASTRA never interrupts/wakes itself
                        if (isProcessingCommand.get() || isTtsSpeaking.get()) {
                            try { streamRec?.close() } catch (_: Exception) {}
                            streamRec = null
                            streamRecChunks = 0
                            speechFrames = 0
                            silenceFrames = 0
                            inUtterance = false
                            maxUtteranceRms = 0.0
                            continue
                        }

                        // Copy into circular ring buffer
                        for (i in 0 until read) {
                            ringBuffer[(writePos + i) % ringBufferSize] = chunk[i]
                        }
                        writePos = (writePos + read) % ringBufferSize

                        // Calculate RMS energy
                        var sum = 0.0
                        for (i in 0 until read) {
                            sum += chunk[i] * chunk[i]
                        }
                        val rms = Math.sqrt(sum / read)

                        // Asymmetric background noise floor: adapt downward fast, upward slowly, never during speech
                        if (!inUtterance) {
                            ambientRms = if (rms < ambientRms) {
                                ambientRms * 0.90 + rms * 0.10
                            } else {
                                ambientRms * 0.988 + rms * 0.012
                            }
                        }

                        // Continuous Streaming On-Device Vosk Wake-Word (never cuts "Hey Astra" across 1s windows!)
                        // Low-power silence gate: sleep Vosk during prolonged silence (>1.5s) to save battery.
                        val wakeGateRms = Math.max(15.0, ambientRms * 1.12)
                        if (rms < wakeGateRms) {
                            quietStreakChunks++
                        } else {
                            quietStreakChunks = 0
                        }
                        val voskModel = localVoskModel
                        val audioMode = am?.mode ?: AudioManager.MODE_NORMAL
                        val inPhoneCall = audioMode == AudioManager.MODE_IN_CALL || audioMode == AudioManager.MODE_IN_COMMUNICATION
                        if (voskModel != null && !inPhoneCall) {
                            if (quietStreakChunks > 24) {
                                // Pure room silence: close/skip Vosk decoding to minimize background battery drain
                                if (streamRec != null) {
                                    try { streamRec?.close() } catch (_: Exception) {}
                                    streamRec = null
                                    streamRecChunks = 0
                                }
                                continue
                            }
                            val musicPlaying = am?.isMusicActive == true
                            val now = System.currentTimeMillis()
                            if (now - lastVerifyTime > 900L) {
                                try {
                                    if (streamRec == null) {
                                        streamRec = Recognizer(voskModel, SAMPLE_RATE.toFloat(), "[\"hey astra\", \"astra\", \"[unk]\"]").apply {
                                            setWords(true)
                                        }
                                        streamRecChunks = 0
                                    }
                                    // Convert raw chunk to 16-bit LE PCM (avoid per-64ms-chunk AGC which distorts Vosk acoustic frames)
                                    val chunkBytes = ByteArray(read * 2)
                                    for (i in 0 until read) {
                                        val boosted = (chunk[i] * 3).coerceIn(-32767, 32767)
                                        chunkBytes[i * 2] = (boosted and 0xFF).toByte()
                                        chunkBytes[i * 2 + 1] = ((boosted shr 8) and 0xFF).toByte()
                                    }
                                    val isFinal = streamRec!!.acceptWaveForm(chunkBytes, chunkBytes.size)
                                    streamRecChunks++

                                    if (isFinal) {
                                        val resJson = JSONObject(streamRec!!.result)
                                        val rawText = resJson.optString("text", "").lowercase()
                                        val tokens = rawText.split(Regex("\\s+")).filter { it.isNotBlank() }
                                        val hasUnk = tokens.any { it == "[unk]" }
                                        val cleaned = tokens.filter { it != "[unk]" }.joinToString(" ")

                                        if (cleaned.contains("astra")) {
                                            var minWordConf = 1.0
                                            val wordsArr = resJson.optJSONArray("result")
                                            var wordCount = 0
                                            if (wordsArr != null) {
                                                for (i in 0 until wordsArr.length()) {
                                                    val w = wordsArr.optJSONObject(i) ?: continue
                                                    val word = w.optString("word", "")
                                                    if (word.isNotBlank() && word != "[unk]") {
                                                        wordCount++
                                                        val c = w.optDouble("conf", 1.0)
                                                        if (c < minWordConf) minWordConf = c
                                                    }
                                                }
                                            }
                                            if (wordCount == 0) minWordConf = 0.0

                                            val isHeyAstra = cleaned == "hey astra" || cleaned.contains("hey astra")
                                            val isBareAstra = !isHeyAstra && cleaned == "astra"
                                            val accepted = if (musicPlaying) {
                                                // During YT/Reels/music: require high confidence AND (if enrolled) owner voice print
                                                if (isHeyAstra && minWordConf >= 0.85) {
                                                    val snap = ShortArray(ringBufferSize)
                                                    val startRead = writePos % ringBufferSize
                                                    for (k in 0 until ringBufferSize) {
                                                        snap[k] = ringBuffer[(startRead + k) % ringBufferSize]
                                                    }
                                                    val sim = LocalVoicePrint.similarity(context, snap)
                                                    if (sim < 0.72f) {
                                                        log("VAD", "Rejected wake during media: voicePrint sim=${"%.2f".format(sim)} < 0.72")
                                                        false
                                                    } else {
                                                        true
                                                    }
                                                } else {
                                                    false
                                                }
                                            } else {
                                                (isHeyAstra && minWordConf >= 0.65) ||
                                                    (isBareAstra && !hasUnk && minWordConf >= 0.85)
                                            }

                                            if (accepted) {
                                                lastVerifyTime = now
                                                log("MATCH", ">>> STREAMING WAKE-WORD: '$cleaned' (final=true, conf=${"%.2f".format(minWordConf)}, music=$musicPlaying) <<<")
                                                try { streamRec?.close() } catch (_: Exception) {}
                                                streamRec = null
                                                streamRecChunks = 0
                                                triggerWakeMatched(cleaned)
                                                continue
                                            }
                                        }
                                    }

                                    // Reset streaming recognizer every ~6s (95 chunks) so FST stays fresh
                                    if (streamRecChunks >= 95) {
                                        try { streamRec?.close() } catch (_: Exception) {}
                                        streamRec = null
                                        streamRecChunks = 0
                                    }
                                } catch (e: Exception) {
                                    try { streamRec?.close() } catch (_: Exception) {}
                                    streamRec = null
                                    streamRecChunks = 0
                                }
                            }
                            continue
                        }
                        // Far-field + background music sensitivity
                        val speechThreshold = Math.max(26.0, ambientRms * 1.15)

                        if (rms > speechThreshold) {
                            speechFrames++
                            silenceFrames = 0
                            if (rms > maxUtteranceRms) maxUtteranceRms = rms
                            if (speechFrames >= 2) {
                                inUtterance = true
                            }
                        } else {
                            if (inUtterance) {
                                silenceFrames++
                                // If silence is brief (< 250ms), keep accumulating as part of the wake phrase
                                if (silenceFrames > 6 && speechFrames < 3) {
                                    // Too short to be "Hey Astra", reset
                                    inUtterance = false
                                    speechFrames = 0
                                    silenceFrames = 0
                                    maxUtteranceRms = 0.0
                                }
                            } else {
                                speechFrames = Math.max(0, speechFrames - 1)
                                if (speechFrames == 0) maxUtteranceRms = 0.0
                            }
                        }

                        // Complete wake phrase detection ("Hey Astra" is ~600-900ms):
                        // Require >= 512ms speech (8 frames) + >= 256ms pause so ambient noise bumps don't trigger
                        val now = System.currentTimeMillis()
                        val utteranceComplete = inUtterance && (
                            (speechFrames >= 8 && silenceFrames >= 4) ||
                            (speechFrames >= 16)
                        )

                        if (utteranceComplete && !isVerifying.get() && !isAwaitingCommandCapture.get() && (now - lastVerifyTime > 600)) {
                            val durationMs = speechFrames * 64
                            val peakRms = maxUtteranceRms
                            inUtterance = false
                            speechFrames = 0
                            silenceFrames = 0
                            maxUtteranceRms = 0.0

                            if (peakRms < 12.0) {
                                continue
                            }

                            val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                            val audioMode = am?.mode ?: AudioManager.MODE_NORMAL
                            if (audioMode == AudioManager.MODE_IN_CALL || audioMode == AudioManager.MODE_IN_COMMUNICATION) {
                                continue
                            }
                            val musicPlaying = am?.isMusicActive == true
                            if (musicPlaying && peakRms < 32.0) {
                                continue
                            }

                            lastVerifyTime = now
                            isVerifying.set(true)
                            log("VAD", "Full wake utterance captured (~${durationMs}ms speech, peakRMS: ${peakRms.toInt()}, music=$musicPlaying). Verifying...")

                            // Snapshot the full 2.0s ring buffer so "Hey Jarvis" is never clipped
                            val snapshotLength = ringBufferSize
                            val snapshot = ShortArray(snapshotLength)
                            val startRead = writePos % ringBufferSize
                            for (i in 0 until snapshotLength) {
                                snapshot[i] = ringBuffer[(startRead + i) % ringBufferSize]
                            }

                            // Verify asynchronously on background thread
                            executor.execute {
                                verifyAudioSnapshot(snapshot, musicPlaying, peakRms)
                            }
                        }
                    } else if (read < 0) {
                        log("WARN", "AudioRecord read returned error code: $read")
                        Thread.sleep(50)
                    }
                }
            }, "JarvisSilentVadThread").apply {
                priority = Thread.NORM_PRIORITY
                start()
            }
        } catch (e: Exception) {
            log("ERROR", "Failed to start AudioRecord loop: ${e.message}")
        }
    }

    /**
     * Normalize 16-bit PCM samples with light AGC so quiet/far-field speech decodes cleanly.
     */
    private fun normalizeSamplesToPcmBytes(samples: ShortArray): ByteArray {
        var maxAbs = 0
        for (s in samples) {
            val a = kotlin.math.abs(s.toInt())
            if (a > maxAbs) maxAbs = a
        }
        val normSamples = if (maxAbs in 80..11000) {
            val gain = kotlin.math.min(20.0, 22000.0 / maxAbs)
            ShortArray(samples.size) { i ->
                (samples[i] * gain).toInt().coerceIn(-32767, 32767).toShort()
            }
        } else if (maxAbs > 29500) {
            val gain = 25000.0 / maxAbs
            ShortArray(samples.size) { i ->
                (samples[i] * gain).toInt().coerceIn(-32767, 32767).toShort()
            }
        } else {
            samples
        }

        val byteBuffer = ByteBuffer.allocate(normSamples.size * 2).order(ByteOrder.LITTLE_ENDIAN)
        for (s in normSamples) {
            byteBuffer.putShort(s)
        }
        return byteBuffer.array()
    }

    private fun verifyAudioSnapshot(samples: ShortArray, musicPlaying: Boolean = false, peakRms: Double = 0.0) {
        try {
            val pcmBytes = normalizeSamplesToPcmBytes(samples)

            var matchFound = false
            var recognizedText = ""

            // 1. Fast On-Device Vosk Grammar Check (<100ms, zero Wi-Fi/laptop needed!)
            val voskModel = localVoskModel
            if (voskModel != null) {
                try {
                    Recognizer(voskModel, SAMPLE_RATE.toFloat(), "[\"hey astra\", \"astra\", \"[unk]\"]").use { rec ->
                        rec.setWords(true)
                        rec.acceptWaveForm(pcmBytes, pcmBytes.size)
                        val resJson = JSONObject(rec.finalResult)
                        val rawText = resJson.optString("text", "").lowercase()
                        val tokens = rawText.split(Regex("\\s+")).filter { it.isNotBlank() }
                        val hasUnk = tokens.any { it == "[unk]" }
                        val cleaned = tokens.filter { it != "[unk]" }.joinToString(" ")
                        val wordsArr = resJson.optJSONArray("result")
                        var minWordConf = 1.0
                        var wordCount = 0
                        if (wordsArr != null) {
                            for (i in 0 until wordsArr.length()) {
                                val w = wordsArr.optJSONObject(i) ?: continue
                                val word = w.optString("word", "")
                                if (word.isNotBlank() && word != "[unk]") {
                                    wordCount++
                                    val c = w.optDouble("conf", 1.0)
                                    if (c < minWordConf) minWordConf = c
                                }
                            }
                        }
                        if (wordCount == 0) minWordConf = 0.0

                        val isHeyAstra = cleaned == "hey astra" || cleaned.contains("hey astra")
                        val isBareAstra = !isHeyAstra && cleaned == "astra"
                        val accepted = if (musicPlaying) {
                            // During YT/Reels/music playback: allow "hey astra" (>=0.50), or loud/clear bare "astra" (>=0.92 & peakRms>=150)
                            (isHeyAstra && minWordConf >= 0.50) || (isBareAstra && !hasUnk && minWordConf >= 0.92 && peakRms >= 150.0)
                        } else {
                            (isHeyAstra && minWordConf >= 0.55) || (isBareAstra && !hasUnk && minWordConf >= 0.80)
                        }

                        if (accepted) {
                            matchFound = true
                            recognizedText = cleaned
                            log("MATCH", ">>> ON-DEVICE WAKE-WORD: '$recognizedText' (conf=${"%.2f".format(minWordConf)}, music=$musicPlaying) <<<")
                        } else {
                            log("VAD", "On-device Vosk: '$rawText' (conf=${"%.2f".format(minWordConf)}, music=$musicPlaying) -> no wake")
                        }
                    }
                } catch (e: Exception) {
                    log("WARN", "On-device Vosk decode error: ${e.message}")
                }
            } else {
                // 2. Server fallback only while on-device Vosk is still unpacking
                val b64Audio = Base64.encodeToString(pcmBytes, Base64.NO_WRAP)
                val serverUrls = listOfNotNull(
                    lastWorkingServerUrl,
                    configuredServerUrl,
                    "http://192.168.31.69:7890",
                    "http://127.0.0.1:7890"
                ).distinct()

                for (baseUrl in serverUrls) {
                    try {
                        val url = URL("$baseUrl/api/wake/verify")
                        val conn = (url.openConnection() as HttpURLConnection).apply {
                            requestMethod = "POST"
                            connectTimeout = if (baseUrl.contains("127.0.0.1")) 350 else 800
                            readTimeout = 4000
                            doOutput = true
                            setRequestProperty("Content-Type", "application/json")
                        }

                        val postData = JSONObject().apply {
                            put("audio_b64", b64Audio)
                            put("sample_rate", SAMPLE_RATE)
                            put("device", "NothingPhone2")
                        }.toString().toByteArray()

                        conn.outputStream.use { it.write(postData) }

                        if (conn.responseCode == 200) {
                            if (lastWorkingServerUrl != baseUrl) {
                                lastWorkingServerUrl = baseUrl
                                prefs.edit().putString("last_working_server_url", baseUrl).apply()
                            }
                            val responseText = conn.inputStream.bufferedReader().readText()
                            val json = JSONObject(responseText)
                            val wake = json.optBoolean("wake", false)
                            val text = json.optString("text", "")
                            val isOwner = json.optBoolean("is_owner", false)
                            val conf = json.optDouble("confidence", 0.0)
                            if (wake) {
                                matchFound = true
                                recognizedText = if (text.isNotBlank()) text else "hey astra"
                                log("MATCH", ">>> WAKE-WORD AUTHENTICATED: '$recognizedText' (Owner: $isOwner, Conf: $conf) <<<")
                            } else {
                                log("VAD", "Checked by server: wake=$wake, text='$text', owner=$isOwner, conf=$conf")
                            }
                            break
                        } else {
                            log("WARN", "$baseUrl returned HTTP ${conn.responseCode}")
                        }
                    } catch (e: Exception) {
                        log("WARN", "Endpoint $baseUrl failed: ${e.message}")
                    }
                }
            }

            if (matchFound) {
                triggerWakeMatched(recognizedText)
            } else {
                log("VAD", "No keyword match or speaker mismatch.")
            }
        } catch (e: Exception) {
            log("WARN", "Error during wake verification: ${e.message}")
        } finally {
            isVerifying.set(false)
        }
    }

    private fun triggerWakeMatched(recognizedText: String) {
        if (MainActivity.isAppInForeground) {
            mainHandler.post {
                stop()
                onWakeWordDetected?.invoke(recognizedText)
            }
        } else {
            // Background mode: keep ForegroundService AudioRecord open and capture command directly!
            log("CMD", "Background mode active — buffering pre-roll and arming command capture in 300ms...")
            synchronized(preCommandLock) {
                preCommandBuffer.clear()
            }
            isAwaitingCommandCapture.set(true)
            mainHandler.post {
                OverlayManager.getInstance(context).showOverlay("listening", "Listening to your command...")
            }
            mainHandler.postDelayed({
                isAwaitingCommandCapture.set(false)
                if (isRunning.get() && !MainActivity.isAppInForeground) {
                    isCapturingCommand.set(true)
                } else {
                    synchronized(preCommandLock) { preCommandBuffer.clear() }
                }
            }, 300L)
        }
    }

    private fun captureCommandFromActiveMic(recorder: AudioRecord?, noiseFloor: Double) {
        if (recorder == null) {
            isCapturingCommand.set(false)
            return
        }
        val cmdChunk = ShortArray(CHUNK_SIZE)
        val captured = ArrayList<Short>(SAMPLE_RATE * 5)
        var speechStarted = false
        var consecutiveSpeechChunks = 0
        var silentChunks = 0
        val threshold = Math.max(24.0, noiseFloor * 1.35)
        val silenceCeiling = Math.max(20.0, noiseFloor * 1.08)
        val minOnsetChunks = if (isFollowUpCapture) 4 else 1
        val noSpeechTimeout = commandNoSpeechTimeoutMs
        val wasFollowUp = isFollowUpCapture
        commandNoSpeechTimeoutMs = 3000L
        isFollowUpCapture = false

        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        var usedBtMic = false
        try {
            // Car / headset mic routing on Android 12+: use Bluetooth SCO device while capturing command
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S && am != null) {
                val btMic = am.availableCommunicationDevices.firstOrNull {
                    it.type == android.media.AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                        it.type == android.media.AudioDeviceInfo.TYPE_BLE_HEADSET
                }
                if (btMic != null && am.setCommunicationDevice(btMic)) {
                    usedBtMic = true
                    log("CMD", "Switched mic to Bluetooth device: ${btMic.productName}")
                }
            }
            // Prepend audio buffered during the 300ms await window so command start isn't clipped
            synchronized(preCommandLock) {
                if (preCommandBuffer.isNotEmpty()) {
                    captured.addAll(preCommandBuffer)
                    preCommandBuffer.clear()
                }
            }

            // Check if pre-buffered audio already contains speech onset
            if (captured.size >= CHUNK_SIZE) {
                var sum = 0.0
                for (i in 0 until captured.size) {
                    val s = captured[i].toDouble()
                    sum += s * s
                }
                if (Math.sqrt(sum / captured.size) > threshold) {
                    speechStarted = true
                }
            }

            val startMs = System.currentTimeMillis()
            while (isRunning.get() && isCapturingCommand.get()) {
                val elapsed = System.currentTimeMillis() - startMs
                if (elapsed > 6500L) break // max 6.5s command
                if (!speechStarted && elapsed > noSpeechTimeout) break // no speech within timeout

                val n = recorder.read(cmdChunk, 0, cmdChunk.size)
                if (n > 0) {
                    var sum = 0.0
                    for (i in 0 until n) {
                        captured.add(cmdChunk[i])
                        sum += cmdChunk[i] * cmdChunk[i]
                    }
                    val rms = Math.sqrt(sum / n)
                    val normAmp = ((rms - 10.0) / 180.0).toFloat().coerceIn(0.08f, 1.0f)
                    OverlayManager.getInstance(context).updateOverlay(amplitude = normAmp)
                    if (rms > threshold) {
                        consecutiveSpeechChunks++
                        if (consecutiveSpeechChunks >= minOnsetChunks) {
                            speechStarted = true
                        }
                        silentChunks = 0
                    } else {
                        consecutiveSpeechChunks = 0
                        if (speechStarted) {
                            if (rms > silenceCeiling) {
                                silentChunks = 0
                            } else {
                                silentChunks++
                            }
                            if (elapsed >= 1200L && silentChunks >= 14) { // ~0.9s silence after >= 1.2s capture -> done!
                                break
                            }
                        }
                    }
                }
            }
        } catch (e: Exception) {
            log("WARN", "Background command capture error: ${e.message}")
        } finally {
            if (usedBtMic && android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                try { am?.clearCommunicationDevice() } catch (_: Exception) {}
            }
            isCapturingCommand.set(false)
        }

        if (!speechStarted || captured.size < SAMPLE_RATE / 3) {
            log("CMD", "No background command speech detected (speechStarted=$speechStarted, samples=${captured.size}, followUp=$wasFollowUp).")
            mainHandler.post {
                if (wasFollowUp && onBackgroundFollowUpTimeout != null) {
                    onBackgroundFollowUpTimeout?.invoke()
                } else {
                    OverlayManager.getInstance(context).hideOverlay(600)
                    onBackgroundCommandResult?.invoke("", "")
                }
            }
            return
        }

        val samples = captured.toShortArray()
        lastCommandSamples = samples
        log("CMD", "Captured ${samples.size} samples (${samples.size * 1000 / SAMPLE_RATE}ms) for background STT.")
        mainHandler.post {
            OverlayManager.getInstance(context).updateOverlay("processing", "Thinking...")
        }

        isProcessingCommand.set(true)
        executor.execute {
            try {
                sendBackgroundCommandToServer(samples, wasFollowUp)
            } finally {
                isProcessingCommand.set(false)
            }
        }
    }

    private fun sendBackgroundCommandToServer(samples: ShortArray, wasFollowUp: Boolean = false) {
        val isLocked = OverlayManager.getInstance(context).isDeviceLocked()
        val pcmBytes = normalizeSamplesToPcmBytes(samples)

        // Fast-path (<100ms): when unlocked, check on-device Vosk first for instant open/call actions
        val voskModel = localVoskModel
        var preTranscribedLocal = ""
        if (!isLocked && voskModel != null) {
            try {
                Recognizer(voskModel, SAMPLE_RATE.toFloat()).use { rec ->
                    rec.acceptWaveForm(pcmBytes, pcmBytes.size)
                    preTranscribedLocal = JSONObject(rec.finalResult).optString("text", "").trim()
                }
            } catch (_: Exception) {}
            if (preTranscribedLocal.isNotBlank()) {
                val isInstantDeviceCmd = preTranscribedLocal.lowercase().matches(
                    Regex("^(?:(?:hey\\s+)?(?:astra|jarvis)\\s+)?(?:(?:can|could|would)\\s+you\\s+|please\\s+)?(?:open|launch|start|play|connect|pair|bluetooth)\\b.+")
                )
                if (isInstantDeviceCmd) {
                    log("CMD", "Instant on-device action: '$preTranscribedLocal'")
                    mainHandler.post {
                        onBackgroundCommandResult?.invoke(preTranscribedLocal, "")
                    }
                    return
                }
            }
        }

        val b64Audio = Base64.encodeToString(pcmBytes, Base64.NO_WRAP)

        val onHomeLan = isOnHomeLan()
        val serverUrls = listOfNotNull(
            lastWorkingServerUrl,
            configuredServerUrl,
            "http://192.168.31.69:7890",
            "http://127.0.0.1:7890"
        ).distinct().filter { url ->
            onHomeLan || !url.contains("192.168.31.")
        }

        for (baseUrl in serverUrls) {
            try {
                val url = URL("$baseUrl/api/voice/command")
                val conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = if (baseUrl.contains("127.0.0.1")) 350 else 650
                    readTimeout = if (baseUrl.contains("127.0.0.1")) 3500 else 10000
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                }
                val payload = JSONObject().apply {
                    put("audio_b64", b64Audio)
                    put("sample_rate", SAMPLE_RATE)
                    put("require_owner_voice", isLocked)
                }.toString().toByteArray()
                conn.outputStream.use { it.write(payload) }

                if (conn.responseCode == 200) {
                    if (lastWorkingServerUrl != baseUrl) {
                        lastWorkingServerUrl = baseUrl
                        prefs.edit().putString("last_working_server_url", baseUrl).apply()
                    }
                    val json = JSONObject(conn.inputStream.bufferedReader().readText())
                    val rejectedVoice = json.optBoolean("rejected_voice", false)
                    val transcript = if (rejectedVoice) "" else json.optString("transcript", "")
                    val reply = json.optString("reply", "")
                    val cleanLow = transcript.trim().lowercase().replace(Regex("[^a-z\\s]"), "")
                    val isFollowUpFiller = wasFollowUp && cleanLow in setOf("so", "uh", "um", "ah", "hmm", "oh", "hm")
                    log("CMD", "Background STT (locked=$isLocked, rejected=$rejectedVoice): '$transcript' -> '$reply'")
                    if (!isFollowUpFiller && (reply.isNotBlank() || transcript.isNotBlank())) {
                        mainHandler.post {
                            OverlayManager.getInstance(context).updateOverlay(
                                state = "speaking",
                                text = if (reply.isNotBlank()) reply else transcript,
                                query = if (rejectedVoice) null else transcript,
                            )
                            onBackgroundCommandResult?.invoke(transcript, reply)
                        }
                        return
                    }
                    // Server answered 200 with empty transcript (silence/noise)
                    mainHandler.post {
                        if (wasFollowUp && onBackgroundFollowUpTimeout != null) {
                            onBackgroundFollowUpTimeout?.invoke()
                        } else {
                            OverlayManager.getInstance(context).updateOverlay(state = "speaking", text = "Didn't catch that, sir.")
                            OverlayManager.getInstance(context).hideOverlay(1400)
                            onBackgroundCommandResult?.invoke("", "")
                        }
                    }
                    return
                }
            } catch (e: Exception) {
                log("WARN", "Background command endpoint $baseUrl failed: ${e.message}")
            }
        }

        // Security: when phone is locked, NEVER execute commands offline without Voice ID verification!
        if (isLocked) {
            val denyMsg = "Cannot verify voice signature offline. Unlock your phone to continue."
            log("CMD", "Lock-screen command blocked offline (Voice ID required).")
            mainHandler.post {
                OverlayManager.getInstance(context).updateOverlay(state = "speaking", text = denyMsg)
                onBackgroundCommandResult?.invoke("", denyMsg)
            }
            return
        }

        // Offline / Laptop-off fallback (unlocked only): use preTranscribedLocal from Vosk!
        if (preTranscribedLocal.isNotBlank()) {
            log("CMD", "On-device fallback STT: '$preTranscribedLocal'")
            val fallbackReply = queryDirectAiOrOfflineReply(preTranscribedLocal)
            mainHandler.post {
                if (fallbackReply.isNotBlank()) {
                    OverlayManager.getInstance(context).updateOverlay(
                        state = "speaking",
                        text = fallbackReply,
                        query = preTranscribedLocal,
                    )
                }
                onBackgroundCommandResult?.invoke(preTranscribedLocal, fallbackReply)
            }
            return
        }

        mainHandler.post {
            if (wasFollowUp && onBackgroundFollowUpTimeout != null) {
                onBackgroundFollowUpTimeout?.invoke()
            } else {
                OverlayManager.getInstance(context).updateOverlay(state = "speaking", text = "Didn't catch that, sir.")
                OverlayManager.getInstance(context).hideOverlay(1400)
                onBackgroundCommandResult?.invoke("", "")
            }
        }
    }

    /**
     * Offline/Standalone reply helper: uses Groq or Gemini API key from FlutterSharedPreferences
     * when laptop server is unreachable, with basic local time/date/greeting fallback.
     */
    private fun queryDirectAiOrOfflineReply(prompt: String): String {
        try {
            val flutterPrefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val groqKey = (flutterPrefs.getString("flutter.astra_groq_api_key", "") ?: "").trim()
            val geminiKey = (flutterPrefs.getString("flutter.astra_gemini_api_key", "") ?: "").trim()

            if (groqKey.isNotEmpty()) {
                try {
                    val conn = (URL("https://api.groq.com/openai/v1/chat/completions").openConnection() as HttpURLConnection).apply {
                        requestMethod = "POST"
                        connectTimeout = 4000
                        readTimeout = 8000
                        doOutput = true
                        setRequestProperty("Authorization", "Bearer $groqKey")
                        setRequestProperty("Content-Type", "application/json")
                    }
                    val body = JSONObject().apply {
                        put("model", "llama-3.3-70b-versatile")
                        put("max_tokens", 160)
                        put("temperature", 0.5)
                        put("messages", org.json.JSONArray().apply {
                            put(JSONObject().apply {
                                put("role", "system")
                                put("content", "You are ASTRA, a concise, helpful personal AI assistant. Answer in 1-2 short spoken sentences.")
                            })
                            put(JSONObject().apply {
                                put("role", "user")
                                put("content", prompt)
                            })
                        })
                    }.toString().toByteArray()
                    conn.outputStream.use { it.write(body) }
                    if (conn.responseCode == 200) {
                        val res = JSONObject(conn.inputStream.bufferedReader().readText())
                        val text = res.optJSONArray("choices")?.optJSONObject(0)
                            ?.optJSONObject("message")?.optString("content", "")?.trim()
                        if (!text.isNullOrBlank()) return text
                    }
                } catch (_: Exception) {}
            }

            if (geminiKey.isNotEmpty()) {
                try {
                    val conn = (URL("https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=$geminiKey").openConnection() as HttpURLConnection).apply {
                        requestMethod = "POST"
                        connectTimeout = 4000
                        readTimeout = 8000
                        doOutput = true
                        setRequestProperty("Content-Type", "application/json")
                    }
                    val body = JSONObject().apply {
                        put("contents", org.json.JSONArray().apply {
                            put(JSONObject().apply {
                                put("parts", org.json.JSONArray().apply {
                                    put(JSONObject().apply {
                                        put("text", "You are ASTRA, a concise personal AI assistant. Answer in 1-2 short spoken sentences: $prompt")
                                    })
                                })
                            })
                        })
                    }.toString().toByteArray()
                    conn.outputStream.use { it.write(body) }
                    if (conn.responseCode == 200) {
                        val res = JSONObject(conn.inputStream.bufferedReader().readText())
                        val text = res.optJSONArray("candidates")?.optJSONObject(0)
                            ?.optJSONObject("content")?.optJSONArray("parts")?.optJSONObject(0)
                            ?.optString("text", "")?.trim()
                        if (!text.isNullOrBlank()) return text
                    }
                } catch (_: Exception) {}
            }
        } catch (_: Exception) {}

        val low = prompt.lowercase()
        val cal = java.util.Calendar.getInstance()
        return when {
            Regex("""\btime\b""").containsMatchIn(low) && !low.contains("timer") -> {
                val fmt = java.text.SimpleDateFormat("h:mm a", java.util.Locale.getDefault())
                "It's ${fmt.format(cal.time)}, sir."
            }
            Regex("""\b(?:date|day)\b""").containsMatchIn(low) -> {
                val fmt = java.text.SimpleDateFormat("EEEE, MMMM d", java.util.Locale.getDefault())
                "Today is ${fmt.format(cal.time)}, sir."
            }
            Regex("""\b(?:hello|hi)\b""").containsMatchIn(low) -> "Hello sir, I'm listening."
            else -> ""
        }
    }

    /** True only when the phone's active network has a 192.168.31.x address (avoids home LAN timeouts on mobile data). */
    private fun isOnHomeLan(): Boolean {
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? android.net.ConnectivityManager ?: return false
            val net = cm.activeNetwork ?: return false
            val lp = cm.getLinkProperties(net) ?: return false
            lp.linkAddresses.any { it.address.hostAddress?.startsWith("192.168.31.") == true }
        } catch (_: Exception) {
            false
        }
    }

    private fun stopAudioRecord() {
        try {
            audioRecord?.stop()
            audioRecord?.release()
        } catch (_: Exception) {}
        audioRecord = null
        recordThread = null
    }
}
