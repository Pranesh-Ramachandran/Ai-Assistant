import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/jarvis_api.dart';
import '../services/audio_service.dart';
import '../services/glyph_service.dart';
import '../services/overlay_service.dart';
import '../services/free_wake_word_service.dart';
import '../services/porcupine_service.dart';

enum VoiceState {
  idle,
  requestingPermission,
  listening,   // on-device mic is actively listening
  processing,  // sending transcript to PC brain, waiting for reply
  error,
}

/// Provides on-device voice input for JARVIS.
///
/// Flow:
/// 1. User taps mic → Android SpeechRecognizer captures + transcribes on-device
/// 2. Transcript is sent to the PC brain via /api/chat
/// 3. Brain reply is spoken via on-device TTS
///
/// The phone's mic and speakers are used directly — no PC microphone relay.
class VoiceProvider extends ChangeNotifier {
  static const _sttChannel = MethodChannel('com.jarvis.flutter/stt');

  final JarvisApi _api;
  final AudioService _audio = AudioService();

  VoiceState _state = VoiceState.idle;
  VoiceState get state => _state;

  bool get isListening  => _state == VoiceState.listening;
  bool get isProcessing => _state == VoiceState.processing;
  bool get isActive     => isListening || isProcessing;

  double _amplitude = 0.0;
  double get amplitude => _amplitude;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  String? _lastTranscript;
  String? get lastTranscript => _lastTranscript;

  String _partialText = '';
  String get partialText => _partialText;

  Timer? _amplitudeTimer;
  StreamSubscription<double>? _amplitudeSub;

  bool _handsFreeMode = true;
  bool get handsFreeMode => _handsFreeMode;
  bool _userPaused = false;
  bool get isUserPaused => _userPaused;
  Timer? _restartTimer;

  String _language = 'en-IN'; // 'en-IN' or 'ta-IN'
  String get language => _language;
  bool get isTamil => _language == 'ta-IN';

  Future<void> loadLanguagePreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('astra_language');
      if (saved == 'ta-IN' || saved == 'en-IN') {
        _language = saved!;
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> setLanguage(String lang) async {
    if (lang != 'en-IN' && lang != 'ta-IN') return;
    if (_language == lang) return;
    _language = lang;
    HapticFeedback.selectionClick();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('astra_language', lang);
    } catch (_) {}
  }

  Future<void> toggleLanguage() async {
    await setLanguage(isTamil ? 'en-IN' : 'ta-IN');
  }

  void unpause() {
    _userPaused = false;
    notifyListeners();
  }

  void toggleHandsFree() {
    _handsFreeMode = !_handsFreeMode;
    if (_handsFreeMode) {
      _userPaused = false;
      startListening();
    } else {
      cancel();
    }
    notifyListeners();
  }

  void setHandsFree(bool value) {
    _handsFreeMode = value;
    if (_handsFreeMode) {
      _userPaused = false;
      startListening();
    } else {
      cancel();
    }
    notifyListeners();
  }

  void _maybeRestartListening() {
    if (!_handsFreeMode || _userPaused) return;
    _restartTimer?.cancel();
    _restartTimer = Timer(const Duration(milliseconds: 350), () {
      if (_handsFreeMode && !_userPaused && _state == VoiceState.idle) {
        startListening();
      }
    });
  }

  /// Strip wake word triggers from transcript ("Hey Astra, what time is it" -> "what time is it")
  static String cleanWakeWord(String text) {
    final trimmed = text.trim();
    final wakeRegex = RegExp(r'^(hey\s+astra|hi\s+astra|ok\s+astra|astra|hey\s+jarvis|hi\s+jarvis|ok\s+jarvis|jarvis)[,\s]*', caseSensitive: false);
    if (wakeRegex.hasMatch(trimmed)) {
      final stripped = trimmed.replaceFirst(wakeRegex, '').trim();
      return stripped.isEmpty ? 'Hello ASTRA' : stripped;
    }
    return trimmed;
  }

  /// Callback invoked when on-device STT returns a final transcript.
  /// The ChatProvider listens to this to send the text to the brain + TTS the reply.
  void Function(String transcript)? onVoiceTranscript;

  /// Callback when listening finishes, errors, or times out (used to resume Porcupine KWS).
  VoidCallback? onListeningStopped;

  /// Legacy callback for server-side STT results (kept for compatibility).
  void Function(String transcript, String reply)? onVoiceResult;

