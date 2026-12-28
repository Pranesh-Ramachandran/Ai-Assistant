import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'diagnostic_service.dart';

/// FreeWakeWordService — 100% Free, Zero-Account, Zero-Key Wake-Word Detection
/// Uses native on-device AudioRecord VAD + one-shot verification.
/// Costs zero money, requires zero sign-up/email, and has zero battery drain when silent.
class FreeWakeWordService extends ChangeNotifier {
  static final FreeWakeWordService _instance = FreeWakeWordService._internal();
  factory FreeWakeWordService() => _instance;
  FreeWakeWordService._internal();

  static const _channel = MethodChannel('com.jarvis.flutter/wake_word');

  bool _isListening = false;
  bool get isListening => _isListening;

  void Function(String transcript)? onWakeWord;

  Future<void> init() async {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onWakeWordDetected') {
        final transcript = call.arguments?['transcript']?.toString() ?? 'jarvis';
        DiagnosticService().log('WAKE', 'Wake-word detected: $transcript', level: LogLevel.success);
        onWakeWord?.call(transcript);
      } else if (call.method == 'onLogMessage') {
        final tag = call.arguments?['tag']?.toString() ?? 'KWS';
        final msg = call.arguments?['message']?.toString() ?? '';
        final lvl = tag == 'ERROR' ? LogLevel.error : (tag == 'WARN' ? LogLevel.warn : (tag == 'MATCH' ? LogLevel.success : LogLevel.info));
        DiagnosticService().log(tag, msg, level: lvl);
      }
    });
  }

  Future<bool> start({String? serverUrl}) async {
    try {
      final ok = await _channel.invokeMethod<bool>('startFreeWakeWord', {
        if (serverUrl != null) 'serverUrl': serverUrl,
      }) ?? false;
      _isListening = ok;
      notifyListeners();
      return ok;
    } catch (e) {
      debugPrint('[FreeWakeWordService] start error: $e');
      _isListening = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> stop() async {
    try {
      await _channel.invokeMethod('stopFreeWakeWord');
      _isListening = false;
      notifyListeners();
      return true;
    } catch (e) {
      _isListening = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> startService({bool announce = false}) async {
    try {
      final ok = await _channel.invokeMethod<bool>('startService', {
        'announce': announce,
      }) ?? false;
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<bool> stopService() async {
    try {
      final ok = await _channel.invokeMethod<bool>('stopService') ?? false;
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> getCommandHistory() async {
    try {
      final res = await _channel.invokeMethod<List<dynamic>>('getCommandHistory');
      return res?.map((e) => e.toString()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  Future<void> clearCommandHistory() async {
    try {
      await _channel.invokeMethod('clearCommandHistory');
    } catch (_) {}
  }

  Future<bool> getDrivingOrChargingOnly() async {
    try {
      return await _channel.invokeMethod<bool>('getDrivingOrChargingOnly') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setDrivingOrChargingOnly(bool enabled) async {
    try {
      await _channel.invokeMethod('setDrivingOrChargingOnly', {'enabled': enabled});
    } catch (_) {}
  }

  Future<String> getSosNumber() async {
    try {
      return await _channel.invokeMethod<String>('getSosNumber') ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> setSosNumber(String number) async {
    try {
      await _channel.invokeMethod('setSosNumber', {'number': number});
    } catch (_) {}
  }
}
