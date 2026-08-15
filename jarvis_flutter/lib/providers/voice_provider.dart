import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/jarvis_api.dart';
import '../services/audio_service.dart';

enum VoiceState {
  idle,
  requestingPermission,
  listening,   // mic is recording (for local recording path)
  processing,  // server processing STT
  error,
}

class VoiceProvider extends ChangeNotifier {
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

  Timer? _amplitudeTimer;

  /// Callback invoked when server returns transcript + reply.
  void Function(String transcript, String reply)? onVoiceResult;

  VoiceProvider(this._api) {
    _audio.init();
  }

  // ── Permission check ──────────────────────────────────────────────────────
  Future<bool> hasMicPermission() async {
    if (kIsWeb) return true;
    return await Permission.microphone.isGranted;
  }

  // ── Primary voice flow: delegate to server-side STT ───────────────────────
  /// Taps the server's /api/listen endpoint which records + STT + AI all server-side.
  /// Best for Android where server is on the same PC over LAN.
  Future<void> listenViaServer() async {
    if (isActive) {
      await cancel();
      return;
    }

    _setState(VoiceState.processing);
    _clearError();

    try {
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
      _setState(VoiceState.idle);
    }
  }



  // ── Cancel / stop ─────────────────────────────────────────────────────────
  Future<void> cancel() async {
    _amplitudeTimer?.cancel();
    await _audio.cancelRecording();
    _setState(VoiceState.idle);
    _amplitude = 0.0;
  }

  void _setState(VoiceState s) {
    _state = s;
    notifyListeners();
  }

  void _setError(String msg) {
    _errorMessage = msg;
    _state = VoiceState.error;
    notifyListeners();
  }

  void _clearError() {
    _errorMessage = null;
    if (_state == VoiceState.error) _state = VoiceState.idle;
  }

  @override
  void dispose() {
    _amplitudeTimer?.cancel();
    _audio.dispose();
    super.dispose();
  }
}
