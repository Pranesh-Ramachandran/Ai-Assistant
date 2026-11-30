# DEVICE TEST PLAN — JARVIS × Nothing Phone (2)

## 1. Purpose

This document defines the testing procedure for deploying and validating JARVIS AI Assistant on a **Nothing Phone (2)** (the developer's primary daily phone). All tests prioritize **safety**, **reversibility**, and **non-destructive operations**.

---

## 2. Safety Disclaimer

> [!CAUTION]
> **PRIMARY PHONE SAFETY**
>
> This is the developer's personal daily-driver smartphone. The following must **NEVER** happen during testing:
> - Factory reset or data wipe
> - System partition modification
> - Root access or bootloader unlocking
> - Deletion of personal files, photos, or app data
> - Installation of unsigned/unknown APKs without explicit confirmation
> - Disabling Android security features
> - Automatic sending of SMS/calls
> - Reading private notifications without permission
>
> All testing uses **debug builds** with a separate `com.jarvis.flutter` package.
> Production and development configurations are kept **completely separate**.

---

## 3. Pre-Test Environment Setup

### 3.1 ADB Connection

```bash
# Step 1: Enable Developer Options on Nothing Phone (2)
# Settings > About phone > Tap "Build number" 7 times

# Step 2: Enable USB Debugging
# Settings > System > Developer options > USB debugging ON

# Step 3: Connect USB cable and authorize on phone prompt

# Step 4: Verify connection
adb devices -l
# Expected: <serial>  device  product:Pong  model:A065  device:Pong  transport_id:<n>
```

### 3.2 Device Baseline Capture

> [!IMPORTANT]
> Run this script **BEFORE** making any changes. Save output to `DEVICE_BASELINE.txt`.

```bash
echo "=== JARVIS Device Baseline ===" > DEVICE_BASELINE.txt
echo "Date: $(date)" >> DEVICE_BASELINE.txt
echo "" >> DEVICE_BASELINE.txt

echo "--- Device Identity ---" >> DEVICE_BASELINE.txt
adb shell getprop ro.product.model >> DEVICE_BASELINE.txt
adb shell getprop ro.product.brand >> DEVICE_BASELINE.txt
adb shell getprop ro.product.manufacturer >> DEVICE_BASELINE.txt
adb shell getprop ro.product.device >> DEVICE_BASELINE.txt
adb shell getprop ro.hardware >> DEVICE_BASELINE.txt

echo "" >> DEVICE_BASELINE.txt
echo "--- OS Version ---" >> DEVICE_BASELINE.txt
adb shell getprop ro.build.version.release >> DEVICE_BASELINE.txt
adb shell getprop ro.build.version.sdk >> DEVICE_BASELINE.txt
adb shell getprop ro.build.display.id >> DEVICE_BASELINE.txt
adb shell getprop ro.nothing.version >> DEVICE_BASELINE.txt
adb shell getprop ro.nothing.os.version >> DEVICE_BASELINE.txt

echo "" >> DEVICE_BASELINE.txt
echo "--- Hardware ---" >> DEVICE_BASELINE.txt
adb shell getprop ro.product.cpu.abi >> DEVICE_BASELINE.txt
adb shell cat /proc/meminfo | head -3 >> DEVICE_BASELINE.txt

echo "" >> DEVICE_BASELINE.txt
echo "--- Battery Status ---" >> DEVICE_BASELINE.txt
adb shell dumpsys battery >> DEVICE_BASELINE.txt

echo "" >> DEVICE_BASELINE.txt
echo "--- Installed App Count ---" >> DEVICE_BASELINE.txt
adb shell pm list packages | wc -l >> DEVICE_BASELINE.txt

echo "" >> DEVICE_BASELINE.txt
echo "--- Current Assistant ---" >> DEVICE_BASELINE.txt
adb shell cmd role get-role-holders android.app.role.ASSISTANT >> DEVICE_BASELINE.txt

echo "" >> DEVICE_BASELINE.txt
echo "--- Glyph Debug Status ---" >> DEVICE_BASELINE.txt
adb shell settings get global nt_glyph_interface_debug_enable >> DEVICE_BASELINE.txt
```

### 3.3 Build Environment

- [ ] Verify `flutter doctor` has no blockers for Android target
- [ ] Run `flutter doctor --android-licenses` if needed
- [ ] Verify `flutter build apk --debug` completes successfully

---

## 4. Test Phases

### Phase 0: Build Verification (PC Only — No Device Needed)

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| B-001 | Debug APK builds | `cd jarvis_flutter && flutter build apk --debug` | APK produced at `build/app/outputs/flutter-apk/app-debug.apk` | ☐ |
| B-002 | No build errors | Check build output | Zero errors, warnings OK | ☐ |
| B-003 | APK size reasonable | Check file size | < 100 MB for debug APK | ☐ |

---

### Phase 1: Installation & Basic Launch

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| I-001 | Install debug APK | `flutter install --debug` or `adb install app-debug.apk` | Installs as "JARVIS" with correct icon | ☐ |
| I-002 | App launches | Tap JARVIS icon | App opens to Orb view, no crash | ☐ |
| I-003 | No ANR | Navigate around for 30 seconds | No "App Not Responding" dialog | ☐ |
| I-004 | Permissions not auto-requested | Launch without interacting | No permission dialogs appear at launch (mic should only be requested on tap) | ☐ |
| I-005 | Uninstall clean | `adb uninstall com.jarvis.flutter` | Uninstalls completely, no residual data | ☐ |

---

### Phase 2: Network Connectivity

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| N-001 | Server IP configurable | Open Settings sheet | IP address field editable | ☐ |
| N-002 | Ping server via hotspot | Connect phone to PC hotspot (192.168.137.x), set server IP, save | Green check mark, "Connected" | ☐ |
| N-003 | Ping server via LAN | Connect both to same WiFi router, use PC's LAN IP | Green check mark | ☐ |
| N-004 | Offline graceful | Disconnect WiFi, try to chat | Error message "Server Offline" or "Connection failed", no crash | ☐ |
| N-005 | Reconnection | Reconnect WiFi, tap refresh/save | Connection restores, SSE events resume | ☐ |

---

### Phase 3: Chat & AI (via Server)

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| C-001 | Text message | Type "Hello" and send | AI response appears in chat | ☐ |
| C-002 | Long response | Ask a complex question | Response renders fully, scrolls properly | ☐ |
| C-003 | Markdown rendering | Ask "write a python function" | Code block renders in markdown | ☐ |
| C-004 | Clear conversation | Tap clear button | Messages cleared, orb view returns | ☐ |
| C-005 | Auto-speak toggle | Toggle auto-speak in settings | TTS plays/stops accordingly | ☐ |

---

### Phase 4: Voice (Push-to-Talk)

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| V-001 | Mic permission | Tap mic button for first time | Android permission dialog appears | ☐ |
| V-002 | Permission grant | Grant mic permission | Orb enters listening state | ☐ |
| V-003 | Voice amplitude | Speak while listening | Orb pulses with voice amplitude | ☐ |
| V-004 | Cancel listening | Tap mic again while listening | Returns to idle | ☐ |
| V-005 | Voice to text | Speak "What time is it" | Transcript appears in chat, AI responds | ☐ |
| V-006 | Permission deny | Deny mic permission | Error message, no crash | ☐ |
| V-007 | Bluetooth headset | Connect BT headset, tap mic | Audio captured via headset mic | ☐ |

---

### Phase 5: Native Bridge (After Implementation)

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| D-001 | Device info | Call `getDeviceInfo` | Returns model "A065", manufacturer "Nothing", correct Android version, Nothing OS version | ☐ |
| D-002 | Battery info | Call `getBatteryInfo` | Returns current percentage, charging state, temperature | ☐ |
| D-003 | Memory info | Call `getMemoryInfo` | Returns correct total RAM (8192 or 12288 MB) | ☐ |
| D-004 | Volume control | Set media volume to 50% | Phone volume changes, no crash | ☐ |
| D-005 | Flashlight toggle | Toggle flashlight ON then OFF | LED toggles, returns correct state | ☐ |
| D-006 | Open WiFi settings | Call `openSettings("wifi")` | WiFi settings screen opens | ☐ |
| D-007 | Launch app | Call `launchApp("com.android.chrome")` | Chrome opens | ☐ |
| D-008 | Launch invalid app | Call `launchApp("com.fake.nonexistent")` | Returns `APP_NOT_FOUND` error, no crash | ☐ |

---

### Phase 6: Glyph Integration (After Implementation)

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| G-001 | Enable debug mode | `adb shell settings put global nt_glyph_interface_debug_enable 1` | Returns 0 | ☐ |
| G-002 | Device detection | Call `is22111()` | Returns `true` | ☐ |
| G-003 | Service connection | Initialize `GlyphService` | `onServiceConnection` emits `true` | ☐ |
| G-004 | Listening glyph | Start voice listening | Center dot pulses | ☐ |
| G-005 | Thinking glyph | Send chat message | Strip chase animation plays | ☐ |
| G-006 | Speaking glyph | AI responds with TTS | All strips light up | ☐ |
| G-007 | Idle glyph | Conversation ends | All glyphs turn off | ☐ |
| G-008 | Non-Nothing device | Test on emulator or other device | No crash, glyph silently disabled | ☐ |

---

### Phase 7: Battery & Performance

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| P-001 | Idle battery drain | Install app, leave idle for 1 hour | < 2% battery drain from JARVIS | ☐ |
| P-002 | Active chat battery | 30 minutes of active chatting | < 5% battery drain from JARVIS | ☐ |
| P-003 | Memory usage | Check Android Settings > Apps > JARVIS > Memory | < 200 MB RAM usage | ☐ |
| P-004 | CPU usage (idle) | Profile with Android Studio | < 1% CPU when idle | ☐ |
| P-005 | App startup time | Cold launch timing | < 3 seconds to orb view | ☐ |
| P-006 | Background behavior | Press home, wait 5 minutes | App doesn't restart or drain battery excessively | ☐ |

---

### Phase 8: Safety Verification

| Test ID | Test | Procedure | Expected Result | Status |
|---------|------|-----------|-----------------|--------|
| S-001 | No data access | Check app permissions in Android Settings | Only microphone and internet granted (if user approved) | ☐ |
| S-002 | No unknown services | `adb shell dumpsys activity services com.jarvis.flutter` | Only `WakeWordService` (if started) | ☐ |
| S-003 | Clean uninstall | Uninstall JARVIS | No residual files, services, or permissions | ☐ |
| S-004 | No auto-start | Reboot phone after install | JARVIS does NOT auto-start | ☐ |
| S-005 | No background wake | Without explicit opt-in | No microphone access in background | ☐ |

---

## 5. Performance Metrics Collection

### Battery Measurement Procedure

```bash
# Reset battery stats
adb shell dumpsys batterystats --reset

# Use the app for the test duration (e.g., 1 hour)

# Collect stats
adb shell dumpsys batterystats > battery_report.txt

# Or use Android's built-in battery tracker:
# Settings > Battery > Battery usage > JARVIS
```

### CPU/Memory Profiling

```bash
# Real-time CPU/Memory
adb shell top -n 1 | grep jarvis

# Detailed memory
adb shell dumpsys meminfo com.jarvis.flutter

# Use Android Studio Profiler for detailed analysis
```

### Wake Word Latency Measurement

1. Start timer app on a second device
2. Say wake word
3. Note time until JARVIS responds
4. Repeat 20 times, calculate average and P95

---

## 6. Rollback Procedure

> [!WARNING]
> If anything goes wrong, execute this full rollback sequence immediately.

```bash
# Uninstall JARVIS completely
adb uninstall com.jarvis.flutter

# Verify removal
adb shell pm list packages | grep jarvis
# Should return nothing

# Verify no residual services
adb shell dumpsys activity services com.jarvis.flutter
# Should return nothing

# Verify no residual permissions
adb shell dumpsys package com.jarvis.flutter
# Should return "Unable to find package"

# If Glyph debug was enabled, disable it:
adb shell settings put global nt_glyph_interface_debug_enable 0
```

---

## 7. Recommended First Milestones

### Milestone 1: "Hello Phone" (1–2 days)

**Goal**: Verify the Flutter app builds, installs, connects to the PC server, and exchanges chat messages on the actual Nothing Phone (2).

**Scope**:
1. Fix any build issues (AGP version alignment, license acceptance)
2. Build debug APK
3. Install on Nothing Phone (2) via USB
4. Configure server IP (hotspot or LAN)
5. Send a text message and receive AI response
6. Verify push-to-talk mic works (server-side STT)
7. Capture device baseline (ADB script)

> [!NOTE]
> **What it proves**: End-to-end pipeline works on the actual target hardware.
>
> **What it does NOT do**: No native bridge, no Glyph, no on-device STT, no wake word.

---

### Milestone 2: "Know My Phone" (1 day after Milestone 1)

**Goal**: Implement `DeviceInfoChannel` and `BatteryChannel` so JARVIS can report device information.

**Scope**:
1. Create `DeviceInfoChannel.kt` and `BatteryChannel.kt`
2. Register in `MainActivity.kt`
3. Create Dart `NativeBridge` service
4. Display device info in a new settings panel or via chat ("what phone am I using?")
5. Show battery percentage in the status bar

> [!NOTE]
> **What it proves**: Platform channels work, Kotlin bridge is functional, data flows correctly.

---

### Milestone 3: "Light It Up" (1 day after Milestone 2)

**Goal**: Add `nothing_glyph_interface` and test basic glyph feedback.

**Scope**:
1. Add Flutter package
2. Enable Glyph debug mode via ADB
3. Flash all glyphs when AI responds
4. Pulse center dot when listening

> [!NOTE]
> **What it proves**: Glyph SDK works on this specific device + OS version.

---

### Timeline Summary

```mermaid
flowchart LR
    M1["Milestone 1\nHello Phone\n1-2 days"] --> M2["Milestone 2\nKnow My Phone\n+1 day"] --> M3["Milestone 3\nLight It Up\n+1 day"]
    style M1 fill:#2d6a4f,color:#fff
    style M2 fill:#40916c,color:#fff
    style M3 fill:#52b788,color:#fff
```

| Milestone | Cumulative Time | Tests Covered |
|-----------|----------------|---------------|
| **Milestone 1** — Hello Phone | 1–2 days | B-001 → B-003, I-001 → I-005, N-001 → N-005, C-001 → C-005, V-001 → V-007 |
| **Milestone 2** — Know My Phone | 3 days | D-001 → D-008 |
| **Milestone 3** — Light It Up | 4–5 days | G-001 → G-008 |
