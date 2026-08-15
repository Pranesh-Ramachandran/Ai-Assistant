import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/chat_message.dart';
import '../services/jarvis_api.dart';
import '../services/tts_service.dart';

enum ChatStatus { idle, loading, speaking, error }

class ChatProvider extends ChangeNotifier {
  final JarvisApi _api;
  late final TtsService _ttsService;

  final List<ChatMessage> _messages = [];
  List<ChatMessage> get messages => List.unmodifiable(_messages);

  ChatStatus _status = ChatStatus.idle;
  ChatStatus get status => _status;

  bool get isLoading => _status == ChatStatus.loading;
  bool get isSpeaking => _ttsService.isSpeaking;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  bool _autoSpeak = true;
  bool get autoSpeak => _autoSpeak;

  bool _connected = false;
  bool get connected => _connected;

  Map<String, dynamic> _systemStatus = {};
  Map<String, dynamic> get systemStatus => _systemStatus;

  StreamSubscription? _eventsSub;

  ChatProvider({
    required JarvisApi api,
    required TtsService tts,
  })  : _api = api {
    _ttsService = tts;
    _init();
  }

  Future<void> _init() async {
    await _ttsService.init();
    _ttsService.addListener(() => notifyListeners());
    _ttsService.onStart    = () => _setStatus(ChatStatus.speaking);
    _ttsService.onComplete = () => _setStatus(ChatStatus.idle);

    // Check connectivity to PC backend (optional)
    _connected = await _api.ping().catchError((_) => false);
    notifyListeners();

    if (_connected) {
      _loadSystemStatus();
      _connectEvents();
    }
  }

  // ── Event stream ──────────────────────────────────────────────────────────
  void _connectEvents() {
    _eventsSub?.cancel();
    _eventsSub = _api.connectEvents().listen(
      (event) {
        final type = event['event'] as String? ?? '';
        switch (type) {
          case 'reply':
            final text = event['text']?.toString() ?? '';
            if (text.isNotEmpty) _addAssistantMessage(text);
            break;
          case 'stt':
            // server-side transcript
            final text = event['text']?.toString() ?? '';
            if (text.isNotEmpty) {
              _addMessage(ChatMessage(
                role: MessageRole.user,
                content: text,
                isVoice: true,
              ));
            }
            break;
          case 'tts_start':
            _ttsService.markComplete(); // reset any stale state first
            _setStatus(ChatStatus.speaking);
            break;
          case 'tts_done':
            _ttsService.markComplete();
            _setStatus(ChatStatus.idle);
            break;
          case 'wake':
            // wake word triggered — could animate the mic
            break;
        }
      },
      onError: (e) {
        _connected = false;
        notifyListeners();
      },
      cancelOnError: false,
    );
  }

  // ── Send text message ─────────────────────────────────────────────────────
  Future<void> sendMessage(String text) async {
    if (text.trim().isEmpty) return;
    if (_status == ChatStatus.loading) return;

    final userMsg = ChatMessage(
      role: MessageRole.user,
      content: text.trim(),
    );
    _addMessage(userMsg);
    _setStatus(ChatStatus.loading);
    _clearError();

    try {
      String reply = '';
      try {
        reply = await _api.chat(text.trim());
        _addMessage(ChatMessage(role: MessageRole.assistant, content: reply));
      } catch (e) {
        throw Exception('JARVIS AI service unavailable: $e');
      }

      _setStatus(ChatStatus.idle);
      if (_autoSpeak && reply.isNotEmpty) {
        await _ttsService.speak(reply);
      }
    } on ApiException catch (e) {
      _setError('API error: ${e.message}');
      _updateLastUserStatus(MessageStatus.error);
    } catch (e) {
      _setError('Connection failed. Is the server running?');
      _updateLastUserStatus(MessageStatus.error);
    }
  }


  // ── Voice flow (server-side STT) ──────────────────────────────────────────
  Future<void> handleVoiceListen(String transcript, String aiReply) async {
    if (transcript.isNotEmpty) {
      _addMessage(ChatMessage(
        role: MessageRole.user,
        content: transcript,
        isVoice: true,
      ));
    }
    if (aiReply.isNotEmpty) {
      _addAssistantMessage(aiReply);
      if (_autoSpeak) await _ttsService.speak(aiReply);
    }
  }

  // ── Status & system info ──────────────────────────────────────────────────
  Future<void> _loadSystemStatus() async {
    try {
      _systemStatus = await _api.getStatus();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshStatus() async {
    final wasConnected = _connected;
    _connected = await _api.ping();
    if (_connected) {
      await _loadSystemStatus();
      // Reconnect event stream if we just came back online
      if (!wasConnected) _connectEvents();
    }
    notifyListeners();
  }

  // ── TTS controls ──────────────────────────────────────────────────────────
  Future<void> stopSpeaking() async {
    await _ttsService.stop();
    await _api.stopTts();
    _setStatus(ChatStatus.idle);
  }

  Future<void> speakMessage(String text) async {
    await _ttsService.speak(text);
  }

  void toggleAutoSpeak() {
    _autoSpeak = !_autoSpeak;
    notifyListeners();
  }

  // ── Clear ─────────────────────────────────────────────────────────────────
  Future<void> clearConversation() async {
    _messages.clear();
    await _api.clearMemory();
    _setStatus(ChatStatus.idle);
    _clearError();
    notifyListeners();
  }

  // ── Helpers ───────────────────────────────────────────────────────────────
  void _addMessage(ChatMessage msg) {
    _messages.add(msg);
    notifyListeners();
  }

  void _addAssistantMessage(String text) {
    _addMessage(ChatMessage(role: MessageRole.assistant, content: text));
  }

  void _setStatus(ChatStatus s) {
    _status = s;
    notifyListeners();
  }

  void _setError(String msg) {
    _errorMessage = msg;
    _status = ChatStatus.error;
    notifyListeners();
  }

  void _clearError() {
    _errorMessage = null;
    if (_status == ChatStatus.error) _status = ChatStatus.idle;
  }

  void _updateLastUserStatus(MessageStatus s) {
    for (int i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].isUser) {
        _messages[i] = _messages[i].copyWith(status: s);
        break;
      }
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _eventsSub?.cancel();
    _ttsService.dispose();
    super.dispose();
  }
}
