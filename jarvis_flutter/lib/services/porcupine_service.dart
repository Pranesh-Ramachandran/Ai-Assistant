import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:porcupine_flutter/porcupine.dart';
import 'package:porcupine_flutter/porcupine_error.dart';
import 'package:porcupine_flutter/porcupine_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// PorcupineService — Ultra-low-power, on-device Keyword Spotting (KWS)
/// for JARVIS using Picovoice's optimized INT8 neural engine.
///
/// Runs Stage 1/2 in the cascaded voice pipeline:
/// Mic audio is processed in tiny 16ms chunks on ARM efficiency cores
/// (< 1.5% CPU), waking the heavy STT engine only when "Jarvis" is spotted.
class PorcupineService extends ChangeNotifier {
  static final PorcupineService _instance = PorcupineService._internal();
  factory PorcupineService() => _instance;
  PorcupineService._internal();

  PorcupineManager? _manager;
  bool _isListening = false;
  bool _isInitialized = false;
  String? _accessKey;
  String? _errorMessage;

  VoidCallback? onWakeWord;
  void Function(String error)? onError;

  bool get isListening => _isListening;
  bool get isInitialized => _isInitialized;
  String? get accessKey => _accessKey;
  String? get errorMessage => _errorMessage;

  /// Load saved Picovoice AccessKey from storage and initialize if present.
  Future<bool> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _accessKey = prefs.getString('picovoice_access_key')?.trim();

      if (_accessKey != null && _accessKey!.isNotEmpty) {
        return await _createManager(_accessKey!);
      }
    } catch (e) {
      debugPrint('[PorcupineService] Init error: $e');
    }
    notifyListeners();
    return false;
  }

  /// Create and configure PorcupineManager with the built-in JARVIS keyword model.
  Future<bool> _createManager(String accessKey) async {
    await stop();
    await _manager?.delete();
    _manager = null;
    _isInitialized = false;
    _errorMessage = null;

    try {
      _manager = await PorcupineManager.fromBuiltInKeywords(
        accessKey,
        [BuiltInKeyword.JARVIS],
        _onKeywordDetected,
        errorCallback: _onErrorCallback,
        sensitivities: [0.75], // High precision to prevent false triggers
      );
      _isInitialized = true;
      debugPrint('[PorcupineService] Successfully initialized with JARVIS keyword model');
      notifyListeners();
      return true;
    } on PorcupineException catch (e) {
      _errorMessage = e.message;
      debugPrint('[PorcupineService] PorcupineException: ${e.message}');
      onError?.call(e.message ?? 'Porcupine initialization failed');
      notifyListeners();
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      debugPrint('[PorcupineService] Generic error: $e');
      notifyListeners();
      return false;
    }
  }

  /// Update the AccessKey (saved to persistent SharedPreferences).
  Future<bool> setAccessKey(String key) async {
    _accessKey = key.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('picovoice_access_key', _accessKey!);

    if (_accessKey!.isNotEmpty) {
      final success = await _createManager(_accessKey!);
      if (success) {
        await start();
      }
      notifyListeners();
      return success;
    } else {
      await stop();
      await _manager?.delete();
      _manager = null;
      _isInitialized = false;
      _errorMessage = null;
      notifyListeners();
      return true;
    }
  }

  /// Start ultra-low-power background listening.
  Future<void> start() async {
    if (!_isInitialized || _isListening || _manager == null) return;
    try {
      await _manager!.start();
      _isListening = true;
      debugPrint('[PorcupineService] Low-power "Jarvis" listening started');
      notifyListeners();
    } on PorcupineException catch (e) {
      debugPrint('[PorcupineService] Start error: ${e.message}');
      _isListening = false;
      _errorMessage = e.message;
      notifyListeners();
    } catch (e) {
      _isListening = false;
      _errorMessage = e.toString();
      notifyListeners();
    }
  }

  /// Temporarily pause listening (e.g. while JARVIS is speaking or Google STT is active).
  Future<void> stop() async {
    if (!_isListening || _manager == null) return;
    try {
      await _manager!.stop();
      debugPrint('[PorcupineService] Low-power listening stopped');
    } catch (e) {
      debugPrint('[PorcupineService] Stop error: $e');
    } finally {
      _isListening = false;
      notifyListeners();
    }
  }

  void _onKeywordDetected(int keywordIndex) {
    debugPrint('[PorcupineService] Wake word "JARVIS" spotted at index $keywordIndex!');
    onWakeWord?.call();
  }

  void _onErrorCallback(PorcupineException error) {
    debugPrint('[PorcupineService] Runtime error: ${error.message}');
    _errorMessage = error.message;
    onError?.call(error.message ?? 'Unknown Porcupine error');
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    _manager?.delete();
    _manager = null;
    _isInitialized = false;
    super.dispose();
  }
}
