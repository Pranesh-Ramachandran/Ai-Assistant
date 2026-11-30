import 'package:flutter/services.dart';
import '../models/device_info.dart';
import '../models/battery_info.dart';

/// Typed Flutter-to-Android Platform Channel Bridge for JARVIS.
///
/// Communicates with Kotlin handlers registered in MainActivity.kt.
class NativeBridge {
  static final NativeBridge _instance = NativeBridge._internal();
  factory NativeBridge() => _instance;
  NativeBridge._internal();

  static const _deviceChannel = MethodChannel('com.jarvis.flutter/device_info');
  static const _batteryChannel = MethodChannel('com.jarvis.flutter/battery');
  static const _systemControlChannel = MethodChannel('com.jarvis.flutter/system_control');
  static const _permissionsChannel = MethodChannel('com.jarvis.flutter/permissions');

  // ── Device Info ─────────────────────────────────────────────────────────────

  /// Query detailed hardware, CPU, and Nothing OS build info.
  Future<DeviceInfo?> getDeviceInfo() async {
    try {
      final res = await _deviceChannel.invokeMapMethod<String, dynamic>('getDeviceInfo');
      if (res != null && res['success'] == true && res['data'] is Map) {
        return DeviceInfo.fromMap(Map<String, dynamic>.from(res['data'] as Map));
      }
    } catch (_) {}
    return null;
  }

  /// Query current RAM utilization.
  Future<MemoryInfo?> getMemoryInfo() async {
    try {
      final res = await _deviceChannel.invokeMapMethod<String, dynamic>('getMemoryInfo');
      if (res != null && res['success'] == true && res['data'] is Map) {
        return MemoryInfo.fromMap(Map<String, dynamic>.from(res['data'] as Map));
      }
    } catch (_) {}
    return null;
  }

  /// Query internal storage allocation.
  Future<StorageInfo?> getStorageInfo() async {
    try {
      final res = await _deviceChannel.invokeMapMethod<String, dynamic>('getStorageInfo');
      if (res != null && res['success'] == true && res['data'] is Map) {
        return StorageInfo.fromMap(Map<String, dynamic>.from(res['data'] as Map));
      }
    } catch (_) {}
    return null;
  }

  // ── Battery ─────────────────────────────────────────────────────────────────

  /// Read current battery percentage, temperature, and charging state.
  Future<BatteryInfo?> getBatteryInfo() async {
    try {
      final res = await _batteryChannel.invokeMapMethod<String, dynamic>('getBatteryInfo');
      if (res != null && res['success'] == true && res['data'] is Map) {
        return BatteryInfo.fromMap(Map<String, dynamic>.from(res['data'] as Map));
      }
    } catch (_) {}
    return null;
  }

  // ── System Control ──────────────────────────────────────────────────────────

  /// Set the device media volume level (0 to max).
  Future<Map<String, int>?> setMediaVolume(int volume) async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>(
        'setMediaVolume',
        {'volume': volume},
      );
      if (res != null && res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        return {
          'volume': (data['volume'] as num?)?.toInt() ?? volume,
          'max_volume': (data['max_volume'] as num?)?.toInt() ?? 15,
        };
      }
    } catch (_) {}
    return null;
  }

  /// Get current media volume and maximum volume level.
  Future<Map<String, int>?> getMediaVolume() async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>('getMediaVolume');
      if (res != null && res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        return {
          'volume': (data['volume'] as num?)?.toInt() ?? 0,
          'max_volume': (data['max_volume'] as num?)?.toInt() ?? 15,
        };
      }
    } catch (_) {}
    return null;
  }

  /// Adjust volume: "up", "down", "mute", "unmute"
  Future<Map<String, dynamic>?> adjustVolume(String direction) async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>(
        'adjustVolume',
        {'direction': direction},
      );
      return res;
    } catch (_) {}
    return null;
  }

  /// Adjust brightness: "up", "down"
  Future<Map<String, dynamic>?> adjustBrightness(String direction) async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>(
        'adjustBrightness',
        {'direction': direction},
      );
      return res;
    } catch (_) {}
    return null;
  }

  /// Set volume to specific percentage (0 to 100)
  Future<Map<String, dynamic>?> setVolumePercent(int percent) async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>(
        'setVolumePercent',
        {'percent': percent},
      );
      return res;
    } catch (_) {}
    return null;
  }

  /// Set display brightness (0 to 100 percent)
  Future<Map<String, dynamic>?> setBrightness(int percent) async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>(
        'setBrightness',
        {'percent': percent},
      );
      return res;
    } catch (_) {}
    return null;
  }

  /// Toggle or explicitly set the camera flashlight state.
  Future<bool> toggleFlashlight({bool? on}) async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>(
        'toggleFlashlight',
        on != null ? {'on': on} : null,
      );
      if (res != null && res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        return data['flashlight_on'] == true;
      }
    } catch (_) {}
    return false;
  }

  /// Check whether the flashlight is available and whether it is currently on.
  Future<Map<String, bool>> getFlashlightState() async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>('getFlashlightState');
      if (res != null && res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data'] as Map);
        return {
          'available': data['available'] == true,
          'is_on': data['is_on'] == true,
        };
      }
    } catch (_) {}
    return {'available': false, 'is_on': false};
  }

  /// Open standard Android settings screens (e.g. 'wifi', 'bluetooth', 'battery', 'sound', 'display').
  Future<bool> openSettings(String screen) async {
    try {
      final res = await _systemControlChannel.invokeMapMethod<String, dynamic>(
        'openSettings',
        {'screen': screen},
      );
      return res != null && res['success'] == true;
    } catch (_) {}
    return false;
  }

  // ── Permissions ─────────────────────────────────────────────────────────────

  /// Check whether an Android permission is granted.
  Future<bool> checkPermission(String permission) async {
    try {
      final res = await _permissionsChannel.invokeMapMethod<String, dynamic>(
        'checkPermission',
        {'permission': permission},
      );
      if (res != null && res['success'] == true && res['data'] is Map) {
        return res['data']['granted'] == true;
      }
    } catch (_) {}
    return false;
  }

  /// Open the app-specific Android permission settings page.
  Future<bool> openAppSettings() async {
    try {
      final res = await _permissionsChannel.invokeMapMethod<String, dynamic>('openAppSettings');
      return res != null && res['success'] == true;
    } catch (_) {}
    return false;
  }
}

