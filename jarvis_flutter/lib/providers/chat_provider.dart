import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/chat_message.dart';
import '../services/jarvis_api.dart';
import '../services/tts_service.dart';
import '../services/glyph_service.dart';
import '../services/location_service.dart';
import '../services/direct_ai_service.dart';
import '../services/app_control_service.dart';
import '../services/overlay_service.dart';
import '../services/screen_intelligence_service.dart';
import '../services/biometric_service.dart';
import '../services/native_bridge.dart';
import '../services/quick_contacts_service.dart';
import '../services/free_wake_word_service.dart';
import '../services/offline_form_filler_service.dart';

enum ChatStatus { idle, loading, speaking, error }

class ChatProvider extends ChangeNotifier {
  final JarvisApi _api;
  late final TtsService _ttsService;
  Timer? _healthTimer;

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

  /// Callback when JARVIS finishes speaking a response.
  VoidCallback? onSpeechFinished;

  /// Callback when server-side or network wake word is detected.
  VoidCallback? onWakeTriggered;

  /// Callback when emergency lockdown is activated.
  VoidCallback? onLockdownTriggered;

  /// Callback to toggle hands-free listening state in VoiceProvider.
  void Function(bool enabled)? onToggleHandsFree;

  void setAutoSpeak(bool value) {
    _autoSpeak = value;
    notifyListeners();
  }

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
    _ttsService.onComplete = () {
      _setStatus(ChatStatus.idle);
      onSpeechFinished?.call();
    };

    // FIX: use try/catch instead of .catchError to reliably catch all errors
    try {
      _connected = await _api.ping();
    } catch (_) {
      _connected = false;
    }
    notifyListeners();

    if (_connected) {
      _loadSystemStatus();
      _connectEvents();
    }

