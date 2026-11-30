import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// OverlayService — Controls the Android System-Level Floating Bottom-Sheet
/// drawn over other applications using WindowManager TYPE_APPLICATION_OVERLAY.
class OverlayService extends ChangeNotifier {
  static final OverlayService _instance = OverlayService._internal();
  factory OverlayService() => _instance;
  OverlayService._internal();

  static const _channel = MethodChannel('com.jarvis.flutter/overlay');

  bool _isEnabled = true;
  bool _hasPermission = false;
  bool _isShowing = false;

  bool get isEnabled => _isEnabled;
  bool get hasPermission => _hasPermission;
  bool get isShowing => _isShowing;

  VoidCallback? onOpenAppRequested;
  VoidCallback? onDismissed;

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _isEnabled = prefs.getBool('floating_overlay_enabled') ?? true;

      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'onOverlayAppRequested':
            _isShowing = false;
            notifyListeners();
            onOpenAppRequested?.call();
            break;
          case 'onOverlayDismissed':
            _isShowing = false;
            notifyListeners();
            onDismissed?.call();
            break;
        }
      });

      await checkPermission();
    } catch (e) {
      debugPrint('[OverlayService] init error: $e');
    }
  }

  Future<bool> checkPermission() async {
    try {
      _hasPermission = await _channel.invokeMethod<bool>('hasPermission') ?? false;
      notifyListeners();
      return _hasPermission;
    } catch (e) {
      _hasPermission = false;
      return false;
    }
  }

  Future<void> requestPermission() async {
    try {
      await _channel.invokeMethod('requestPermission');
    } catch (e) {
      debugPrint('[OverlayService] requestPermission error: $e');
    }
  }

  Future<void> setEnabled(bool value) async {
    _isEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('floating_overlay_enabled', value);
    notifyListeners();
  }

  /// Show the floating bottom-sheet overlay over whatever app is open.
  Future<void> show({
    String state = 'listening',
    String text = 'Listening to your voice...',
  }) async {
    if (!_isEnabled) return;
    try {
      final hasPerm = await checkPermission();
      if (!hasPerm) return;

      await _channel.invokeMethod('show', {
        'state': state,
        'text': text,
      });
      _isShowing = true;
      notifyListeners();
    } catch (e) {
      debugPrint('[OverlayService] show error: $e');
    }
  }

  /// Update the live transcript or assistant response on the floating bottom sheet.
  Future<void> update({
    String? state,
    String? text,
    double? amplitude,
  }) async {
    if (!_isEnabled) return;
    try {
      await _channel.invokeMethod('update', {
        if (state != null) 'state': state,
        if (text != null) 'text': text,
        if (amplitude != null) 'amplitude': amplitude,
      });
    } catch (e) {
      debugPrint('[OverlayService] update error: $e');
    }
  }

  /// Smoothly animate the bottom sheet down and dismiss it.
  Future<void> hide({int delayMs = 0}) async {
    try {
      await _channel.invokeMethod('hide', {'delayMs': delayMs});
      if (delayMs == 0) {
        _isShowing = false;
        notifyListeners();
      } else {
        Future.delayed(Duration(milliseconds: delayMs), () {
          _isShowing = false;
          notifyListeners();
        });
      }
    } catch (e) {
      debugPrint('[OverlayService] hide error: $e');
    }
  }
}
