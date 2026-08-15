import 'dart:async';
import 'package:flutter/foundation.dart';

enum TtsState { idle, speaking, paused, stopped, error }

/// Text-to-Speech service interface for JARVIS Flutter client.
/// Server handles Azure/Edge-TTS synthesis via streaming API.
class TtsService extends ChangeNotifier {
  TtsState _state = TtsState.idle;
  TtsState get state => _state;

  bool get isSpeaking => _state == TtsState.speaking;

  // Callbacks
  VoidCallback? onStart;
  VoidCallback? onComplete;
  void Function(String)? onError;

  Future<void> init() async {
    _state = TtsState.idle;
  }

  Future<void> speak(String text) async {
    if (text.isEmpty) return;
    // Mark as speaking — server-side TTS will synthesize and play audio.
    // The SSE events (tts_start / tts_done) will update status via ChatProvider.
    // We immediately call onStart so the UI reflects speaking state.
    _state = TtsState.speaking;
    onStart?.call();
    notifyListeners();
    // Note: onComplete will be called by the SSE 'tts_done' event handler
    // in ChatProvider._connectEvents(), NOT here, to avoid race conditions.
  }

  /// Called externally (e.g. from SSE tts_done handler) to mark TTS as finished.
  void markComplete() {
    if (_state == TtsState.speaking) {
      _state = TtsState.idle;
      onComplete?.call();
      notifyListeners();
    }
  }

  Future<void> stop() async {
    _state = TtsState.stopped;
    onComplete?.call();
    notifyListeners();
  }

  @override
  void dispose() {
    _state = TtsState.idle;
    super.dispose();
  }
}
