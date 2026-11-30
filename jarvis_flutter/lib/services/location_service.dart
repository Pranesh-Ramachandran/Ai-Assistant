import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

class LocationData {
  final double latitude;
  final double longitude;
  final double accuracy;
  final String provider;

  const LocationData({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.provider,
  });

  Map<String, dynamic> toJson() => {
    'latitude': latitude,
    'longitude': longitude,
    'accuracy': accuracy,
    'provider': provider,
  };
}

class LocationService {
  static const _channel = MethodChannel('com.jarvis.flutter/location');
  static LocationData? _lastLocation;

  static LocationData? get lastLocation => _lastLocation;

  static Future<LocationData?> getCurrentLocation() async {
    try {
      final status = await Permission.location.request();
      if (!status.isGranted && !status.isLimited) {
        debugPrint('[LocationService] Location permission denied: $status');
        return _lastLocation;
      }

      final result = await _channel.invokeMapMethod<String, dynamic>('getLocation');
      if (result?['success'] == true) {
        final lat = (result?['latitude'] as num?)?.toDouble() ?? 0.0;
        final lon = (result?['longitude'] as num?)?.toDouble() ?? 0.0;
        final acc = (result?['accuracy'] as num?)?.toDouble() ?? 0.0;
        final prov = result?['provider']?.toString() ?? 'gps';

        _lastLocation = LocationData(
          latitude: lat,
          longitude: lon,
          accuracy: acc,
          provider: prov,
        );
        debugPrint('[LocationService] Captured GPS: lat=$lat, lon=$lon');
        return _lastLocation;
      }
    } catch (e) {
      debugPrint('[LocationService] Error getting location: $e');
    }
    return _lastLocation;
  }
}
