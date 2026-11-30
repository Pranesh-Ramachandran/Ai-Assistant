# NOTHING PHONE (2) — COMPATIBILITY REPORT

> **Project:** JARVIS AI Assistant
> **Target Device:** Nothing Phone (2) (Pong)
> **Report Date:** 2026-11-10
> **Status:** Pre-deployment audit — device not yet connected

---

## 1. Device Specifications

| Spec | Value |
|---|---|
| **Model** | Nothing Phone (2) |
| **Codename** | Pong |
| **SoC** | Qualcomm Snapdragon 8+ Gen 1 (SM8475) |
| **GPU** | Adreno 730 |
| **RAM** | 8 GB / 12 GB variants (exact variant detected via ADB at deploy time) |
| **Battery** | 4700 mAh |
| **OS** | Nothing OS 4.1 (based on Android 16) |
| **Display** | 6.7″ LTPO OLED, 1080×2412, 120 Hz adaptive |
| **Glyph Interface** | 11 LED zones (strips, not matrix) |
| **USB** | USB-C 2.0 (no USB 3.x) |

> [!IMPORTANT]
> **Nothing OS 5.0 (Android 17) will NOT be available for Phone (2).** This device has reached the end of its major OS upgrade lifecycle. Only security patches will be issued going forward. All development should target Android 16 / API 36 as the ceiling.

---

## 2. ADB Detection Status

| Check | Result |
|---|---|
| ADB binary | ✅ Found at `C:\Users\rrspr\AppData\Local\Android\Sdk\platform-tools\adb.exe` |
| ADB daemon | ✅ Started successfully |
| Physical device connected | ❌ **No Android device detected** at audit time |

> [!WARNING]
> Before any on-device testing, the user must either:
> 1. Connect the Nothing Phone (2) via USB cable with **USB Debugging** enabled in Developer Options, or
> 2. Enable **Wireless ADB** on the device and pair from the PC.

### Required ADB Commands (run at deploy time)

```bash
# Detect device
adb devices -l

# Get device model and Android version
adb shell getprop ro.product.model
adb shell getprop ro.build.version.release
adb shell getprop ro.build.version.sdk

# Get RAM
adb shell cat /proc/meminfo | grep MemTotal

# Get ABI (expected: arm64-v8a)
adb shell getprop ro.product.cpu.abi

# Get Nothing OS version
adb shell getprop ro.nothing.version
adb shell getprop ro.nothing.os.version

# Check Glyph debug mode
adb shell settings get global nt_glyph_interface_debug_enable
```

---

## 3. Development Environment

| Component | Version | Status |
|---|---|---|
| **Flutter SDK** | 3.22.2 (channel: `user-branch`, NOT official stable) | ⚠️ **Outdated** — installed at `D:\flutter_windows_3.32.2-stable\flutter`. The directory name says 3.32.2 but `flutter --version` reports 3.22.2. Possible mismatch or manual extraction. Current stable is 3.x.x in late 2026. |
| **Dart SDK** | 3.4.3 | ⚠️ Bundled with Flutter 3.22.2 |
| **Android SDK** | 37.0.0 | ✅ |
| **Android Studio** | 2026.2.1 | ✅ |
| **Gradle** | 8.4 (wrapper), AGP 8.1.0 (app) / 8.3.0 (settings) | ⚠️ **AGP version conflict:** `build.gradle` uses 8.1.0 classpath, `settings.gradle` declares 8.3.0 plugin |
| **Kotlin** | 1.9.22 | ⚠️ Outdated for 2026 |
| **Android Licenses** | Not all accepted | ❌ Run `flutter doctor --android-licenses` |
| **Visual Studio** | Not installed | ❌ Not needed for Android deployment |
| **compileSdk** | 36 | ✅ |
| **minSdk** | 24 (Android 7.0) | ✅ Compatible with Nothing Phone (2) |
| **targetSdk** | `flutter.targetSdkVersion` (dynamic) | ✅ |

---

## 4. Existing Flutter Project Analysis

**Package name:** `com.jarvis.flutter`
**pubspec.yaml SDK constraint:** `>=3.3.0 <4.0.0`

### Dependencies

| Category | Packages |
|---|---|
| **Networking** | `http`, `dio` |
| **Audio** | `record`, `just_audio`, `audio_session` |
| **System** | `permission_handler`, `path_provider`, `url_launcher`, `file_picker` |
| **UI / Animation** | `flutter_animate`, `lottie`, `shimmer`, `flutter_svg`, `google_fonts`, `cupertino_icons`, `flutter_markdown_plus` |
| **State / Data** | `provider`, `shared_preferences`, `intl` |

**dependency_overrides:** `record_platform_interface` pinned to `1.1.0`

### Existing Kotlin Files

| File | Purpose |
|---|---|
| **`MainActivity.kt`** | Registers 4 MethodChannels: `wake_word`, `app_control`, `emergency`, `screen_reader` |
| **`WakeWordService.kt`** | Placeholder foreground service — does **NOT** actually record audio. Comments indicate "server-side wake-word detection". |
| **`ScreenReaderService.kt`** | `AccessibilityService` that scrapes on-screen text content |

