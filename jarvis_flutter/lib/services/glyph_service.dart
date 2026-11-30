import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nothing_glyph_interface/nothing_glyph_interface.dart';

enum JarvisGlyphState {
  idle,
  listening,
  thinking,
  speaking,
  notification,
  timer,
  error,
}

/// Service managing the Nothing Phone (2) physical LED backplate Glyphs.
/// Safely falls back if running on an unsupported device.
class GlyphService extends ChangeNotifier {
  static final GlyphService _instance = GlyphService._internal();
  factory GlyphService() => _instance;
  GlyphService._internal();

  final NothingGlyphInterface _glyph = NothingGlyphInterface();
  StreamSubscription<bool>? _connectionSub;
  Timer? _stateTimer;
  int _operationToken = 0;

  bool _isPhone2 = false;
  bool _isConnected = false;
  bool _initialized = false;
  bool _isEnabled = true;
  JarvisGlyphState _currentState = JarvisGlyphState.idle;

  bool get isPhone2 => _isPhone2;
  bool get isConnected => _isConnected;
  bool get isAvailable => _isPhone2 && _isConnected;
  bool get isEnabled => _isEnabled;
  JarvisGlyphState get currentState => _currentState;

  /// Enable or disable the entire physical Glyph LED interface.
  /// When disabled, all LEDs are instantly shut off and no animation triggers.
  Future<void> setEnabled(bool enabled) async {
    _isEnabled = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('glyph_feature_enabled', enabled);
    } catch (_) {}
    if (!enabled) {
      await turnOff();
    } else {
      if (isAvailable) {
        final token = ++_operationToken;
        try {
          final builder = GlyphFrameBuilder()
            ..buildChannelC()
            ..buildPeriod(400)
            ..buildCycles(1);
          await _glyph.buildGlyphFrame(builder.build());
          if (!_isEnabled || token != _operationToken) return;
          await _glyph.animate();
        } catch (_) {}
      }
    }
  }

  /// Initialize and bind to Nothing OS Ketchum Glyph service.
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      _isEnabled = prefs.getBool('glyph_feature_enabled') ?? true;
    } catch (_) {}

    try {
      _connectionSub = _glyph.onServiceConnection.listen((connected) {
        _isConnected = connected;
        debugPrint('[GlyphService] Service connection status: $connected');
      });

      await _glyph.init();

      // Check if hardware is Nothing Phone (2) (22111)
      final phone2 = await _glyph.is22111();
      _isPhone2 = phone2 == true;
      debugPrint('[GlyphService] Initialized. Is Nothing Phone (2): $_isPhone2, Enabled: $_isEnabled');
    } catch (e) {
      debugPrint('[GlyphService] Initialization failed (graceful degrade): $e');
      _isPhone2 = false;
      _isConnected = false;
    }
  }

  /// Update Glyph state according to JARVIS core state machine.
  Future<void> setState(JarvisGlyphState state) async {
    if (!_isEnabled) return;
    if (!isAvailable) return;
    if (_currentState == state) return;
    _stateTimer?.cancel();
    _stateTimer = null;
    _currentState = state;
    final token = ++_operationToken;
    notifyListeners();

    try {
      switch (state) {
        case JarvisGlyphState.idle:
          await turnOff();
          break;

        case JarvisGlyphState.listening:
          // Subtle breathing on center reactor zone (Channel C only)
          Future<void> pulseListening() async {
            if (!_isEnabled || _currentState != JarvisGlyphState.listening || token != _operationToken) return;
            try {
              final builder = GlyphFrameBuilder()
                ..buildChannelC()
                ..buildPeriod(1100)
                ..buildCycles(1)
                ..buildInterval(50);
              await _glyph.buildGlyphFrame(builder.build());
              if (!_isEnabled || _currentState != JarvisGlyphState.listening || token != _operationToken) return;
              await _glyph.animate();
            } catch (_) {}
          }
          await pulseListening();
          _stateTimer = Timer.periodic(const Duration(milliseconds: 1150), (_) {
            if (_isEnabled && _currentState == JarvisGlyphState.listening && token == _operationToken) {
              pulseListening();
            } else {
              _stateTimer?.cancel();
            }
          });
          break;

        case JarvisGlyphState.thinking:
          // Subtle fast pulse on diagonal slash (Channel B only)
          Future<void> pulseThinking() async {
            if (!_isEnabled || _currentState != JarvisGlyphState.thinking || token != _operationToken) return;
            try {
              final builder = GlyphFrameBuilder()
                ..buildChannelB()
                ..buildPeriod(450)
                ..buildCycles(1)
                ..buildInterval(40);
              await _glyph.buildGlyphFrame(builder.build());
              if (!_isEnabled || _currentState != JarvisGlyphState.thinking || token != _operationToken) return;
              await _glyph.animate();
            } catch (_) {}
          }
          await pulseThinking();
          _stateTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
            if (_isEnabled && _currentState == JarvisGlyphState.thinking && token == _operationToken) {
              pulseThinking();
            } else {
              _stateTimer?.cancel();
            }
          });
          break;

        case JarvisGlyphState.speaking:
          // Smooth pulse on iconic center reactor coil (Channel C only) while speaking
          Future<void> pulseSpeaking() async {
            if (!_isEnabled || _currentState != JarvisGlyphState.speaking || token != _operationToken) return;
            try {
              final builder = GlyphFrameBuilder()
                ..buildChannelC()
                ..buildPeriod(650)
                ..buildCycles(1)
                ..buildInterval(30);
              await _glyph.buildGlyphFrame(builder.build());
              if (!_isEnabled || _currentState != JarvisGlyphState.speaking || token != _operationToken) return;
              await _glyph.animate();
            } catch (_) {}
          }
          await pulseSpeaking();
          _stateTimer = Timer.periodic(const Duration(milliseconds: 700), (_) {
            if (_isEnabled && _currentState == JarvisGlyphState.speaking && token == _operationToken) {
              pulseSpeaking();
            } else {
              _stateTimer?.cancel();
            }
          });
          break;

        case JarvisGlyphState.notification:
          // Subtle double flash on Center Zone (Channel C only)
          final builder = GlyphFrameBuilder()
            ..buildChannelC()
            ..buildPeriod(140)
            ..buildCycles(2)
            ..buildInterval(80);
          await _glyph.buildGlyphFrame(builder.build());
          await _glyph.animate();
          break;

        case JarvisGlyphState.error:
          // Rapid warning flash on camera ring (A1, A2)
          final builder = GlyphFrameBuilder()
            ..buildChannel(NothingPhone2.a1)
            ..buildChannel(NothingPhone2.a2)
            ..buildPeriod(100)
            ..buildCycles(2)
            ..buildInterval(60);
          await _glyph.buildGlyphFrame(builder.build());
          await _glyph.animate();
          break;

        case JarvisGlyphState.timer:
          break;
      }
    } catch (e) {
      debugPrint('[GlyphService] Error applying state $state: $e');
    }
  }

  /// Display progress on the physical 16-segment Nothing Phone (2) C1 strip (0-100).
  Future<void> setProgress(int percentage) async {
    if (!isAvailable) return;
    try {
      final clamped = percentage.clamp(0, 100);
      await _glyph.displayProgress(clamped);
    } catch (e) {
      debugPrint('[GlyphService] setProgress error: $e');
    }
  }

  /// Turn off all Glyph LEDs immediately and cancel active loops.
  Future<void> turnOff() async {
    _operationToken++;
    _stateTimer?.cancel();
    _stateTimer = null;
    _currentState = JarvisGlyphState.idle;
    notifyListeners();
    if (!isAvailable) return;
    try {
      await _glyph.turnOff();
    } catch (e) {
      debugPrint('[GlyphService] turnOff error: $e');
    }
  }

  /// Quick test burst for developer verification.
  Future<void> runTestSequence() async {
    if (!isAvailable) {
      debugPrint('[GlyphService] Cannot run test: isPhone2=$_isPhone2, isConnected=$_isConnected');
      return;
    }
    await setState(JarvisGlyphState.notification);
    await Future.delayed(const Duration(milliseconds: 600));
    await setProgress(50);
    await Future.delayed(const Duration(milliseconds: 1000));
    await setProgress(100);
    await Future.delayed(const Duration(milliseconds: 1000));
    await turnOff();
  }

  /// Fire a breathing animation on a specific zone (A, B, C, D, or E).
  Future<void> breatheZone(String zone, {int period = 2000, int cycles = 3, int interval = 150}) async {
    if (!isAvailable) return;
    try {
      final builder = GlyphFrameBuilder()
        ..buildPeriod(period)
        ..buildCycles(cycles)
        ..buildInterval(interval);

      switch (zone.toUpperCase()) {
        case 'A': builder.buildChannelA(); break;
        case 'B': builder.buildChannelB(); break;
        case 'C': builder.buildChannelC(); break;
        case 'D': builder.buildChannelD(); break;
        case 'E': builder.buildChannelE(); break;
      }

      await _glyph.buildGlyphFrame(builder.build());
      await _glyph.animate();
    } catch (e) {
      debugPrint('[GlyphService] breatheZone error: $e');
    }
  }

  /// Illuminate specific channels steady.
  Future<void> illuminateZones(List<String> zones) async {
    if (!isAvailable) return;
    try {
      final builder = GlyphFrameBuilder()..buildPeriod(5000)..buildCycles(1);
      for (final z in zones) {
        switch (z.toUpperCase()) {
          case 'A': builder.buildChannelA(); break;
          case 'B': builder.buildChannelB(); break;
          case 'C': builder.buildChannelC(); break;
          case 'D': builder.buildChannelD(); break;
          case 'E': builder.buildChannelE(); break;
        }
      }
      await _glyph.buildGlyphFrame(builder.build());
      await _glyph.toggle();
    } catch (e) {
      debugPrint('[GlyphService] illuminateZones error: $e');
    }
  }

  @override
  void dispose() {
    _connectionSub?.cancel();
    turnOff();
    super.dispose();
  }
}

