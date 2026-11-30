# VOICE SERVICE DESIGN — JARVIS × Nothing Phone (2)

> [!IMPORTANT]
> This document defines the end-to-end voice pipeline for JARVIS running on-device on a Nothing Phone (2). It covers the current state, target architecture, operating modes, wake word options, STT/TTS strategy, microphone management, and a phased implementation plan.

---

## 1. Current State Analysis

### What Exists Today

The current voice system is **entirely server-dependent**:

1. **Flutter VoiceProvider** (`voice_provider.dart`): State machine with states `idle → requestingPermission → listening → processing → error`. When user taps mic, it calls `_api.listen()` which POSTs to the Python backend's `/api/listen` endpoint.
2. **AudioService** (`audio_service.dart`): Uses `record` package to capture mic audio locally for amplitude visualization only (the orb pulses). The actual audio is NOT sent to the server — the server uses its OWN microphone.
3. **WakeWordService.kt**: A placeholder foreground service that shows a notification but does NOT capture audio. Comments explicitly say "server-side wake-word detection."
4. **Server-side**: Python backend on PC runs `wake_word_detector.py` using SpeechRecognition library, listens on PC's microphone.

### Fundamental Problem

The phone and PC use **DIFFERENT microphones**. The Flutter app captures audio locally for visual amplitude display, but the actual STT happens on the PC's mic. This means:

- Wake word only works when near the PC
- Voice input only works when near the PC
- The phone is just a remote UI, not a standalone assistant

---

## 2. Target Architecture

### Voice Pipeline

```
┌─────────────────────────────────────────────────────────────────────┐
│                    NOTHING PHONE (2) — ON DEVICE                    │
│                                                                     │
│  ┌──────────┐   ┌──────────────┐   ┌──────────────┐                │
│  │ Wake Word │──→│ Audio Capture│──→│ Intent Router │                │
│  │ Detector  │   │  (STT)       │   │              │                │
│  │           │   │              │   │ • Local tools │                │
│  │ Porcupine │   │ Google STT / │   │ • AI query   │                │
│  │ or Vosk   │   │ on-device    │   │              │                │
│  │ or PTT    │   │ SpeechRec.   │   │              │                │
│  └──────────┘   └──────────────┘   └──────┬───────┘                │
│                                            │                        │
│       ┌────────────────────────────────────┘                        │
│       │                                                             │
│       ▼                                                             │
│  ┌──────────────┐        ┌──────────────────────────┐              │
│  │ Local Actions │        │ Remote AI Query           │              │
│  │ (flashlight,  │        │ POST /api/chat to PC     │              │
│  │  volume, etc) │        │ backend over WiFi/hotspot │              │
│  └──────────────┘        └───────────┬──────────────┘              │
│                                       │                             │
│  ┌──────────────┐                    │                             │
│  │ On-Device TTS │←───────────────────┘                             │
│  │ (flutter_tts  │                                                  │
│  │  or Edge TTS  │                                                  │
│  │  streaming)   │                                                  │
│  └──────────────┘                                                  │
└─────────────────────────────────────────────────────────────────────┘
```

```mermaid
flowchart TD
    A["User Trigger<br/>(Tap / Wake Word)"] --> B["Mic Acquired<br/>via MicrophoneManager"]
    B --> C["Audio Capture"]
    C --> D{"STT Engine"}
    D -->|On-Device| E["Android SpeechRecognizer"]
    D -->|Server| F["POST /api/listen"]
    E --> G["Recognized Text"]
    F --> G
    G --> H{"Intent Router"}
    H -->|Local Command| I["Local Actions<br/>(flashlight, volume, etc.)"]
    H -->|AI Query| J["POST /api/chat<br/>to PC backend"]
    I --> K["TTS Response"]
    J --> K
    K --> L{"TTS Engine"}
    L -->|On-Device| M["flutter_tts"]
    L -->|Server HD| N["Edge TTS Stream<br/>via just_audio"]
```

---

## 3. Operating Modes

### Mode 1: Manual (Push-to-Talk)

| Property | Value |
|----------|-------|
| **Trigger** | User taps mic button in Flutter UI |
| **Process** | Record audio → on-device SpeechRecognizer OR send to server for STT |
| **Battery** | Minimal — no background mic access |
| **Reliability** | Highest |

> [!TIP]
> **This is the recommended default mode for a personal phone.** It avoids all battery and privacy concerns while still providing the full JARVIS experience.

### Mode 2: Active Assistant