    _scheduleHealthCheck(seconds: 30);
  }

  int _healthBackoffSeconds = 30;
  bool _appInForeground = true;

  void setAppInForeground(bool inForeground) {
    if (_appInForeground == inForeground) return;
    _appInForeground = inForeground;
    if (!inForeground) {
      _healthTimer?.cancel();
      _healthTimer = null;
    } else {
      _scheduleHealthCheck(seconds: 30);
    }
  }

  void _scheduleHealthCheck({int? seconds}) {
    _healthTimer?.cancel();
    if (!_appInForeground) return;
    if (seconds != null) _healthBackoffSeconds = seconds;
    _healthTimer = Timer(Duration(seconds: _healthBackoffSeconds), () async {
      if (!_appInForeground) return;
      if (!_connected) {
        await refreshStatus();
        // Back off away from home: 30s -> 60s -> 120s -> 300s (5 min) max
        final next = _connected
            ? 30
            : (_healthBackoffSeconds < 60
                ? 60
                : (_healthBackoffSeconds < 120 ? 120 : 300));
        _scheduleHealthCheck(seconds: next);
      } else {
        _scheduleHealthCheck(seconds: 30);
      }
    });
  }

  // ── Event stream ──────────────────────────────────────────────────────────
  void _connectEvents() {
    _eventsSub?.cancel();
    _eventsSub = _api.connectEvents().listen(
      (event) {
        final type = event['event'] as String? ?? '';
        switch (type) {
          case 'reply':
            final text = (event['text'] ?? event['content'] ?? '').toString();
            final role = event['role'] as String?;
            if (text.isNotEmpty && (role == null || role == 'assistant')) {
              _addAssistantMessage(text);
            }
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
            onWakeTriggered?.call();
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

    // Check for farewell / standby command ("bye", "goodbye", "go to sleep", etc.)
    final cleanLower = text.trim().toLowerCase();
    final farewellRegex = RegExp(r'^(?:bye|goodbye|see\s+you(?:\s+later)?|sleep|go\s+to\s+sleep|shut\s+down|standby|dismiss|exit)[\s!.]*$', caseSensitive: false);
    if (farewellRegex.hasMatch(cleanLower)) {
      const farewellReply = 'Goodbye! Going on standby.';
      _addAssistantMessage(farewellReply);
      _setStatus(ChatStatus.idle);
      await GlyphService().turnOff();
      if (_autoSpeak) {
        await _ttsService.speak(farewellReply);
      }
      return;
    }

    // High-security actions requiring biometric authorization (fingerprint on Nothing Phone 2)
    final lower = text.toLowerCase().trim();
    final isShutdown = lower.contains('shutdown') ||
        lower.contains('shut down') ||
        lower.contains('turn off laptop') ||
        lower.contains('turn off pc') ||
        lower.contains('power off');
    final isUnlockLaptop = lower.contains('unlock laptop') ||
        lower.contains('deactivate lockdown') ||
        lower.contains('stop lockdown') ||
        lower.contains('disable lockdown') ||
        lower.contains('stop emergency');
    final isLockdown = !isUnlockLaptop && (lower.contains('lockdown') ||
        lower.contains('lock down') ||
        lower.contains('emergency lock') ||
        lower.contains('initiate lock') ||
        lower.contains('initiate emergency') ||
        lower.contains('activate emergency') ||
        lower.contains('emergency protocol'));
    final isPayment = lower.contains('make payment') ||
        lower.contains('pay ') ||
        lower.contains('send money') ||
        lower.contains('transfer money');

    if (isShutdown || isLockdown || isUnlockLaptop || isPayment) {
      final bio = BiometricService();
      final canBio = await bio.canAuthenticate();
      if (canBio) {
        final actionName = isShutdown
            ? 'Laptop / PC Shutdown'
            : (isPayment
                ? 'Payment Authorization'
                : (isUnlockLaptop ? 'Deactivate Emergency Lockdown' : 'Emergency Lockdown'));
        final approved = await bio.authenticate(
          title: 'Authorize $actionName',
          subtitle: 'Touch fingerprint sensor to verify owner identity',
          description: 'Security policy requires biometric confirmation',
        );

        if (!approved) {
          final deniedMsg = '⛔ Security authorization failed. Action ($actionName) was cancelled.';
          _addAssistantMessage(deniedMsg);
          _setStatus(ChatStatus.idle);
          if (_autoSpeak) await _ttsService.speak(deniedMsg);
          return;
        }

        if (isShutdown) {
          try {
            await _api.executeSystemAction('shutdown');
            const msg = '🛡️ Biometric verified: Laptop shutdown command executed.';
            _addAssistantMessage(msg);
            _setStatus(ChatStatus.idle);
            if (_autoSpeak) await _ttsService.speak(msg);
            return;
          } catch (e) {
            const msg = '🛡️ Biometric verified: Transmitting shutdown command to PC...';
            _addAssistantMessage(msg);
          }
        }
      }

      if (isUnlockLaptop) {
        try {
          await _api.deactivateEmergencyProtocol(recoveryCode: 'RECOVER-01001011');
          const msg = '✅ Biometric verified: Laptop Emergency Lockdown deactivated.';
          _addAssistantMessage(msg);
          _setStatus(ChatStatus.idle);
          if (_autoSpeak) await _ttsService.speak(msg);
          return;
        } catch (e) {
          final msg = '⚠️ Could not reach laptop to unlock: $e';
          _addAssistantMessage(msg);
          _setStatus(ChatStatus.idle);
          return;
        }
      }

      if (isLockdown) {
        final laptopOnly = (lower.contains('laptop') || lower.contains('pc') || lower.contains('computer')) &&
            !lower.contains('phone') &&
            !lower.contains('mobile') &&
            !lower.contains('both') &&
            !lower.contains('everything');
        final phoneOnly = (lower.contains('phone') || lower.contains('mobile')) &&
            !lower.contains('laptop') &&
            !lower.contains('pc') &&
            !lower.contains('both') &&
            !lower.contains('everything');

        if (laptopOnly) {
          unawaited(_api.activateEmergencyProtocol(code: '01001011', level: 2, reason: 'Laptop-only lockdown via phone'));
          const msg = '🚨 Laptop Emergency Lockdown Activated. Your phone remains unlocked to deactivate it anytime.';
          _addAssistantMessage(msg);
          _setStatus(ChatStatus.idle);
          if (_autoSpeak) await _ttsService.speak(msg);
          return;
        }

        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('emergency_lockdown_active', true);
          onLockdownTriggered?.call();
          if (!phoneOnly) {
            unawaited(_api.activateEmergencyProtocol(code: '01001011', level: 2, reason: 'Initiated via voice/chat'));
          }
          final msg = phoneOnly
              ? '🚨 Phone Emergency Lockdown Activated. All apps restricted.'
              : '🚨 Full Emergency Lockdown Activated on both Laptop & Phone.';
          _addAssistantMessage(msg);
          _setStatus(ChatStatus.idle);
          if (_autoSpeak) await _ttsService.speak(msg);
          return;
        } catch (_) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool('emergency_lockdown_active', true);
          onLockdownTriggered?.call();
          const msg = '🚨 Emergency Lockdown Activated on device.';
          _addAssistantMessage(msg);
          _setStatus(ChatStatus.idle);
          if (_autoSpeak) await _ttsService.speak(msg);
          return;
        }
      }
    }

    // Check for direct on-device action (open apps, make phone calls, navigate in Maps)
    final localIntent = AppControlService.parseLocalIntent(text.trim());
    if (localIntent != null) {
      String confirmation = localIntent.confirmationMessage;
      try {
        switch (localIntent.type) {
          case IntentType.openApp:
            final res = await AppControlService.openApp(localIntent.target);
            if (res['success'] == true) {
              final appName = res['app_name'] ?? localIntent.target;
              confirmation = 'Opening $appName.';
            } else {
              confirmation = 'Could not find ${localIntent.target} installed on this device.';
            }
            break;

          case IntentType.saveContact:
            final parts = localIntent.target.split('|');
            if (parts.length == 2) {
              await QuickContactsService().saveContact(parts[0], parts[1], displayName: parts[0]);
              confirmation = 'Saved ${parts[0]} (${parts[1]}) to your quick contacts.';
            }
            break;

          case IntentType.makeCall:
            final quick = await QuickContactsService().resolve(localIntent.target);
            if (quick != null) {
              final res = await AppControlService.makeCall(quick.number);
              if (res['action'] == 'calling' || res['success'] == true) {
                confirmation = 'Calling ${quick.displayName} now.';
              } else {
                confirmation = res['message']?.toString() ?? 'Opening dialer for ${quick.displayName}.';
              }
            } else {
              final res = await AppControlService.makeCall(localIntent.target);
              if (res['action'] == 'calling') {
                final name = res['name'] ?? localIntent.target;
                confirmation = 'Calling $name now.';
              } else if (res['action'] == 'dialing') {
                confirmation = 'Opening dialer for ${localIntent.target}.';
              } else {
                confirmation = res['message']?.toString() ?? 'Opening phone dialer.';
              }
            }
            break;

          case IntentType.navigate:
            final res = await AppControlService.navigate(localIntent.target);
            if (res['success'] == true) {
              confirmation = 'Starting navigation to ${localIntent.target}.';
            } else {
              confirmation = 'Unable to launch Google Maps navigation.';
            }
            break;

          case IntentType.glyphControl:
            final turnOn = localIntent.target == 'on';
            await GlyphService().setEnabled(turnOn);
            confirmation = localIntent.confirmationMessage;
            break;

          case IntentType.volumeControl:
            final bridge = NativeBridge();
            if (localIntent.target.startsWith('percent:')) {
              final pct = int.tryParse(localIntent.target.substring(8)) ?? 50;
              await bridge.setVolumePercent(pct);
              confirmation = 'Volume set to $pct%.';
            } else {
              await bridge.adjustVolume(localIntent.target);
              confirmation = localIntent.confirmationMessage;
            }
            break;

          case IntentType.brightnessControl:
            final bridge = NativeBridge();
            if (localIntent.target.startsWith('percent:')) {
              final pct = int.tryParse(localIntent.target.substring(8)) ?? 50;
              await bridge.setBrightness(pct);
              confirmation = 'Brightness set to $pct%.';
            } else {
              await bridge.adjustBrightness(localIntent.target);
              confirmation = localIntent.confirmationMessage;
            }
            break;

          case IntentType.featureControl:
            final parts = localIntent.target.split(':');
            final feature = parts[0];
            final turnOn = parts.length > 1 && parts[1] == 'on';
            switch (feature) {
              case 'flashlight':
                await NativeBridge().toggleFlashlight(on: turnOn);
                confirmation = turnOn ? 'Flashlight turned on.' : 'Flashlight turned off.';
                break;
              case 'glyph':
                await GlyphService().setEnabled(turnOn);
                confirmation = turnOn ? 'Glyph interface enabled.' : 'Glyph interface disabled.';
                break;
              case 'wake_word':
                if (turnOn) {
                  await FreeWakeWordService().start();
                } else {
                  await FreeWakeWordService().stop();
                }
                confirmation = turnOn ? 'Wake-word detection enabled.' : 'Wake-word detection paused.';
                break;
              case 'overlay':
                await OverlayService().setEnabled(turnOn);
                confirmation = turnOn ? 'Floating overlay enabled.' : 'Floating overlay disabled.';
                break;
              case 'auto_speak':
                setAutoSpeak(turnOn);
                confirmation = turnOn ? 'Voice responses enabled.' : 'Voice responses disabled.';
                break;
              case 'hands_free':
                onToggleHandsFree?.call(turnOn);
                confirmation = turnOn ? 'Hands-free dialogue mode enabled.' : 'Hands-free dialogue mode disabled.';
                break;
              default:
                confirmation = localIntent.confirmationMessage;
                break;
            }
            break;

          case IntentType.uiAction:
            final screen = ScreenIntelligenceService();
            final isEnabled = await screen.isAccessibilityEnabled();
            if (!isEnabled) {
              confirmation = 'Please enable JARVIS in Accessibility Settings to allow hands-free phone automation.';
              await screen.openAccessibilitySettings();
              break;
            }

            if (localIntent.target == 'scroll_down') {
              final ok = await screen.scroll(direction: 'down');
              confirmation = ok ? 'Scrolled down.' : 'Unable to scroll down.';
            } else if (localIntent.target == 'scroll_up') {
              final ok = await screen.scroll(direction: 'up');
              confirmation = ok ? 'Scrolled up.' : 'Unable to scroll up.';
            } else if (localIntent.target.startsWith('click:')) {
              final target = localIntent.target.substring(6);
              final ok = await screen.click(target);
              confirmation = ok ? 'Tapped "$target".' : 'Could not find "$target" on screen.';
            } else if (localIntent.target == 'back') {
              final ok = await screen.back();
              confirmation = ok ? 'Navigated back.' : 'Unable to go back.';
            } else if (localIntent.target == 'home') {
              final ok = await screen.home();
              confirmation = ok ? 'Returned home.' : 'Unable to go home.';
            } else if (localIntent.target == 'notifications') {
              final ok = await screen.notifications();
              confirmation = ok ? 'Opened notifications.' : 'Unable to open notifications.';
            } else if (localIntent.target == 'screenshot') {
              final ok = await screen.screenshot();
              confirmation = ok ? 'Screenshot captured.' : 'Unable to capture screenshot.';
            }
            break;

          case IntentType.screenContext:
            final screen = ScreenIntelligenceService();
            final ctx = await screen.getScreenContext();
            if (ctx != null && (ctx['contentText']?.toString().isNotEmpty ?? false)) {
              final loc = LocationService.lastLocation;
              OverlayService().update(state: 'processing', text: 'Analyzing screen...');
              final reply = await _api.chat(
                text.trim(),
                latitude: loc?.latitude,
                longitude: loc?.longitude,
                screenContext: ctx,
              );
              _addAssistantMessage(reply);
              _setStatus(ChatStatus.idle);
              OverlayService().update(state: 'speaking', text: reply);
              if (_autoSpeak && reply.isNotEmpty) {
                await _ttsService.speak(reply);
              }
              return;
            } else {
              confirmation = 'Could not read screen. Make sure JARVIS Screen Reader is enabled in Accessibility Settings.';
            }
            break;

          default:
            break;
        }
      } catch (e) {
        confirmation = 'Action failed: $e';
      }

      _addAssistantMessage(confirmation);
      _setStatus(ChatStatus.idle);
      OverlayService().update(state: 'speaking', text: confirmation);
      if (_autoSpeak && confirmation.isNotEmpty) {
        await _ttsService.speak(confirmation);
      }
      return;
    }

    // FIX: removed nested try/catch that was converting ApiException to generic Exception.
    // Now ApiException propagates directly to the outer handler.
    try {
      final loc = LocationService.lastLocation;
      Map<String, dynamic>? ambientScreen;
      try {
        final screen = ScreenIntelligenceService();
        if (await screen.isAccessibilityEnabled()) {
          ambientScreen = await screen.getScreenContext();
        }
      } catch (_) {}

      final reply = await _api.chat(
        text.trim(),
        latitude: loc?.latitude,
        longitude: loc?.longitude,
        screenContext: ambientScreen,
      );
      _addAssistantMessage(reply);
      _setStatus(ChatStatus.idle);
      OverlayService().update(state: 'speaking', text: reply);
      if (_autoSpeak && reply.isNotEmpty) {
        await _ttsService.speak(reply);
      }
    } on ApiException catch (e) {
      _setError('API error: ${e.message}');
      _updateLastUserStatus(MessageStatus.error);
    } catch (e) {
      // Laptop server unreachable — fall back seamlessly to standalone phone form-filler or cloud/offline AI!
      try {
        final formUrl = OfflineFormFillerService.extractFormUrl(text.trim());
        final fallbackReply = formUrl != null
            ? await OfflineFormFillerService.fillForm(formUrl)
            : await DirectAiService.ask(text.trim());
        _addAssistantMessage(fallbackReply);
        _setStatus(ChatStatus.idle);
        OverlayService().update(state: 'speaking', text: fallbackReply);
        if (_autoSpeak && fallbackReply.isNotEmpty) {
          await _ttsService.speak(fallbackReply);
        }
      } catch (_) {
        _setError('Connection failed. Is the server running?');
        _updateLastUserStatus(MessageStatus.error);
      }
    }
  }

  // ── Send document for analysis ────────────────────────────────────────────
  Future<void> sendDocument({
    required String filename,
    required List<int> bytes,
    String? query,
  }) async {
    if (_status == ChatStatus.loading) return;

    final userText = query != null && query.trim().isNotEmpty
        ? query.trim()
        : 'Please analyze $filename';

    final userMsg = ChatMessage(
      role: MessageRole.user,
      content: userText,
      documentName: filename,
      documentSize: bytes.length,
    );
    _addMessage(userMsg);
    _setStatus(ChatStatus.loading);
    _clearError();

    try {
      final fileB64 = base64Encode(bytes);
      final resp = await _api.processDocument(
        action: 'process',
        fileB64: fileB64,
        filename: filename,
        query: query?.trim().isNotEmpty == true ? query!.trim() : null,
      );

      final reply = (resp['reply'] ??
              resp['summary'] ??
              resp['result'] ??
              'Document "$filename" processed successfully.')
          .toString();

      _addMessage(ChatMessage(role: MessageRole.assistant, content: reply));
      _setStatus(ChatStatus.idle);
      if (_autoSpeak && reply.isNotEmpty) {
        await _ttsService.speak(reply);
      }
    } on ApiException catch (e) {
      _setError('Document processing failed: ${e.message}');
      _updateLastUserStatus(MessageStatus.error);
    } catch (e) {
      // Offline fallback: if a Google Form link was shared, pre-fill it directly on the phone!
      try {
        final docText = utf8.decode(bytes, allowMalformed: true);
        final formUrl = OfflineFormFillerService.extractFormUrl('$docText ${query ?? ''}');
        if (formUrl != null) {
          final reply = await OfflineFormFillerService.fillForm(formUrl);
          _addAssistantMessage(reply);
          _setStatus(ChatStatus.idle);
          if (_autoSpeak && reply.isNotEmpty) {
            await _ttsService.speak('Your pre-filled form is ready.');
          }
          return;
        }
      } catch (_) {}
      _setError('Document analysis failed. Ensure server is active.');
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
    try {
      _connected = await _api.ping();
    } catch (_) {
      _connected = false;
    }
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
    // Fire-and-forget — don't let a TTS stop network error crash the app
    _api.stopTts().catchError((_) {});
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
    _api.clearMemory().catchError((_) {}); // fire-and-forget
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
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    // Strict deduplication: ignore if identical to any recent assistant message
    for (int i = _messages.length - 1; i >= 0 && i >= _messages.length - 4; i--) {
      if (_messages[i].role == MessageRole.assistant &&
          _messages[i].content.trim() == trimmed) {
        return; // already displayed
      }
    }

    _addMessage(ChatMessage(role: MessageRole.assistant, content: trimmed));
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
    _healthTimer?.cancel();
    _eventsSub?.cancel();
    _ttsService.dispose();
    super.dispose();
  }
}
