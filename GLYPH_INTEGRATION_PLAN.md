# GLYPH INTEGRATION PLAN — JARVIS × Nothing Phone (2)

## 1. Nothing Glyph Interface Overview

### Hardware: Nothing Phone (2) Glyph Layout
The Nothing Phone (2) has **11 independent LED zones** arranged on the back panel in a distinctive pattern:
- **5 main strips** (labeled A1-A5 or similar in the SDK)
- **Center dot** (camera surround)
- **Diagonal bar**
- **Bottom USB indicator**
- **Battery fill indicators** (lower strip segments)

This is a **strip-based Glyph Interface**, NOT the newer Glyph Matrix (dot-matrix) found on Phone (3) and later models. The Phone (2) supports the original Glyph Developer Kit, not the GlyphMatrix SDK.

### Software Requirements
- **Nothing OS**: Must be Nothing OS with Glyph SDK support. Nothing OS 4.1 (Android 16) on Phone (2) should support this.
- **System Proxy Service**: The SDK communicates via `com.nothing.ketchum` (the system's Glyph proxy service). This must be present on the device.
- **Debug Mode**: For development, Glyph debug mode must be enabled via ADB:
  ```bash
  adb shell settings put global nt_glyph_interface_debug_enable 1
  ```

> [!WARNING]
> Debug mode **auto-disables after 48 hours** for security. Must re-enable for continued testing.

- **Production API Key**: For production release, request an API key from Nothing's Developer Programme. During development, use the value `"test"`.

---

## 2. SDK Integration Options

### Option A: Native Kotlin (GlyphSDK.aar) — RECOMMENDED for reliability
1. Download `GlyphSDK.aar` from Nothing's GitHub: https://github.com/Nothing-Developer-Programme/Glyph-Developer-Kit
2. Place in `android/app/libs/GlyphSDK.aar`
3. Add dependency in `build.gradle`:
   ```gradle
   dependencies {
       implementation files('libs/GlyphSDK.aar')
   }
   ```
4. Expose to Flutter via a new MethodChannel `com.jarvis.flutter/glyph`

### Option B: Flutter Package (`nothing_glyph_interface`) — CONVENIENT but less control
- Available on pub.dev: `nothing_glyph_interface`
- Wraps the native SDK
- API: `NothingGlyphInterface()` with methods like `is22111()` (check if Phone 2), `onServiceConnection` stream, `getPeriod()`, `getCycles()`, `getInterval()`
- Alternative: `flutter_glyph_kit` with hardware-mapped classes like `Phone2Glyph` and explicit LED enums

### Recommendation

> [!TIP]
> Use **Option B (Flutter package)** for faster iteration during development. If the package proves unreliable or limited, fall back to Option A with a dedicated Kotlin channel.

---

## 3. AndroidManifest Configuration

Add to `android/app/src/main/AndroidManifest.xml` inside `<application>`:
```xml
<!-- Nothing Glyph SDK permission -->
<uses-permission android:name="com.nothing.ketchum.permission.ENABLE" />

<!-- API Key (use "test" for debug, real key for production) -->
<meta-data
    android:name="NothingKey"
    android:value="test" />
```

---

## 4. JARVIS Glyph Mappings

### Proposed LED Patterns for JARVIS States

| JARVIS State | Glyph Pattern | Description |
|:------------|:-------------|:------------|
| **Listening** | Center dot ON, slow pulse (1Hz breathe) | Indicates JARVIS is listening for voice input. Subtle, non-distracting. |
| **Thinking** | Sequential strip chase (A1→A2→A3→A4→A5), 200ms per step, looping | Indicates AI is processing. Gives visual feedback that something is happening. |
| **Speaking** | All strips ON at medium brightness, subtle amplitude modulation | Indicates JARVIS is speaking. Brightness could pulse with TTS volume level. |
| **Notification** | Quick double-flash of all strips (100ms on, 100ms off, 100ms on) | Acknowledgement flash when JARVIS receives a notification or completes a task. |
| **Task Complete** | Full strips sweep from bottom to top, hold 500ms, fade out | Satisfying completion animation. |
| **Timer Progress** | Bottom strip fills progressively (segment by segment) | Timer visualization using battery-style fill. At completion, flash. |
| **Error** | Red-ish rapid flash of center dot (3 pulses) | If LEDs support intensity/color variation; otherwise single quick pulse. |
| **Idle** | All OFF | Preserve battery. No glyph activity when JARVIS is idle. |

### Important Notes on LED Capabilities

> [!IMPORTANT]
> - Phone (2) glyphs are **single-color white LEDs** — no RGB color control
> - Brightness can be varied (0-255 range in SDK)
> - Animation is achieved by toggling zones on/off with timing
> - The SDK supports `period`, `cycles`, and `interval` parameters for built-in animation patterns
> - For custom animations, you must build frame-by-frame sequences using the SDK's builder

---

## 5. Dart Service Layer

```dart
// lib/services/glyph_service.dart

import 'package:nothing_glyph_interface/nothing_glyph_interface.dart';

enum JarvisGlyphState { idle, listening, thinking, speaking, notification, taskComplete, timer, error }

class GlyphService {
  final NothingGlyphInterface _glyph = NothingGlyphInterface();
  bool _isConnected = false;
  bool _isSupported = false;
  JarvisGlyphState _currentState = JarvisGlyphState.idle;
  
  Future<void> init() async {
    // Check device compatibility
    _isSupported = await _glyph.is22111(); // Phone (2) identifier
    if (!_isSupported) {
      print('[Glyph] Not a Nothing Phone (2) — Glyph disabled');
      return;
    }
    
    // Listen for service connection
    _glyph.onServiceConnection.listen((connected) {
      _isConnected = connected;
      print('[Glyph] Service ${connected ? "connected" : "disconnected"}');
    });
  }
  
  bool get isAvailable => _isSupported && _isConnected;
  
  Future<void> setState(JarvisGlyphState state) async {
    if (!isAvailable) return;
    if (state == _currentState) return;
    _currentState = state;
    
    switch (state) {
      case JarvisGlyphState.idle:
        await _clearAll();
      case JarvisGlyphState.listening:
        await _pulseCenter();
      case JarvisGlyphState.thinking:
        await _chaseStrips();
      case JarvisGlyphState.speaking:
        await _allOn(brightness: 150);
      case JarvisGlyphState.notification:
        await _doubleFlash();
      case JarvisGlyphState.taskComplete:
        await _sweepUp();
      case JarvisGlyphState.timer:
        // Timer progress handled separately
        break;
      case JarvisGlyphState.error:
        await _errorPulse();
    }
  }
  
  Future<void> setTimerProgress(double progress) async {
    if (!isAvailable) return;
    // Map progress (0.0 - 1.0) to bottom strip segments
    // Implementation depends on SDK builder API
  }
  
  Future<void> _clearAll() async { /* turn off all zones */ }
  Future<void> _pulseCenter() async { /* breathe animation on center dot */ }
  Future<void> _chaseStrips() async { /* sequential strip chase */ }
  Future<void> _allOn({int brightness = 200}) async { /* all zones at brightness */ }
  Future<void> _doubleFlash() async { /* quick double flash */ }
  Future<void> _sweepUp() async { /* bottom-to-top sweep */ }
  Future<void> _errorPulse() async { /* rapid triple pulse */ }
  
  void dispose() {
    _clearAll();
  }
}
```

---

## 6. Integration Points with JARVIS

The GlyphService should be driven by the existing state providers:

```dart
// In ChatProvider or a dedicated JarvisStateProvider:
void _updateGlyphState() {
  if (_voiceState == VoiceState.listening) {
    _glyphService.setState(JarvisGlyphState.listening);
  } else if (_chatStatus == ChatStatus.loading) {
    _glyphService.setState(JarvisGlyphState.thinking);
  } else if (_ttsState == TtsState.speaking) {
    _glyphService.setState(JarvisGlyphState.speaking);
  } else {
    _glyphService.setState(JarvisGlyphState.idle);
  }
}
```

---

## 7. Graceful Degradation

> [!NOTE]
> The Glyph integration must **never** crash the app. All failure modes degrade silently.

- If the device is NOT a Nothing Phone: `is22111()` returns false → GlyphService becomes a no-op
- If the Glyph system service is not available: `onServiceConnection` emits false → all glyph calls silently do nothing
- If debug mode is disabled: SDK calls will fail → catch exceptions, log warning, continue without glyphs
- **Never crash the app because of Glyph SDK errors**

---

## 8. Battery Considerations

- Glyph LEDs consume relatively little power (they're LEDs, not OLED sub-pixels)
- However, continuous animation loops (thinking, timer) should have reasonable timeouts:
  - **Thinking**: timeout after 30 seconds → fall back to idle
  - **Timer**: only update every 1 second, not continuously
  - **Listening**: stop pulsing after 15 seconds if no voice detected
- All animations should clear to idle when the app goes to background

---

## 9. Testing Plan

- [ ] **Prerequisite**: Enable Glyph debug mode via ADB
- [ ] **Device detection**: Verify `is22111()` returns true
- [ ] **Service connection**: Verify `onServiceConnection` emits `true`
- [ ] **Each animation**: Test each JARVIS state pattern individually
- [ ] **Transitions**: Test rapid state changes (listening → thinking → speaking → idle)
- [ ] **Degradation**: Test on a non-Nothing device, verify no crashes
- [ ] **Battery**: Measure battery drain during 1-hour Glyph activity vs no Glyph

---

## 10. Risks and Mitigations

| Risk | Severity | Mitigation |
|------|----------|------------|
| Glyph debug mode expires every 48h | MEDIUM | Document re-enable; apply for production key |
| `nothing_glyph_interface` Flutter package may be unmaintained | MEDIUM | Have native AAR fallback ready |
| Phone (2) Glyph SDK may differ from Phone (1) or Phone (3) SDK | LOW | Use `is22111()` to confirm model before operations |
| Custom animations may have timing limitations | LOW | Test and adjust animation parameters on actual hardware |
| Nothing OS update could change Glyph service behavior | LOW | Pin SDK version; test after each OS update |
| Flutter package compatibility with Dart 3.4.3 | LOW | Check pub.dev for version constraints |

---

## 11. Implementation Priority

> [!CAUTION]
> This is a **non-critical enhancement**. Implement AFTER the core voice pipeline and native bridge are working.

1. Add `nothing_glyph_interface` to `pubspec.yaml`
2. Create `GlyphService` singleton
3. Wire into state providers
4. Test on device with debug mode enabled
5. Apply for production API key when ready for release

**Estimated effort**: 2-3 days for basic integration, 1-2 more days for polish and animation tuning.
