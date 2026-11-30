# ANDROID NATIVE BRIDGE — SPECIFICATION

> [!NOTE]
> This document specifies the Kotlin-to-Flutter native bridge architecture for JARVIS running on Nothing Phone (2). It defines new Platform Channel capabilities, error handling contracts, file structure, and implementation phases.

---

## 1. Overview

The native bridge connects Flutter (Dart) to Android-native Kotlin code via **Flutter Platform Channels** (`MethodChannel` / `EventChannel`). The existing project already registers four channels:

| Channel | Purpose |
|---------|---------|
| `com.jarvis.flutter/wake_word` | Wake word service start / stop / status / overlay permissions |
| `com.jarvis.flutter/app_control` | Open apps, URLs, set alarms |
| `com.jarvis.flutter/emergency` | Lock task, lock device |
| `com.jarvis.flutter/screen_reader` | Accessibility service screen-text scraping |

This spec defines **five new channels** and a supporting utility layer to extend JARVIS with device introspection, system control, permission management, and microphone state queries.

---

## 2. Design Principles

| # | Principle | Detail |
|---|-----------|--------|
| 1 | **Typed interfaces** | All calls return structured `Map` responses with `success`, `error`, and `data` fields. |
| 2 | **No arbitrary shell execution** | No `Runtime.exec()` or direct shell commands — ever. |
| 3 | **No privileged APIs** | No root, no `DeviceAdmin`. Remove existing `DevicePolicyManager.lockNow()` usage. |
| 4 | **Permission-first** | Check and request permissions before each operation. |
| 5 | **Structured errors** | All errors return error codes and human-readable messages (see §4). |
| 6 | **Fail-safe** | All operations catch exceptions and return error responses — never crash. |

---

## 3. Channel Architecture

### 3.1 `com.jarvis.flutter/device_info`

> Static device & resource queries — no special permissions required.

| Method | Arguments | Return | Description |
|--------|-----------|--------|-------------|
| `getDeviceInfo` | _none_ | `{success: true, data: {model, manufacturer, brand, device, sdk_version, android_version, nothing_os_version, board, hardware, abi, display, fingerprint}}` | Returns comprehensive device info using `Build.*` fields. For Nothing OS version, try `SystemProperties.get("ro.nothing.version")` falling back to `ro.nothing.os.version`. |
| `getMemoryInfo` | _none_ | `{success: true, data: {total_ram_mb, available_ram_mb, low_memory, threshold_mb}}` | Uses `ActivityManager.MemoryInfo`. |
| `getStorageInfo` | _none_ | `{success: true, data: {total_gb, available_gb, used_gb}}` | Uses `StatFs` on `Environment.getDataDirectory()`. |

#### Implementation Notes

- `nothing_os_version` may be `null` on non-Nothing devices — return `null`, not an error.
- RAM values in **megabytes** (integer), storage values in **gigabytes** (double, 2 decimal places).

---

### 3.2 `com.jarvis.flutter/battery`

> Battery state queries and live streaming via `EventChannel`.

#### MethodChannel Methods

| Method | Arguments | Return | Description |
|--------|-----------|--------|-------------|
| `getBatteryInfo` | _none_ | `{success: true, data: {level, scale, percentage, is_charging, charge_type, temperature, voltage, health}}` | Register `BatteryManager` sticky intent to read battery stats. |
| `streamBatteryUpdates` | `{interval_ms: int}` | Sets up EventChannel streaming | Activates the `EventChannel` at `com.jarvis.flutter/battery_stream`. |

#### `getBatteryInfo` Data Fields

| Field | Type | Source |
|-------|------|--------|
| `level` | `int` | `BatteryManager.EXTRA_LEVEL` |
| `scale` | `int` | `BatteryManager.EXTRA_SCALE` |
| `percentage` | `int` | `(level * 100) / scale` |
| `is_charging` | `bool` | `EXTRA_STATUS == BATTERY_STATUS_CHARGING \|\| BATTERY_STATUS_FULL` |
| `charge_type` | `string` | One of: `"usb"`, `"ac"`, `"wireless"`, `"none"` — from `EXTRA_PLUGGED` |
| `temperature` | `double` | `EXTRA_TEMPERATURE / 10.0` (tenths of °C → °C) |
| `voltage` | `double` | `EXTRA_VOLTAGE / 1000.0` (mV → V) |
| `health` | `string` | Mapped from `EXTRA_HEALTH`: `"good"`, `"overheat"`, `"dead"`, `"over_voltage"`, `"cold"`, `"unknown"` |