### Existing Dart Services

| File | Purpose |
|---|---|
| **`jarvis_api.dart`** | HTTP client to Python backend at port 7890. Default host `192.168.137.1` (physical device via Windows Mobile Hotspot). |
| **`audio_service.dart`** | Local microphone recording via `record` package with amplitude monitoring |
| **`tts_service.dart`** | Thin wrapper — delegates actual TTS synthesis to the server-side backend |
| **`voice_provider.dart`** | State machine (`idle → listening → processing → idle`), delegates STT to server endpoint `/api/listen` |
| **`chat_provider.dart`** | SSE event stream consumer, manages message history and streaming responses |

---

## 5. Architecture Assessment

```mermaid
flowchart LR
    subgraph Phone["Nothing Phone (2)"]
        UI["Flutter UI Shell"]
        MC["MethodChannels"]
        KC["Kotlin Platform Code"]
    end

    subgraph PC["PC Backend"]
        PY["Python Server :7890"]
        LLM["LLM Inference"]
        TTS["TTS Engine"]
        STT["STT Engine"]
    end

    UI -->|"HTTP / SSE"| PY
    UI --> MC --> KC
    PY --> LLM
    PY --> TTS
    PY --> STT
```

### Current: Thin Client Architecture

The Flutter app is essentially a **UI shell** that sends text and voice data to a Python backend server running on the PC. **All** heavyweight processing happens server-side:

- **LLM inference** — the PC runs the language model
- **TTS synthesis** — audio is generated on the server and streamed back
- **Wake-word detection** — `WakeWordService.kt` is a stub; it starts a foreground notification but performs **no audio capture or keyword spotting**

The phone connects to the PC backend over the local network (typically via Windows Mobile Hotspot at `192.168.137.1:7890`).

### Evolution Required for Nothing Phone (2)

For native device integration, the architecture needs to grow a **platform channel layer** that exposes on-device capabilities:

- **Battery status** — read charge level, charging state
- **Flashlight / Torch** — toggle via Camera2 API
- **Volume control** — adjust media / ring / alarm streams
- **Glyph Interface** — control the 11 LED zones via the Nothing Glyph SDK
- **Notifications** — read and interact with system notifications

The PC backend can remain as the AI inference engine, but the app should handle **graceful degradation** when the backend is unreachable.

### Wake-Word Reality Check

> [!NOTE]
> `WakeWordService.kt` is currently a **non-functional stub**. Real on-device wake-word detection would require one of:
> - **Vosk** — open-source, offline speech recognition (large model files ~50 MB)
> - **Porcupine** (Picovoice) — lightweight keyword spotting (~2 MB models, commercial license)
> - **TensorFlow Lite** — custom-trained keyword model
> - **Push-to-talk** — simplest alternative, no always-on microphone needed

---

## 6. Compatibility Risks

| # | Risk | Severity | Mitigation |
|---|---|---|---|
| 1 | Flutter 3.22.2 is outdated; may not support latest Android 16 / SDK 37 features | 🔴 **HIGH** | Upgrade to Flutter stable 3.32+ |
| 2 | AGP version mismatch between `build.gradle` (8.1.0) and `settings.gradle` (8.3.0) | 🟡 **MEDIUM** | Align to AGP 8.3.0+ consistently across both files |
| 3 | Android licenses not accepted | 🟢 **LOW** | Run `flutter doctor --android-licenses` |
| 4 | `record_platform_interface` pinned to 1.1.0 may conflict with newer `record` versions | 🟡 **MEDIUM** | Test unpinning after Flutter upgrade |
| 5 | Nothing OS 4.1 (Android 16) is the final major OS for Phone (2) — no Android 17 | 🟢 **LOW** | Target API 35/36, not 37 |
| 6 | Glyph SDK requires debug mode enabled via ADB (auto-disables after 48 hours) | 🟡 **MEDIUM** | Document re-enable procedure; apply for production API key from Nothing |
| 7 | Server-dependent architecture means no offline AI capability | 🔴 **HIGH** | Implement local fallback or graceful offline mode with clear user messaging |

---

## 7. Pre-Deployment Checklist

- [ ] Connect Nothing Phone (2) via USB with **USB Debugging** enabled
- [ ] Run ADB detection commands to capture exact device specs (model, RAM, ABI, Nothing OS version)
- [ ] Run `flutter doctor --android-licenses` to accept all licenses
- [ ] Consider upgrading Flutter to official stable channel (3.32+)
- [ ] Align Gradle / AGP versions (`build.gradle` and `settings.gradle` both → AGP 8.3.0+)
- [ ] Run `flutter build apk --debug` to verify build succeeds
- [ ] Install debug APK on device and verify basic chat connectivity to PC backend
- [ ] Enable Glyph debug mode:
  ```bash
  adb shell settings put global nt_glyph_interface_debug_enable 1
  ```

> [!CAUTION]
> Glyph debug mode **auto-disables after 48 hours**. You must re-run the ADB command above each time it expires, or obtain a production Glyph API key from Nothing to remove this restriction.

---

*Report generated as part of the JARVIS AI Assistant deployment pipeline.*
