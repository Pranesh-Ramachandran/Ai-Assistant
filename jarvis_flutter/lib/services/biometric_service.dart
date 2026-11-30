import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// BiometricService — Native Fingerprint & Face Unlock Authentication
/// Integrates with Nothing Phone (2) in-display fingerprint sensor
/// for high-security actions (laptop shutdown, emergency lockdown, payments).
class BiometricService {
  static final BiometricService _instance = BiometricService._internal();
  factory BiometricService() => _instance;
  BiometricService._internal();

  static const _channel = MethodChannel('com.jarvis.flutter/biometric');

  /// Check if the device has biometric authentication hardware and enrolled biometrics
  Future<bool> canAuthenticate() async {
    try {
      final can = await _channel.invokeMethod<bool>('canAuthenticate');
      return can ?? false;
    } catch (e) {
      debugPrint('[BiometricService] canAuthenticate error: $e');
      return false;
    }
  }

  /// Request biometric authentication (Fingerprint / Face Unlock prompt)
  Future<bool> authenticate({
    String title = 'JARVIS Security Authorization',
    String subtitle = 'Confirm biometric to authorize action',
    String description = 'Touch the fingerprint sensor to proceed',
  }) async {
    try {
      final success = await _channel.invokeMethod<bool>('authenticate', {
        'title': title,
        'subtitle': subtitle,
        'description': description,
      });
      return success ?? false;
    } catch (e) {
      debugPrint('[BiometricService] authenticate error: $e');
      return false;
    }
  }
}