#### EventChannel: `com.jarvis.flutter/battery_stream`

- Backed by a `BroadcastReceiver` registered for `Intent.ACTION_BATTERY_CHANGED`.
- Emits the same data shape as `getBatteryInfo.data` on each change.
- Respects `interval_ms` as a **minimum debounce interval** between emissions.

---

### 3.3 `com.jarvis.flutter/system_control`

> Volume, flashlight, settings navigation, and app launch.

| Method | Arguments | Return | Description |
|--------|-----------|--------|-------------|
| `setMediaVolume` | `{volume: int, max: int?}` | `{success: true, data: {volume: int, max_volume: int}}` | Uses `AudioManager.setStreamVolume(STREAM_MUSIC)`. Clamp to `0..getStreamMaxVolume`. If `max` is provided, scale proportionally. |
| `getMediaVolume` | _none_ | `{success: true, data: {volume: int, max_volume: int}}` | `AudioManager.getStreamVolume(STREAM_MUSIC)` |
| `toggleFlashlight` | `{on: bool}` | `{success: true, data: {flashlight_on: bool}}` | Uses `CameraManager.setTorchMode(cameraId, on)`. Requires camera permission check. Handle `CameraAccessException`. |
| `getFlashlightState` | _none_ | `{success: true, data: {available: bool, on: bool}}` | Register `TorchCallback` to track state. |
| `openSettings` | `{screen: string}` | `{success: true}` | Maps screen names to `Settings.ACTION_*` constants (see table below). Launch via `startActivity(Intent(action))`. |
| `launchApp` | `{package_name: string}` | `{success: true}` or error | Uses `packageManager.getLaunchIntentForPackage`. |

#### Supported Settings Screens

| `screen` value | Android Constant |
|----------------|------------------|
| `"wifi"` | `Settings.ACTION_WIFI_SETTINGS` |
| `"bluetooth"` | `Settings.ACTION_BLUETOOTH_SETTINGS` |
| `"display"` | `Settings.ACTION_DISPLAY_SETTINGS` |
| `"sound"` | `Settings.ACTION_SOUND_SETTINGS` |
| `"battery"` | `Settings.ACTION_BATTERY_SAVER_SETTINGS` |
| `"apps"` | `Settings.ACTION_APPLICATION_SETTINGS` |
| `"notifications"` | `Settings.ACTION_APP_NOTIFICATION_SETTINGS` |
| `"accessibility"` | `Settings.ACTION_ACCESSIBILITY_SETTINGS` |
| `"location"` | `Settings.ACTION_LOCATION_SOURCE_SETTINGS` |
| `"security"` | `Settings.ACTION_SECURITY_SETTINGS` |
| `"date_time"` | `Settings.ACTION_DATE_SETTINGS` |
| `"developer"` | `Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS` |
| `"nfc"` | `Settings.ACTION_NFC_SETTINGS` |
| `"airplane_mode"` | `Settings.ACTION_AIRPLANE_MODE_SETTINGS` |

> [!IMPORTANT]
> `launchApp` duplicates functionality in the existing `app_control` channel. During Phase 4 refactoring, consolidate into this channel and deprecate `app_control.openApp`.

---

### 3.4 `com.jarvis.flutter/permissions`

> Unified permission checking and requesting.

| Method | Arguments | Return | Description |
|--------|-----------|--------|-------------|
| `checkPermission` | `{permission: string}` | `{granted: bool, permanently_denied: bool}` | Check via `ContextCompat.checkSelfPermission`. Detect permanent denial via `shouldShowRequestPermissionRationale`. |
| `requestPermission` | `{permission: string}` | `{granted: bool}` | Request via `ActivityCompat.requestPermissions`. Use activity result callback. |
| `checkMultiple` | `{permissions: [string]}` | `{results: {permission: granted_bool}}` | Batch check — returns a map of permission string → boolean. |
| `openAppSettings` | _none_ | `{success: true}` | Opens `Settings.ACTION_APPLICATION_DETAILS_SETTINGS` for this package's URI. |