| Property | Value |
|----------|-------|
| **Trigger** | Wake word detection while JARVIS app is in foreground |
| **Process** | Porcupine/Vosk runs wake-word → on detection, start STT → route |
| **Battery** | Moderate — mic active only while app is visible |
| **Audio Focus** | Request `AUDIOFOCUS_GAIN_TRANSIENT` when listening |
| **Lifecycle** | Stop wake-word on `onPause`, restart on `onResume` |

### Mode 3: Background Assistant (Opt-In)

| Property | Value |
|----------|-------|
| **Trigger** | Wake word detection while JARVIS is in background |
| **Process** | Foreground Service (`FOREGROUND_SERVICE_MICROPHONE`) keeps mic alive |
| **Battery** | High — continuous mic capture |

**Requirements:**
- [ ] User must explicitly opt in
- [ ] Foreground notification must be visible (Android requirement)
- [ ] Must handle battery optimization restrictions (Nothing OS may kill background services)
- [ ] Do **NOT** request `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` by default

> [!WARNING]
> **Limitations on Android 14+/16:** Background mic restrictions are strict. The service must be started from a user-visible context. Android may still throttle or kill it.

---

## 4. Wake Word Detection Options

### Option A: Porcupine (Picovoice) — RECOMMENDED

| Attribute | Detail |
|-----------|--------|
| **Flutter package** | `porcupine_flutter` |
| **CPU** | <5% |
| **Battery** | ~2-3% per hour of continuous listening |
| **Accuracy** | >95% for built-in wake words |
| **Pros** | Purpose-built, extremely low CPU, custom wake words, offline, well-tested |
| **Cons** | Free tier limited to 3 wake words, paid for custom; requires API key |

### Option B: Vosk (Offline STT)

| Attribute | Detail |
|-----------|--------|
| **Flutter package** | `vosk_flutter` |
| **CPU** | Moderate |
| **Battery** | ~5-8% per hour |
| **Model size** | 50-200MB |
| **Pros** | Fully open source, offline, supports many languages |
| **Cons** | Higher CPU/memory for continuous listening, not purpose-built for wake word |

### Option C: Android SpeechRecognizer as Wake Word

> [!CAUTION]
> **NOT recommended.** Requires network (Google STT), high latency, battery-heavy, unreliable for continuous listening. Do NOT use for background wake word.

### Option D: Push-to-Talk Only (Safest)

| Attribute | Detail |
|-----------|--------|
| **Battery** | Zero impact |
| **Permissions** | None until user taps |
| **Complexity** | Simplest implementation |
| **Cons** | No hands-free capability |

> [!IMPORTANT]
> **RECOMMENDATION:** Ship Push-to-Talk as the initial implementation, add Porcupine as opt-in later.

---

## 5. Speech Recognition (STT)

### On-Device via Android SpeechRecognizer

```kotlin
// In a new SpeechChannel.kt
val recognizer = SpeechRecognizer.createSpeechRecognizer(context)
// or for on-device: SpeechRecognizer.createOnDeviceSpeechRecognizer(context) (API 31+)
val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
    putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
    putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
    putExtra(RecognizerIntent.EXTRA_LANGUAGE, "en-US")
}
recognizer.setRecognitionListener(object : RecognitionListener { ... })
recognizer.startListening(intent)
```

### Via Server (Current Approach — Fallback)

- POST audio bytes to `/api/chat` or `/api/listen`
- Depends on PC server running and WiFi connectivity
- Keep as fallback when on-device STT is unavailable

---

## 6. Text-to-Speech (TTS)

### Current State

TTS is entirely server-side (Edge TTS on the Python backend). The Flutter `TtsService` is a thin state tracker that marks speaking/idle based on SSE events.

### Recommended Architecture

| Priority | Engine | Details |
|----------|--------|---------|
| **Primary** | On-device `flutter_tts` | Uses Android's built-in TTS engine (Google TTS is pre-installed on Nothing OS). Zero network latency. Supports SSML. |
| **Enhanced** | Stream from server | For higher quality voices (Edge TTS, ElevenLabs), stream audio bytes from the server and play via `just_audio` (already in deps). |
| **Selection** | User setting | Let user choose in Settings: "Device TTS" (fast, offline) vs "Server TTS" (higher quality, needs connection). |

---

## 7. Microphone Management

### Critical Rules

#### 1. Never open two mic sessions simultaneously

The `record` package and Android SpeechRecognizer both claim the mic. Implement a **MicrophoneManager singleton**:

```dart
class MicrophoneManager {
  static final MicrophoneManager _instance = MicrophoneManager._();
  factory MicrophoneManager() => _instance;
  MicrophoneManager._();
  
  MicOwner? _currentOwner;
  
  Future<bool> acquire(MicOwner owner) async { ... }
  Future<void> release(MicOwner owner) async { ... }
}

enum MicOwner { wakeWord, stt, recording, amplitude }
```