  VoiceProvider(this._api) {
    _audio.init();
    _setupSttCallbacks();
  }

  /// Register Kotlin → Dart STT event handlers.
  void _setupSttCallbacks() {
    _sttChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onSttStateChanged':
          final state = call.arguments?['state']?.toString() ?? '';
          if (state == 'ready') {
            _setState(VoiceState.listening);
          }
          break;

        case 'onSttRmsChanged':
          final rms = (call.arguments?['rms'] as num?)?.toDouble() ?? 0.0;
          _amplitude = (_amplitude * 0.3) + (rms * 0.7); // smooth
          notifyListeners();
          break;

        case 'onSttPartialResult':
          _partialText = call.arguments?['text']?.toString() ?? '';
          notifyListeners();
          if (_partialText.isNotEmpty) {
            OverlayService().update(state: 'listening', text: _partialText, amplitude: _amplitude);
          }
          break;

        case 'onSttResult':
          final text = call.arguments?['text']?.toString() ?? '';
          _partialText = '';
          _amplitude = 0.0;

          if (text.isNotEmpty) {
            _lastTranscript = text;
            _setState(VoiceState.processing);
            OverlayService().update(state: 'processing', text: text);
            // Safety timeout: auto-reset to idle after 15s if brain hangs
            _restartTimer?.cancel();
            _restartTimer = Timer(const Duration(seconds: 15), () {
              if (_state == VoiceState.processing) {
                _setState(VoiceState.idle);
                GlyphService().turnOff();
              }
            });
            // Notify listeners with the transcript
            onVoiceTranscript?.call(text);
          } else {
            _setState(VoiceState.idle);
            GlyphService().turnOff();
            OverlayService().hide(delayMs: 800);
          }
          break;

        case 'onSttError':
          _amplitude = 0.0;
          _partialText = '';

          // On timeout or no speech: go to idle and turn off Glyphs. DO NOT loop!
          _setState(VoiceState.idle);
          GlyphService().turnOff();
          OverlayService().hide(delayMs: 800);
          break;
      }
    });
  }

  // ── Permission check ──────────────────────────────────────────────────────
  Future<bool> hasMicPermission() async {
    if (kIsWeb) return true;
    return await Permission.microphone.isGranted;
  }

  // ── On-device voice flow ──────────────────────────────────────────────────
  /// Start on-device speech recognition using Android SpeechRecognizer.
  Future<void> listenOnDevice() => startListening();

  Future<void> startListening() async {
    if (isActive) return;
    _clearError();
    _partialText = '';

    // Crucial: Release hardware microphone so Android SpeechRecognizer has exclusive audio access
    try {
      await FreeWakeWordService().stop();
      await PorcupineService().stop();
    } catch (_) {}

    final hasPerm = await Permission.microphone.isGranted;
    if (!hasPerm) {
      final req = await Permission.microphone.request();
      if (!req.isGranted) {
        _setError('Microphone permission required');
        return;
      }
    }

    _setState(VoiceState.listening);
    HapticFeedback.mediumImpact();

    try {
      await _sttChannel.invokeMethod('startListening', {
        'language': _language,
        'partialResults': true,
      });
    } catch (e) {
      _setState(VoiceState.idle);
      _maybeRestartListening();
    }
  }

  Future<void> userToggleListening() async {
    HapticFeedback.mediumImpact();
    if (isActive) {
      _userPaused = true;
      _restartTimer?.cancel();
      await cancel();
    } else {
      _userPaused = false;
      await startListening();
    }
  }

  // ── Legacy server-side STT (fallback) ─────────────────────────────────────
  /// Taps the server's /api/listen endpoint (uses PC microphone).
  Future<void> listenViaServer() async {
    if (isActive) {
      await cancel();
      return;
    }

    _clearError();
    _setState(VoiceState.listening);

    // Start local recording for Orb amplitude visualization
    try {
      final hasPerm = await _audio.requestMicPermission();
      if (hasPerm) {
        await _audio.startRecording();
        _amplitudeSub?.cancel();
        _amplitudeSub = _audio.onAmplitudeStream.listen((amp) {
          _amplitude = (_amplitude * 0.25) + (amp * 0.75);
          notifyListeners();
        });
      }
    } catch (_) {}

    try {
      _setState(VoiceState.processing);
      final result = await _api.listen();
      final transcript = result['transcript']?.toString() ?? '';
      final reply = result['reply']?.toString() ?? '';
      _lastTranscript = transcript;
      onVoiceResult?.call(transcript, reply);
    } on ApiException catch (e) {
      _setError('Voice error: ${e.message}');
    } catch (e) {
      _setError('Server unavailable. Check connection.');
    } finally {
      await _stopAmplitudeTracking();
      if (_state == VoiceState.processing || _state == VoiceState.listening) {
        _setState(VoiceState.idle);
      }
    }
  }

  Future<void> _stopAmplitudeTracking() async {
    _amplitudeSub?.cancel();
    _amplitudeSub = null;
    _amplitudeTimer?.cancel();
    _amplitude = 0.0;
    try {
      await _audio.stopRecording();
    } catch (_) {}
    notifyListeners();
  }

  // ── Barge-In Monitor (VAD during Assistant Speech) ────────────────────────
  bool _bargeInActive = false;
  int _bargeInTriggerCount = 0;

  Future<void> startBargeInMonitor(Future<void> Function() onBargeIn) async {
    if (_state != VoiceState.idle || _bargeInActive) return;
    try {
      final hasPerm = await _audio.requestMicPermission();
      if (!hasPerm) return;

      await _audio.startRecording();
      _bargeInActive = true;
      _bargeInTriggerCount = 0;

      _amplitudeSub?.cancel();
      _amplitudeSub = _audio.onAmplitudeStream.listen((amp) async {
        _amplitude = amp;
        notifyListeners();

        if (amp > 0.52) {
          _bargeInTriggerCount++;
          if (_bargeInTriggerCount >= 2) {
            _bargeInActive = false;
            await _stopAmplitudeTracking();
            await onBargeIn();
          }
        } else {
          _bargeInTriggerCount = 0;
        }
      });
    } catch (_) {
      _bargeInActive = false;
    }
  }

  Future<void> stopBargeInMonitor() async {
    if (_bargeInActive) {
      _bargeInActive = false;
      _bargeInTriggerCount = 0;
      await _stopAmplitudeTracking();
    }
  }

  // ── Cancel / stop ─────────────────────────────────────────────────────────
  Future<void> cancel() async {
    _userPaused = true;
    _restartTimer?.cancel();
    _restartTimer = null;
    _bargeInActive = false;
    _partialText = '';
    try {
      await _sttChannel.invokeMethod('cancelListening');
    } catch (_) {}
    await _stopAmplitudeTracking();
    await _audio.cancelRecording();
    _setState(VoiceState.idle);
    await GlyphService().turnOff();
  }

  /// Mark processing complete (called when transcript has been dispatched).
  void markDone() {
    _restartTimer?.cancel();
    _restartTimer = null;
    if (_state == VoiceState.processing) {
      _setState(VoiceState.idle);
      GlyphService().turnOff();
    }
  }

  void _setState(VoiceState s) {
    final oldState = _state;
    _state = s;
    notifyListeners();
    _syncGlyphState(s);

    if (s == VoiceState.idle && oldState != VoiceState.idle) {
      onListeningStopped?.call();
    }
  }

  void _setError(String msg) {
    _errorMessage = msg;
    _state = VoiceState.error;
    notifyListeners();
    GlyphService().turnOff();
  }

  void _syncGlyphState(VoiceState s) {
    final glyph = GlyphService();
    switch (s) {
      case VoiceState.listening:
        glyph.setState(JarvisGlyphState.listening);
        break;
      case VoiceState.processing:
        glyph.setState(JarvisGlyphState.thinking);
        break;
      case VoiceState.idle:
        glyph.turnOff();
        break;
      case VoiceState.error:
        glyph.turnOff();
        break;
      default:
        break;
    }
  }

  void _clearError() {
    _errorMessage = null;
    if (_state == VoiceState.error) _state = VoiceState.idle;
  }

  @override
  void dispose() {
    _amplitudeSub?.cancel();
    _amplitudeTimer?.cancel();
    _audio.dispose();
    SpeechRecognizerChannel.destroy();
    super.dispose();
  }
}

/// Stub so Dart imports resolve — actual destroy handled via platform channel.
class SpeechRecognizerChannel {
  static void destroy() {
    const MethodChannel('com.jarvis.flutter/stt').invokeMethod('cancelListening');
  }
}