#### Implementation Notes

- `permanently_denied` is `true` when permission is not granted **and** `shouldShowRequestPermissionRationale` returns `false` (user selected "Don't ask again").
- `requestPermission` must be called from an `Activity` context — use `registrar.activity()`.

---

### 3.5 `com.jarvis.flutter/microphone`

> Microphone and audio device introspection.

| Method | Arguments | Return | Description |
|--------|-----------|--------|-------------|
| `getMicrophoneState` | _none_ | `{available: bool, permission_granted: bool, in_use: bool, audio_source_available: bool}` | Check mic availability via `PackageManager.hasSystemFeature(FEATURE_MICROPHONE)`, permission status, and `AudioManager` mode. |
| `getAudioDevices` | `{type: "input"\|"output"\|"all"}` | `{devices: [{id, name, type, is_bluetooth}]}` | Uses `AudioManager.getDevices(GET_DEVICES_INPUTS/OUTPUTS)`. Lists connected microphones including Bluetooth headsets. |
| `getAudioFocusState` | _none_ | `{has_focus: bool, focus_type: string}` | Report current audio focus state. |

#### Audio Device Object Shape

```json
{
  "id": 4,
  "name": "Built-in Microphone",
  "type": "builtin_mic",
  "is_bluetooth": false
}
```

---

## 4. Error Response Schema

All channel methods **must** return responses conforming to one of these two shapes:

### Success Response

```kotlin
fun successResponse(data: Map<String, Any?>? = null): Map<String, Any?> {
    return mapOf(
        "success" to true,
        "data" to data
    )
}
```

### Error Response

```kotlin
fun errorResponse(code: String, message: String, details: Any? = null): Map<String, Any?> {
    return mapOf(
        "success" to false,
        "error" to mapOf(
            "code" to code,
            "message" to message,
            "details" to details
        )
    )
}
```

### Standard Error Codes

| Code | Meaning |
|------|---------|
| `PERMISSION_DENIED` | Required permission not granted |
| `NOT_AVAILABLE` | Hardware feature not available on this device |
| `INVALID_ARGUMENT` | Bad or missing input parameter |
| `OPERATION_FAILED` | Operation threw an exception (include exception message in `details`) |
| `APP_NOT_FOUND` | Requested package is not installed |

> [!WARNING]
> Never throw unhandled exceptions from a channel handler. Every `onMethodCall` body must be wrapped in `try/catch` with an `errorResponse` fallback. Uncaught exceptions kill the method channel silently on the Dart side.

---

## 5. Kotlin File Structure

```
android/app/src/main/kotlin/com/jarvis/flutter/
├── MainActivity.kt                ← EXISTING — add new channel registrations
├── WakeWordService.kt             ← EXISTING — keep as-is
├── ScreenReaderService.kt         ← EXISTING — keep as-is
├── channels/
│   ├── DeviceInfoChannel.kt       ← NEW
│   ├── BatteryChannel.kt          ← NEW
│   ├── SystemControlChannel.kt    ← NEW
│   ├── PermissionsChannel.kt      ← NEW
│   └── MicrophoneChannel.kt       ← NEW
└── util/
    └── ChannelResponse.kt         ← NEW — shared error/success response builders
```

### Channel Registration Pattern

Each channel class should follow this pattern:

```kotlin
class DeviceInfoChannel(
    private val context: Context,
    private val messenger: BinaryMessenger
) {
    private val channel = MethodChannel(messenger, "com.jarvis.flutter/device_info")

    fun register() {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getDeviceInfo" -> result.success(getDeviceInfo())
                    "getMemoryInfo" -> result.success(getMemoryInfo())
                    "getStorageInfo" -> result.success(getStorageInfo())
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.success(ChannelResponse.error(
                    "OPERATION_FAILED", e.message ?: "Unknown error"
                ))
            }
        }
    }

    fun unregister() {
        channel.setMethodCallHandler(null)
    }
    // ...
}
```