#### 2. Handle audio focus properly

Request and abandon audio focus. Listen for focus loss (incoming call, media app).

#### 3. Handle Bluetooth headsets

Use AudioManager to detect and route to Bluetooth SCO when available:

```kotlin
val audioManager = getSystemService(AUDIO_SERVICE) as AudioManager
if (audioManager.isBluetoothScoAvailableOffCall) {
    audioManager.startBluetoothSco()
}
```

#### 4. Handle interruptions

Incoming calls, alarms, other apps claiming mic. Register `AudioManager.OnAudioFocusChangeListener`.

#### 5. Screen-off behavior

| Mode | Screen-Off Behavior |
|------|---------------------|
| Mode 1 (PTT) | Stop everything |
| Mode 2 (Active) | Stop wake word (app goes to background) |
| Mode 3 (Background) | Continue via foreground service, but respect battery |

#### 6. Never silently restart mic

If mic capture stops due to error/interruption, notify the user via UI state change. Don't auto-restart without visual indication.

---

## 8. VoiceInteractionService Investigation

### What It Is

Android's `VoiceInteractionService` allows an app to register as the default digital assistant. When the user long-presses the power button or uses an assistant gesture, the system launches your service.

### Nothing Phone (2) Compatibility

- Nothing OS 4.1 (Android 16) supports the standard `Settings > Apps > Default apps > Digital assistant app` path
- The power button long-press can be remapped to a custom assistant
- Nothing Ear buds may hardcode Google Assistant trigger, bypassing the system role
- Requires: `android.permission.BIND_VOICE_INTERACTION` (system-only), manifest declarations, `VoiceInteractionSessionService`, metadata XML

### Verification via ADB

```bash
adb shell cmd role get-role-holders android.app.role.ASSISTANT
adb shell dumpsys voiceinteraction
```

> [!NOTE]
> **DO NOT implement yet.** `VoiceInteractionService` is complex, requires careful manifest setup, and may conflict with Nothing OS's built-in assistant integration. Investigate later after the basic voice pipeline is stable.

---

## 9. Battery Impact Estimates

| Mode | Estimated Battery Drain | Wake Word Latency | STT Latency |
|------|------------------------|-------------------|-------------|
| Push-to-Talk | <0.5%/hr | N/A (manual) | 500ms–2s |
| Active (Porcupine) | 2–3%/hr | 200–500ms | 500ms–2s |
| Active (Vosk) | 5–8%/hr | 300–800ms | 500ms–2s |
| Background (Porcupine) | 3–5%/hr | 200–500ms | 500ms–2s |
| Background (Vosk) | 7–12%/hr | 300–800ms | 500ms–2s |

> [!NOTE]
> These are estimates. Actual measurement required on Nothing Phone (2) with battery profiling.

---

## 10. Implementation Phases

```mermaid
flowchart LR
    P1["Phase 1<br/>Push-to-Talk MVP<br/>2-3 days"] --> P2["Phase 2<br/>MicrophoneManager<br/>1-2 days"]
    P2 --> P3["Phase 3<br/>Wake Word (Active)<br/>2-3 days"]
    P3 --> P4["Phase 4<br/>Background Wake Word<br/>3-5 days"]
    P4 --> P5["Phase 5<br/>VoiceInteraction<br/>Service (Future)<br/>5+ days"]
```

### Phase 1: Push-to-Talk with On-Device STT (MVP)

- [ ] Add `speech_to_text` Flutter package (uses Android SpeechRecognizer)
- [ ] Replace server `/api/listen` with on-device recognition
- [ ] Send recognized text to server `/api/chat` for AI response
- [ ] Add `flutter_tts` for on-device TTS
- [ ] Keep server TTS as optional "HD voice" mode

**Estimated effort:** 2–3 days

### Phase 2: MicrophoneManager Singleton

- [ ] Implement mic ownership/locking
- [ ] Handle audio focus
- [ ] Handle Bluetooth routing
- [ ] Handle interruptions (calls, alarms)

**Estimated effort:** 1–2 days

### Phase 3: Opt-In Wake Word (Active Mode)

- [ ] Integrate Porcupine or Vosk
- [ ] Only while app is in foreground
- [ ] Battery measurement

**Estimated effort:** 2–3 days

### Phase 4: Background Wake Word (Experimental)

- [ ] Real foreground service with actual mic capture
- [ ] Battery optimization handling
- [ ] User opt-in flow with clear battery impact disclosure

**Estimated effort:** 3–5 days

### Phase 5: VoiceInteractionService (Future)

- [ ] Research and verify on Nothing Phone (2)
- [ ] Implement if viable

**Estimated effort:** 5+ days
