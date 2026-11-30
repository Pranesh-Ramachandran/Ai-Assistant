import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'glyph_service.dart';

enum TtsState { idle, speaking, paused, stopped, error }

/// On-device Text-to-Speech service for JARVIS.
/// Speaks responses through the Nothing Phone (2)'s stereo speakers
/// using Android's native TextToSpeech engine via platform channel.
class TtsService extends ChangeNotifier {
  static const _channel = MethodChannel('com.jarvis.flutter/tts');

  TtsState _state = TtsState.idle;
  TtsState get state => _state;

  bool get isSpeaking => _state == TtsState.speaking;

  // Callbacks
  VoidCallback? onStart;
  VoidCallback? onComplete;
  void Function(String)? onError;

  String? _currentUtteranceId;
  String? get currentUtteranceId => _currentUtteranceId;

  Future<void> init() async {
    _state = TtsState.idle;

    // Listen for native TTS events (Kotlin → Dart)
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onTtsStart':
          _state = TtsState.speaking;
          GlyphService().setState(JarvisGlyphState.speaking);
          onStart?.call();
          notifyListeners();
          break;

        case 'onTtsDone':
          _state = TtsState.idle;
          unawaited(GlyphService().turnOff());
          onComplete?.call();
          notifyListeners();
          break;

        case 'onTtsError':
          final error = call.arguments?['error']?.toString() ?? 'Unknown TTS error';
          _state = TtsState.error;
          GlyphService().setState(JarvisGlyphState.error);
          onError?.call(error);
          notifyListeners();
          // Auto-recover to idle after a short delay
          Future.delayed(const Duration(seconds: 1), () {
            if (_state == TtsState.error) {
              _state = TtsState.idle;
              notifyListeners();
            }
          });
          break;
      }
    });
  }

  /// Speak text through the phone's speakers using Android native TTS.
  Future<void> speak(String text) async {
    if (text.isEmpty) return;

    // Strip markdown formatting for cleaner speech
    final cleanText = _stripMarkdown(text);
    if (cleanText.isEmpty) return;

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'speak',
        {'text': cleanText},
      );
      if (result?['success'] == true) {
        _currentUtteranceId = result?['utteranceId']?.toString();
        // State transition happens in onTtsStart callback from native
        _state = TtsState.speaking;
        GlyphService().setState(JarvisGlyphState.speaking);
        onStart?.call();
        notifyListeners();

        // Safety timeout to turn off Glyphs and reset state if onTtsDone drops
        final safetySec = (cleanText.length / 9).clamp(3.0, 16.0).ceil();
        Timer(Duration(seconds: safetySec), () {
          if (_state == TtsState.speaking) {
            markComplete();
          }
        });
      }
    } catch (e) {
      debugPrint('[TtsService] speak error: $e');
      onError?.call(e.toString());
    }
  }

  /// Called externally to mark TTS as finished.
  void markComplete() {
    _state = TtsState.idle;
    unawaited(GlyphService().turnOff());
    onComplete?.call();
    notifyListeners();
  }

  /// Stop ongoing speech immediately.
  Future<void> stop() async {
    try {
      await _channel.invokeMethod('stop');
    } catch (e) {
      debugPrint('[TtsService] stop error: $e');
    }
    _state = TtsState.idle;
    await GlyphService().turnOff();
    onComplete?.call();
    notifyListeners();
  }

  /// Strip markdown formatting for cleaner TTS output.
  String _stripMarkdown(String text) {
    return text
        .replaceAll(RegExp(r'```[\s\S]*?```'), '') // code blocks
        .replaceAll(RegExp(r'`[^`]+`'), '')         // inline code
        .replaceAll(RegExp(r'\[([^\]]+)\]\([^)]+\)'), r'$1') // links
        .replaceAll(RegExp(r'[*_]{1,3}'), '')       // bold/italic
        .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '') // headers
        .replaceAll(RegExp(r'^[-*+]\s+', multiLine: true), '') // list bullets
        .replaceAll(RegExp(r'^\d+\.\s+', multiLine: true), '') // numbered lists
        .replaceAll(RegExp(r'^>\s+', multiLine: true), '') // blockquotes
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')      // excessive newlines
        .trim();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