### `MainActivity.kt` Registration

```kotlin
override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    val messenger = flutterEngine.dartExecutor.binaryMessenger

    // Existing channels...

    // New channels
    DeviceInfoChannel(this, messenger).register()
    BatteryChannel(this, messenger).register()
    SystemControlChannel(this, messenger).register()
    PermissionsChannel(this, messenger).register()
    MicrophoneChannel(this, messenger).register()
}
```

---

## 6. Dart Service Layer

```
lib/services/
├── native_bridge.dart             ← NEW — unified Dart API wrapping all channels
└── models/
    ├── device_info.dart           ← NEW — typed DeviceInfo model
    ├── battery_info.dart          ← NEW — typed BatteryInfo model
    └── audio_device.dart          ← NEW — typed AudioDevice model
```

### `NativeBridge` Class Interface

```dart
class NativeBridge {
  static const _deviceInfo   = MethodChannel('com.jarvis.flutter/device_info');
  static const _battery      = MethodChannel('com.jarvis.flutter/battery');
  static const _systemControl = MethodChannel('com.jarvis.flutter/system_control');
  static const _permissions  = MethodChannel('com.jarvis.flutter/permissions');
  static const _microphone   = MethodChannel('com.jarvis.flutter/microphone');

  // ── Device Info ──
  Future<DeviceInfo> getDeviceInfo() async { ... }
  Future<MemoryInfo> getMemoryInfo() async { ... }
  Future<StorageInfo> getStorageInfo() async { ... }

  // ── Battery ──
  Future<BatteryInfo> getBatteryInfo() async { ... }
  Stream<BatteryInfo> batteryStream({int intervalMs = 5000}) { ... }

  // ── System Control ──
  Future<VolumeState> getMediaVolume() async { ... }
  Future<VolumeState> setMediaVolume(int volume) async { ... }
  Future<bool> toggleFlashlight(bool on) async { ... }
  Future<FlashlightState> getFlashlightState() async { ... }
  Future<void> openSettings(String screen) async { ... }
  Future<void> launchApp(String packageName) async { ... }

  // ── Permissions ──
  Future<PermissionStatus> checkPermission(String permission) async { ... }
  Future<bool> requestPermission(String permission) async { ... }
  Future<Map<String, bool>> checkMultiple(List<String> permissions) async { ... }
  Future<void> openAppSettings() async { ... }

  // ── Microphone ──
  Future<MicrophoneState> getMicrophoneState() async { ... }
  Future<List<AudioDevice>> getAudioDevices({String type = 'all'}) async { ... }
  Future<AudioFocusState> getAudioFocusState() async { ... }
}
```

> [!TIP]
> All `NativeBridge` methods should parse the raw `Map` response from the platform channel, check the `success` field, and either return a typed model or throw a `NativeBridgeException` with the error code and message.

---

## 7. Security Constraints

- [ ] **NEVER** use `Runtime.exec()` or `ProcessBuilder` for shell commands
- [ ] **NEVER** use `DevicePolicyManager` (requires Device Admin enrollment — intrusive for personal phone)
- [ ] **NEVER** read contacts, SMS, call logs, or notifications without explicit per-operation permission request **AND** user confirmation in the UI
- [ ] **NEVER** auto-grant permissions — always go through the Android permission dialog
- [ ] All channels **must** wrap operations in `try/catch` and return structured errors
- [ ] Debug builds only during development — no production signing until security review

> [!CAUTION]
> The existing `EMERGENCY_CHANNEL` uses `DevicePolicyManager.lockNow()`, which requires Device Admin enrollment. This **must** be removed. See §8 for refactoring guidance.

---

## 8. Existing Code to Refactor

### `EMERGENCY_CHANNEL` — `lockDevice` Method

**Current behavior:**
1. Attempts `DevicePolicyManager.lockNow()` — requires Device Admin enrollment
2. Falls back to launching Home intent (does not actually lock the device)

