import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// ScreenIntelligenceService — High-level Flutter service for reading on-screen
/// context and executing hands-free UI automation / macros.
class ScreenIntelligenceService {
  static final ScreenIntelligenceService _instance = ScreenIntelligenceService._internal();
  factory ScreenIntelligenceService() => _instance;
  ScreenIntelligenceService._internal();

  static const _channel = MethodChannel('com.jarvis.flutter/screen_reader');

  Future<bool> isAccessibilityEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isAccessibilityEnabled') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAccessibilitySettings() async {
    try {
      await _channel.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
  }

  /// Get current visible screen text, app name, and window title.
  Future<Map<String, dynamic>?> getScreenContext() async {
    try {
      final raw = await _channel.invokeMethod<String>('getScreenContext');
      if (raw != null && raw.isNotEmpty) {
        return jsonDecode(raw) as Map<String, dynamic>;
      }
    } catch (e) {
      debugPrint('[ScreenIntelligenceService] getScreenContext error: $e');
    }
    return null;
  }

  /// Click any button or element on screen matching text (e.g. "Send", "Next", "Subscribe").
  Future<bool> click(String text) async {
    try {
      return await _channel.invokeMethod<bool>('click', {'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Scroll the active container up or down.
  Future<bool> scroll({String direction = 'down'}) async {
    try {
      return await _channel.invokeMethod<bool>('scroll', {'direction': direction}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Type text into the focused or first editable field.
  Future<bool> input(String text) async {
    try {
      return await _channel.invokeMethod<bool>('input', {'text': text}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Trigger Android system Back.
  Future<bool> back() async {
    try {
      return await _channel.invokeMethod<bool>('back') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Trigger Android system Home.
  Future<bool> home() async {
    try {
      return await _channel.invokeMethod<bool>('home') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Pull down the notification shade.
  Future<bool> notifications() async {
    try {
      return await _channel.invokeMethod<bool>('notifications') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Pull down Quick Settings.
  Future<bool> quickSettings() async {
    try {
      return await _channel.invokeMethod<bool>('quickSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Capture a native screenshot.
  Future<bool> screenshot() async {
    try {
      return await _channel.invokeMethod<bool>('screenshot') ?? false;
    } catch (_) {
      return false;
    }
  }
}