**Problems:**
- Device Admin enrollment is intrusive for a personal phone
- The fallback behavior is misleading — it claims to lock but doesn't
- `startLockTask` / `stopLockTask` pin the app in kiosk mode — aggressive for personal use

**Recommendation:**

| Action | Method | Decision |
|--------|--------|----------|
| 🔴 Remove | `lockDevice` | Remove entirely. `DevicePolicyManager` is not appropriate for a personal assistant app. |
| 🟡 Review | `startLockTask` / `stopLockTask` | Flag for review — kiosk-mode pinning is aggressive. Consider removing unless a clear use case is validated. |
| 🟢 Keep | Emergency channel structure | The channel itself can remain for future safe emergency features (e.g., sending emergency SMS with user confirmation). |

---

## 9. AndroidManifest Additions

Add the following to `AndroidManifest.xml`:

```xml
<!-- ── Flashlight control ── -->
<uses-permission android:name="android.permission.CAMERA" />
<uses-feature android:name="android.hardware.camera.flash" android:required="false" />

<!-- ── Nothing Glyph SDK (future integration) ── -->
<uses-permission android:name="com.nothing.ketchum.permission.ENABLE" />
<meta-data
    android:name="NothingKey"
    android:value="test" />
```

> [!NOTE]
> The `android.hardware.camera.flash` feature is declared with `required="false"` so the app remains installable on devices without a flash. The `toggleFlashlight` method should check `hasSystemFeature` and return a `NOT_AVAILABLE` error if the flash is absent.

---

## 10. Implementation Priority

```mermaid
flowchart LR
    P1["Phase 1\nSafe MVP"]
    P2["Phase 2\nSystem Control"]
    P3["Phase 3\nAudio"]
    P4["Phase 4\nRefactor"]

    P1 --> P2 --> P3 --> P4

    P1_items["DeviceInfoChannel\nBatteryChannel\nPermissionsChannel\nChannelResponse util"]
    P2_items["SystemControlChannel\nVolume + Flashlight\nopenSettings"]
    P3_items["MicrophoneChannel\nAudio device enumeration\nAudio focus state"]
    P4_items["Consolidate app_control\ninto system_control\nReview/remove emergency\nchannel methods"]

    P1 --- P1_items
    P2 --- P2_items
    P3 --- P3_items
    P4 --- P4_items
```

| Phase | Scope | Risk | Dependencies |
|-------|-------|------|--------------|
| **Phase 1 — Safe MVP** | `DeviceInfoChannel` + `BatteryChannel` + `PermissionsChannel` + `ChannelResponse` util | 🟢 Low | None — uses only `Build.*`, `ActivityManager`, `BatteryManager`, standard permissions API |
| **Phase 2 — System Control** | `SystemControlChannel` (volume, flashlight, settings navigation) | 🟡 Medium | Camera permission for flashlight |
| **Phase 3 — Audio** | `MicrophoneChannel` + audio device enumeration | 🟡 Medium | Microphone permission; Bluetooth audio device access |
| **Phase 4 — Refactor** | Consolidate `app_control` → `system_control`; review/remove emergency channel | 🟡 Medium | Requires coordinated Dart + Kotlin changes; UI updates for removed features |

---

## Appendix A: Channel Quick Reference

| Channel | Methods | Phase |
|---------|---------|-------|
| `com.jarvis.flutter/device_info` | `getDeviceInfo`, `getMemoryInfo`, `getStorageInfo` | 1 |
| `com.jarvis.flutter/battery` | `getBatteryInfo`, `streamBatteryUpdates` | 1 |
| `com.jarvis.flutter/battery_stream` | _(EventChannel — streaming)_ | 1 |
| `com.jarvis.flutter/permissions` | `checkPermission`, `requestPermission`, `checkMultiple`, `openAppSettings` | 1 |
| `com.jarvis.flutter/system_control` | `setMediaVolume`, `getMediaVolume`, `toggleFlashlight`, `getFlashlightState`, `openSettings`, `launchApp` | 2 |
| `com.jarvis.flutter/microphone` | `getMicrophoneState`, `getAudioDevices`, `getAudioFocusState` | 3 |
