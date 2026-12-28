import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import '../providers/chat_provider.dart';
import '../providers/voice_provider.dart';
import '../services/jarvis_api.dart';
import '../screens/device_pairing_screen.dart';
import '../screens/docs_tab.dart';
import '../screens/emergency_lockdown_screen.dart';
import '../screens/screen_control_screen.dart';
import '../screens/phone_context_screen.dart';
import '../screens/quick_contacts_screen.dart';
import '../screens/glyph_matrix_screen.dart';
import '../services/native_bridge.dart';
import '../models/battery_info.dart';
import '../models/device_info.dart';
import '../services/glyph_service.dart';
import '../theme/app_theme.dart';
import '../widgets/chat_list.dart';
import '../widgets/astra_bottom_dock.dart';
import '../widgets/status_bar_widget.dart';
import '../widgets/astra_mark.dart';
import '../widgets/hands_free_controls_sheet.dart';
import '../services/location_service.dart';
import '../services/porcupine_service.dart';
import '../services/free_wake_word_service.dart';
import '../services/overlay_service.dart';
import '../services/biometric_service.dart';
import '../services/diagnostic_service.dart';
import '../screens/diagnostics_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin, WidgetsBindingObserver {
  final ScrollController _scrollController = ScrollController();
  late AnimationController _headerAnim;
  bool _showChat = false;
  int _selectedTab = 0;
  bool _isLockdownActive = false;

  // Keep a reference so we can remove the listener in dispose()
  ChatProvider? _chatProviderRef;
  void Function()? _chatListener;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppTheme.bgDeep,
    ));

    _headerAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..forward();

    // Query on-device GPS to warm up location cache
    LocationService.getCurrentLocation();

    // Wire voice results, Wake-Word KWS (Porcupine / Free Native VAD), & check lockdown status
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final voiceProvider = context.read<VoiceProvider>();
      final chatProvider  = context.read<ChatProvider>();
      final api           = context.read<JarvisApi>();
      final porcupine     = PorcupineService();
      final freeWakeWord  = FreeWakeWordService();

      // Initialize central diagnostics engine
      DiagnosticService().init(serverUrl: api.baseUrl);
      await voiceProvider.loadLanguagePreference();
      _initShareChannel(chatProvider);

      // Initialize Picovoice Porcupine Ultra-Low-Power Wake-Word Engine
      await porcupine.init();

      // Unified wake-word trigger handler
      Future<void> onWakeTriggered(String source) async {
        debugPrint('[HomeScreen] Wake-word detected via $source!');
        if (!mounted) return;

        // Stage 3: Immediate hardware haptic + Glyph pulse feedback
        await GlyphService().setState(JarvisGlyphState.listening);
        HapticFeedback.mediumImpact();

        // Release hardware microphone so Android SpeechRecognizer has exclusive access
        await porcupine.stop();
        await freeWakeWord.stop();

        // Stage 4: Trigger on-device speech recognition for the user query
        voiceProvider.unpause();
        await voiceProvider.listenOnDevice();
      }

      // Porcupine wake-word callback
      porcupine.onWakeWord = () => onWakeTriggered('Porcupine');

      // Free Wake-Word (native 16kHz AudioRecord VAD + one-shot verification) callback
      freeWakeWord.onWakeWord = (keyword) => onWakeTriggered('Free KWS ($keyword)');

      // Start the appropriate wake-word detector:
      // If Porcupine has an active key, prioritize ARM DSP micro-kernel;
      // otherwise, start the zero-cost free native VAD detector.
      if (porcupine.isInitialized) {
        await porcupine.start();
      } else {
        await freeWakeWord.start(serverUrl: api.baseUrl);
      }

      // When STT listening completes, times out, or errors out: resume Wake-Word detector
      voiceProvider.onListeningStopped = () async {
        if (!mounted) return;
        final chat = context.read<ChatProvider>();
        if (!chat.isSpeaking && !chat.isLoading) {
          if (porcupine.isInitialized) {
            await porcupine.start();
          } else {
            await freeWakeWord.start(serverUrl: api.baseUrl);
          }
        }
      };

      // On-device STT: when transcript arrives, send to brain & TTS the reply
      voiceProvider.onVoiceTranscript = (transcript) async {
        if (transcript.isNotEmpty) {
          final cleaned = VoiceProvider.cleanWakeWord(transcript);
          _scrollToBottom();
          await chatProvider.sendMessage(cleaned);
          voiceProvider.markDone();
        } else {
          voiceProvider.markDone();
        }
      };

      // Server wake word detected (via SSE from PC or network)
      chatProvider.onWakeTriggered = () async {
        // Never kill background WakeWordService or invoke paused SpeechRecognizer when app is in background!
        final lifecycle = WidgetsBinding.instance.lifecycleState;
        if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
          debugPrint('[HomeScreen] Ignoring SSE wake event while app is in background ($lifecycle)');
          return;
        }
        debugPrint('[HomeScreen] Wake event received from server in foreground! Starting on-device listening');
        if (mounted) {
          await porcupine.stop();
          await freeWakeWord.stop();
          voiceProvider.unpause();
          if (!voiceProvider.isActive) {
            await voiceProvider.listenOnDevice();
          }
        }
      };

      // Wire hands-free toggle from voice/chat commands
      chatProvider.onToggleHandsFree = (enabled) {
        voiceProvider.setHandsFree(enabled);
      };

      // Wire emergency lockdown navigation
      chatProvider.onLockdownTriggered = () {
        if (mounted) {
          setState(() => _isLockdownActive = true);
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EmergencyLockdownScreen(api: api),
            ),
          ).then((_) => _refreshLockdownState());
        }
      };

      // Seamless hands-free dialogue: when JARVIS finishes speaking
      chatProvider.onSpeechFinished = () async {
        final lastMsg = chatProvider.messages.isNotEmpty
            ? chatProvider.messages.last.content.toLowerCase()
            : '';
        final wasFarewell = lastMsg.contains('goodbye') || lastMsg.contains('standby');
        if (wasFarewell) {
          await GlyphService().turnOff();
          await voiceProvider.cancel();
          // User said bye: resume wake-word engine so user can say "Jarvis" again anytime
          if (porcupine.isInitialized) {
            await porcupine.start();
          } else {
            await freeWakeWord.start();
          }
          return;
        }

        // Normal response finished: turn off Glyph LEDs cleanly and resume Wake-Word engine
        await GlyphService().turnOff();
        unawaited(OverlayService().hide(delayMs: 2800));
        if (mounted) {
          if (porcupine.isInitialized) {
            await porcupine.start();
          } else {
            await freeWakeWord.start();
          }
        }
      };

      // Legacy server-side STT callback (fallback)
      voiceProvider.onVoiceResult = (transcript, reply) {
        chatProvider.handleVoiceListen(transcript, reply);
        if (!_showChat && transcript.isNotEmpty) {
          setState(() => _showChat = true);
        }
        _scrollToBottom();
      };

      // Auto-scroll when new messages arrive + monitor Voice Barge-in during speech
      _chatProviderRef = chatProvider;
      bool lastSpeaking = false;
      _chatListener = () {
        if (_showChat) _scrollToBottom();
        final isSpeaking = chatProvider.isSpeaking;
        if (isSpeaking != lastSpeaking) {
          lastSpeaking = isSpeaking;
          if (isSpeaking) {
            voiceProvider.startBargeInMonitor(() async {
              if (mounted) {
                await chatProvider.stopSpeaking();
                setState(() => _showChat = false);
                await voiceProvider.listenOnDevice();
              }
            });
          } else {
            voiceProvider.stopBargeInMonitor();
          }
        }
      };
      chatProvider.addListener(_chatListener!);

      // Check if mobile emergency lockdown is active
      final prefs = await SharedPreferences.getInstance();
      final isLockdown = prefs.getBool('emergency_lockdown_active') ?? false;
      if (mounted) {
        setState(() => _isLockdownActive = isLockdown);
      }
      if (isLockdown && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => EmergencyLockdownScreen(api: api),
          ),
        ).then((_) => _refreshLockdownState());
      }
    });
  }

  Future<void> _refreshLockdownState() async {
    final prefs = await SharedPreferences.getInstance();
    final isLockdown = prefs.getBool('emergency_lockdown_active') ?? false;
    if (mounted) {
      setState(() => _isLockdownActive = isLockdown);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _chatProviderRef?.setAppInForeground(false);
      debugPrint('[HomeScreen] App in background — paused server polling, ensuring Background Foreground Service is listening');
      FreeWakeWordService().startService();
    } else if (state == AppLifecycleState.resumed) {
      _chatProviderRef?.setAppInForeground(true);
      debugPrint('[HomeScreen] App resumed — ensuring Wake-Word KWS active');
      if (PorcupineService().isInitialized) {
        PorcupineService().start();
      } else {
        FreeWakeWordService().start();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Remove the chat listener to prevent memory leaks and setState-after-dispose
    if (_chatListener != null) {
      _chatProviderRef?.removeListener(_chatListener!);
    }
    _scrollController.dispose();
    _headerAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      body: Stack(
        children: [
          const _AppBackground(),
          Column(
            children: [
              if (_isLockdownActive) _buildLockdownBanner(),
              Expanded(
                child: IndexedStack(
                  index: _selectedTab,
                  children: [
                    _buildTalkTab(),
                    const DocsTab(),
                    const DevicePairingScreen(),
                    _buildSettingsTab(),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: AstraBottomDock(
        selectedTab: _selectedTab,
        onSelectTab: (idx) => setState(() => _selectedTab = idx),
        onMicTap: () => _handleMicAction(
          context.read<ChatProvider>(),
          context.read<VoiceProvider>(),
        ),
        onMessageSent: _scrollToBottom,
      ),
    );
  }

  Widget _buildLockdownBanner() {
    final api = context.read<JarvisApi>();
    return Material(
      color: Colors.redAccent.shade700,
      elevation: 4,
      child: SafeArea(
        bottom: false,
        child: InkWell(
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => EmergencyLockdownScreen(api: api),
              ),
            ).then((_) => _refreshLockdownState());
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'EMERGENCY LOCKDOWN ACTIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                      Text(
                        'Tap to enter recovery code or verify biometric to lift',
                        style: TextStyle(color: Colors.white70, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'RECOVER',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTalkTab() {
    return SafeArea(
      child: Column(
        children: [
          _buildTopBar(),
          const StatusBarWidget(),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragEnd: (details) {
                if ((details.primaryVelocity ?? 0) < -280) {
                  _showHistorySheet();
                }
              },
              child: Consumer2<ChatProvider, VoiceProvider>(
                builder: (context, chat, voice, _) {
                  return _buildTalkCenter(chat, voice);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Top bar ────────────────────────────────────────────────────────────────
  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppTheme.bgSurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderGlow),
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: AppTheme.textPrimary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'ASTRA',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.2,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ).animate(controller: _headerAnim).fadeIn().slideX(begin: -0.15),

          const Spacer(),

          // One-tap Tamil / English language toggle
          Consumer<VoiceProvider>(
            builder: (_, voice, __) {
              final isTa = voice.isTamil;
              return GestureDetector(
                onTap: () => voice.toggleLanguage(),
                child: Container(
                  margin: const EdgeInsets.only(right: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    color: isTa ? AppTheme.accentAmber.withOpacity(0.16) : AppTheme.bgSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isTa ? AppTheme.accentAmber.withOpacity(0.6) : AppTheme.borderGlow,
                    ),
                  ),
                  child: Text(
                    isTa ? 'தமிழ்' : 'EN',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isTa ? AppTheme.accentAmber : AppTheme.textPrimary,
                    ),
                  ),
                ),
              );
            },
          ),

          // Wake-word status badge -> Diagnostics
          Consumer2<PorcupineService, FreeWakeWordService>(
            builder: (_, porcupine, freeWake, __) {
              final active = porcupine.isListening || freeWake.isListening;
              return GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DiagnosticsScreen()),
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: active
                        ? AppTheme.accentGreen.withOpacity(0.14)
                        : AppTheme.bgSurface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: active
                          ? AppTheme.accentGreen.withOpacity(0.45)
                          : AppTheme.borderGlow,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        active ? Icons.sensors_rounded : Icons.sensors_off_rounded,
                        size: 14,
                        color: active ? AppTheme.accentGreen : AppTheme.textSecondary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        active ? 'Ready' : 'Standby',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: active ? AppTheme.accentGreen : AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(width: 6),
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => HandsFreeControlsSheet.show(context),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppTheme.bgSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderGlow),
              ),
              child: const Icon(
                Icons.tune_rounded,
                size: 16,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  AstraVisualState _resolveVisualState(ChatProvider chat, VoiceProvider voice) {
    if (voice.isListening || voice.isProcessing) {
      return AstraVisualState.listening;
    }
    if (chat.isLoading) {
      return AstraVisualState.thinking;
    }
    if (chat.isSpeaking) {
      return AstraVisualState.speaking;
    }
    final statusStr = '${chat.systemStatus['ai_mode'] ?? ''} ${chat.errorMessage ?? ''}'.toLowerCase();
    final quotaFlag = chat.systemStatus['quota_hit'] == true ||
        statusStr.contains('quota') ||
        statusStr.contains('rate limit') ||
        statusStr.contains('429');
    if (quotaFlag) {
      return AstraVisualState.quotaHit;
    }
    if (!chat.connected || chat.systemStatus['ai_mode'] == 'offline') {
      return AstraVisualState.offlineFallback;
    }
    return AstraVisualState.idle;
  }

  Widget _buildTalkCenter(ChatProvider chat, VoiceProvider voice) {
    final visualState = _resolveVisualState(chat, voice);

    return Column(
      children: [
        const Spacer(flex: 2),

        // Center ASTRA mark (tap to toggle mic)
        AstraMark(
          state: visualState,
          amplitude: voice.amplitude,
          size: 210,
          onTap: () => _handleMicAction(chat, voice),
        ),

        const SizedBox(height: 18),

        // Explicit state / failure pill
        _buildStatePill(visualState, voice),

        if (voice.partialText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
            child: Text(
              '"${voice.partialText}"',
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 15,
                fontStyle: FontStyle.italic,
              ),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),

        const Spacer(flex: 2),

        // Last reply short card + swipe-up history cue
        _buildLastReplyCard(chat),

        const SizedBox(height: 10),
      ],
    );
  }

  Widget _buildStatePill(AstraVisualState state, VoiceProvider voice) {
    String label;
    Color color;
    IconData icon;

    switch (state) {
      case AstraVisualState.listening:
        label = voice.isTamil ? 'கேட்கிறேன்...' : 'Listening...';
        color = AppTheme.accentCyan;
        icon = Icons.graphic_eq_rounded;
        break;
      case AstraVisualState.thinking:
        label = voice.isTamil ? 'சிந்திக்கிறேன்...' : 'Thinking...';
        color = AppTheme.accentPurple;
        icon = Icons.auto_awesome;
        break;
      case AstraVisualState.speaking:
        label = voice.isTamil ? 'பேசுகிறேன்...' : 'Speaking...';
        color = AppTheme.accentGreen;
        icon = Icons.volume_up_rounded;
        break;
      case AstraVisualState.quotaHit:
        label = 'API Quota Hit • Offline Fallback';
        color = AppTheme.accentAmber;
        icon = Icons.warning_amber_rounded;
        break;
      case AstraVisualState.offlineFallback:
        label = 'Offline Fallback Mode';
        color = AppTheme.accentAmber;
        icon = Icons.cloud_off_rounded;
        break;
      case AstraVisualState.idle:
        label = voice.isTamil ? '"Hey Astra" எனக் கூறவும்' : 'Say "Hey Astra" or tap star';
        color = AppTheme.textSecondary;
        icon = Icons.mic_none_rounded;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLastReplyCard(ChatProvider chat) {
    final lastAssistant = chat.messages.where((m) => !m.isUser).lastOrNull;
    final hasHistory = chat.messages.isNotEmpty;

    if (lastAssistant == null && !hasHistory) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(
          'Voice-first • Swipe up for history',
          style: TextStyle(
            color: AppTheme.textHint.withOpacity(0.8),
            fontSize: 12,
          ),
        ),
      );
    }

    final displayText = lastAssistant?.content ?? chat.messages.last.content;

    return GestureDetector(
      onTap: _showHistorySheet,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          color: AppTheme.bgCard.withOpacity(0.92),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppTheme.borderGlow),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.auto_awesome, size: 13, color: AppTheme.accentAmber),
                const SizedBox(width: 6),
                const Text(
                  'LAST REPLY',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.1,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const Spacer(),
                Row(
                  children: [
                    const Icon(Icons.keyboard_arrow_up_rounded,
                        size: 16, color: AppTheme.textHint),
                    Text(
                      'History (${chat.messages.length})',
                      style: const TextStyle(fontSize: 11, color: AppTheme.textHint),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              displayText,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 13.5,
                height: 1.4,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  void _showHistorySheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        minChildSize: 0.45,
        maxChildSize: 0.94,
        expand: false,
        builder: (_, sheetCtrl) => Consumer<ChatProvider>(
          builder: (_, chat, __) => Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.borderGlow,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                child: Row(
                  children: [
                    const Text(
                      'Conversation History',
                      style: TextStyle(
                        color: AppTheme.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    if (chat.messages.isNotEmpty)
                      TextButton.icon(
                        onPressed: () {
                          chat.clearConversation();
                          Navigator.pop(context);
                        },
                        icon: const Icon(Icons.delete_outline_rounded, size: 17),
                        label: const Text('Clear'),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1, color: AppTheme.divider),
              Expanded(
                child: chat.messages.isEmpty
                    ? const Center(
                        child: Text(
                          'No messages yet. Say "Hey Astra" to start.',
                          style: TextStyle(color: AppTheme.textSecondary),
                        ),
                      )
                    : ChatList(
                        messages: chat.messages,
                        scrollController: _scrollController,
                        onSpeak: (msg) => chat.speakMessage(msg),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleMicAction(ChatProvider chat, VoiceProvider voice) async {
    HapticFeedback.mediumImpact();
    if (chat.isSpeaking) {
      await chat.stopSpeaking();
      if (PorcupineService().isInitialized) {
        await PorcupineService().start();
      }
      return;
    }
    if (voice.isActive) {
      await voice.userToggleListening();
      if (PorcupineService().isInitialized) {
        await PorcupineService().start();
      } else {
        await FreeWakeWordService().start();
      }
    } else {
      await PorcupineService().stop();
      await FreeWakeWordService().stop();
      await voice.userToggleListening();
    }
  }

  Future<void> _initShareChannel(ChatProvider chatProvider) async {
    const channel = MethodChannel('com.jarvis.flutter/share');

    Future<void> handlePayload(dynamic raw) async {
      if (raw is! Map) return;
      final name = raw['name']?.toString() ?? 'shared_document';
      final bytesRaw = raw['bytes'];
      if (bytesRaw is List<int> && bytesRaw.isNotEmpty) {
        if (mounted) setState(() => _selectedTab = 1);
        await chatProvider.sendDocument(filename: name, bytes: bytesRaw);
      }
    }

    channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedFile') {
        await handlePayload(call.arguments);
      }
    });

    try {
      final initial = await channel.invokeMethod('getInitialSharedFile');
      if (initial != null) {
        await handlePayload(initial);
      }
    } catch (_) {}
  }

  Widget _buildSettingsTab() {
    return SafeArea(
      child: SettingsSheet(
        rootNavigator: Navigator.of(context),
      ),
    );
  }
}

// ── Static background — extracted to const widget to avoid rebuilds ──────────
class _AppBackground extends StatelessWidget {
  const _AppBackground();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: AppTheme.bgGradient,
      ),
      child: Stack(
        children: [
          // Ambient glow top-left
          Positioned(
            top: -100,
            left: -100,
            child: Container(
              width: 350,
              height: 350,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppTheme.accentBlue.withOpacity(0.08),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          // Ambient glow bottom-right
          Positioned(
            bottom: -80,
            right: -80,
            child: Container(
              width: 280,
              height: 280,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppTheme.accentPurple.withOpacity(0.06),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsSheet extends StatefulWidget {
  /// FIX: receive a stable root Navigator so we can push routes after pop()
  /// without hitting "Navigator not in scope" from the sheet's ephemeral context.
  final NavigatorState rootNavigator;
  final ScrollController? scrollController;

  const SettingsSheet({
    super.key,
    required this.rootNavigator,
    this.scrollController,
  });

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final TextEditingController _hostCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController();
  final TextEditingController _picovoiceCtrl = TextEditingController();
  final TextEditingController _groqKeyCtrl = TextEditingController();
  final TextEditingController _geminiKeyCtrl = TextEditingController();
  bool _saving = false;
  bool _savingKey = false;
  bool _savingCloudKeys = false;
  BatteryInfo? _batteryInfo;
  DeviceInfo? _deviceInfo;
  bool _torchOn = false;
  String _aiMode = 'hybrid'; // 'hybrid' | 'groq' | 'gemini' | 'offline'

  @override
  void initState() {
    super.initState();
    _loadSavedHost();
    _loadSavedKey();
    _loadAiMode();
    _loadNativeHardwareInfo();
  }

  Future<void> _loadAiMode() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('astra_ai_mode');
    _groqKeyCtrl.text = prefs.getString('astra_groq_api_key') ?? '';
    _geminiKeyCtrl.text = prefs.getString('astra_gemini_api_key') ?? '';
    if (saved != null && mounted) {
      setState(() => _aiMode = saved);
    }
  }

  Future<void> _saveCloudKeys() async {
    HapticFeedback.selectionClick();
    setState(() => _savingCloudKeys = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('astra_groq_api_key', _groqKeyCtrl.text.trim());
    await prefs.setString('astra_gemini_api_key', _geminiKeyCtrl.text.trim());
    if (mounted) {
      setState(() => _savingCloudKeys = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Standalone Cloud AI keys saved!')),
      );
    }
  }

  Future<void> _setAiMode(String mode) async {
    HapticFeedback.selectionClick();
    setState(() => _aiMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('astra_ai_mode', mode);
  }

  void _loadSavedKey() {
    final key = PorcupineService().accessKey ?? '';
    _picovoiceCtrl.text = key;
  }

  Future<void> _loadNativeHardwareInfo() async {
    final bridge = NativeBridge();
    final batt = await bridge.getBatteryInfo();
    final dev = await bridge.getDeviceInfo();
    final torch = await bridge.getFlashlightState();
    if (mounted) {
      setState(() {
        _batteryInfo = batt;
        _deviceInfo = dev;
        _torchOn = torch['is_on'] == true;
      });
    }
  }

  Future<void> _loadSavedHost() async {
    final prefs = await SharedPreferences.getInstance();
    final host = prefs.getString('server_host') ?? '127.0.0.1';
    final port = prefs.getInt('server_port') ?? 7890;
    if (mounted) {
      _hostCtrl.text = host;
      _portCtrl.text = port.toString();
    }
  }

  Future<void> _saveAndReconnect() async {
    final host = _hostCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 7890;
    if (host.isEmpty) return;

    setState(() => _saving = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server_host', host);
    await prefs.setInt('server_port', port);

    if (mounted) {
      // FIX: update the LIVE JarvisApi instance's baseUrl so the current session
      // immediately starts hitting the new server address — no restart required.
      final api = context.read<JarvisApi>();
      api.updateBaseUrl(host, port);

      final chat = context.read<ChatProvider>();
      await chat.refreshStatus();
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(chat.connected
              ? '✅ Connected to $host:$port'
              : '❌ Could not reach $host:$port — is JARVIS running?'),
          backgroundColor: chat.connected
              ? AppTheme.accentGreen.withOpacity(0.85)
              : Colors.redAccent,
        ),
      );
    }
  }

  void _showVoiceEnrollDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        bool enrolling = false;
        String? status;

        Future<void> recordAndEnroll({
          required void Function(void Function()) setDialogState,
          required String variation,
          required String label,
        }) async {
          setDialogState(() {
            enrolling = true;
            status = '🎙️ Initializing mic for $label...';
          });

          final recorder = AudioRecorder();
          try {
            await FreeWakeWordService().stop();
            await PorcupineService().stop();

            final hasPerm = await recorder.hasPermission();
            if (!hasPerm) {
              setDialogState(() {
                enrolling = false;
                status = '❌ Microphone permission denied.';
              });
              return;
            }

            final tempDir = await getTemporaryDirectory();
            final wavPath = '${tempDir.path}/voice_signature_${variation}_${DateTime.now().millisecondsSinceEpoch}.wav';

            await recorder.start(
              const RecordConfig(
                encoder: AudioEncoder.wav,
                sampleRate: 16000,
                numChannels: 1,
              ),
              path: wavPath,
            );

            for (int sec = 3; sec > 0; sec--) {
              if (!dialogCtx.mounted) break;
              setDialogState(() {
                status = '🎙️ Recording $label... Speak now! (${sec}s)';
              });
              await Future.delayed(const Duration(seconds: 1));
            }

            final recordedPath = await recorder.stop();
            await recorder.dispose();

            if (recordedPath == null || !File(recordedPath).existsSync()) {
              setDialogState(() {
                enrolling = false;
                status = '❌ Recording failed: file empty';
              });
              return;
            }

            setDialogState(() {
              status = '⚡ Extracting anatomical voiceprint ($label)...';
            });

            final bytes = await File(recordedPath).readAsBytes();
            final b64 = base64Encode(bytes);
            final api = context.read<JarvisApi>();
            final res = await api.enrollVoiceSignature(
              name: 'Owner',
              code: '01001011',
              audioBase64: b64,
              variation: variation,
            );

            setDialogState(() {
              enrolling = false;
              status = res['success'] == true
                  ? '✅ $label enrolled! Biometric profile updated.'
                  : '❌ Enrollment failed: ${res['message'] ?? res['error']}';
            });
          } catch (e) {
            try { await recorder.cancel(); await recorder.dispose(); } catch (_) {}
            setDialogState(() {
              enrolling = false;
              status = '❌ Enrollment error: $e';
            });
          } finally {
            FreeWakeWordService().start();
          }
        }

        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: AppTheme.bgElevated,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Row(
                children: [
                  Icon(Icons.record_voice_over_rounded, color: AppTheme.accentCyan),
                  SizedBox(width: 10),
                  Text('Voice Signature', style: TextStyle(color: AppTheme.textPrimary, fontSize: 16)),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Biological Voice Signature — Invariant to Colds & Pitch Shifts.\n\n'
                    'JARVIS captures your anatomical vocal tract geometry so it identifies you even with nasal congestion, hoarseness, or a cold.\n\n'
                    'Speak naturally:\n'
                    '👉 "Hey Jarvis, this is my voice signature."',
                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5, height: 1.4),
                  ),
                  if (status != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      status!,
                      style: TextStyle(
                        color: status!.startsWith('✅') ? AppTheme.accentGreen : Colors.orangeAccent,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: enrolling ? null : () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel', style: TextStyle(color: AppTheme.textHint)),
                ),
                // Enroll Baseline / Normal Voice
                ElevatedButton.icon(
                  onPressed: enrolling
                      ? null
                      : () async {
                          await recordAndEnroll(
                            setDialogState: setDialogState,
                            variation: 'baseline',
                            label: 'Normal Voice',
                          );
                        },
                  icon: enrolling
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                      : const Icon(Icons.mic_rounded, size: 16),
                  label: Text(enrolling ? 'Recording...' : 'Record Normal (3.5s)'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentCyan,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                // Enroll Cold / Congested Variation
                OutlinedButton.icon(
                  onPressed: enrolling
                      ? null
                      : () async {
                          await recordAndEnroll(
                            setDialogState: setDialogState,
                            variation: 'cold_congested',
                            label: 'Cold / Hoarse Voice',
                          );
                        },
                  icon: const Icon(Icons.healing_rounded, size: 15, color: Colors.orangeAccent),
                  label: const Text('Add Cold/Hoarse Variation', style: TextStyle(color: Colors.orangeAccent, fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.orangeAccent, width: 0.8),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _picovoiceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatProvider>();
    final voice = context.watch<VoiceProvider>();

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      children: [
        Text(
          'Settings',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
        ),
        const SizedBox(height: 18),

        // ── AI Mode ────────────────────────────────────────────────────────
        const Text(
          'AI BRAIN MODE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in const [
              ('hybrid', 'Hybrid'),
              ('groq', 'Groq'),
              ('gemini', 'Gemini'),
              ('offline', 'Offline'),
            ])
              ChoiceChip(
                label: Text(m.$2),
                selected: _aiMode == m.$1,
                selectedColor: AppTheme.accentBlue.withOpacity(0.28),
                backgroundColor: AppTheme.bgCard,
                labelStyle: TextStyle(
                  color: _aiMode == m.$1 ? AppTheme.textPrimary : AppTheme.textSecondary,
                  fontWeight: _aiMode == m.$1 ? FontWeight.w600 : FontWeight.w400,
                ),
                side: BorderSide(
                  color: _aiMode == m.$1 ? AppTheme.accentBlue : AppTheme.borderGlow,
                ),
                onSelected: (_) => _setAiMode(m.$1),
              ),
          ],
        ),
        const SizedBox(height: 18),

        // ── Standalone Cloud Mode (Works when Laptop is Off) ───────────────
        const Text(
          'STANDALONE CLOUD MODE (NO LAPTOP)',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Used automatically when your laptop server is offline.',
          style: TextStyle(fontSize: 12, color: AppTheme.textHint),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _groqKeyCtrl,
          obscureText: true,
          style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
          decoration: InputDecoration(
            labelText: 'Groq API Key (gsk_...)',
            labelStyle: const TextStyle(color: AppTheme.textHint, fontSize: 12),
            filled: true,
            fillColor: AppTheme.bgCard,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppTheme.borderGlow),
            ),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _geminiKeyCtrl,
          obscureText: true,
          style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
          decoration: InputDecoration(
            labelText: 'Gemini API Key (AIza...)',
            labelStyle: const TextStyle(color: AppTheme.textHint, fontSize: 12),
            filled: true,
            fillColor: AppTheme.bgCard,
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppTheme.borderGlow),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: ElevatedButton(
            onPressed: _savingCloudKeys ? null : _saveCloudKeys,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.accentBlue,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: Text(_savingCloudKeys ? 'Saving...' : 'Save Cloud Keys'),
          ),
        ),
        const SizedBox(height: 18),

        // ── Language & Voice ───────────────────────────────────────────────
        const Text(
          'VOICE & LANGUAGE',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: ChoiceChip(
                label: const Center(child: Text('English (en-IN)')),
                selected: !voice.isTamil,
                selectedColor: AppTheme.accentBlue.withOpacity(0.28),
                backgroundColor: AppTheme.bgCard,
                side: BorderSide(
                  color: !voice.isTamil ? AppTheme.accentBlue : AppTheme.borderGlow,
                ),
                onSelected: (_) => voice.setLanguage('en-IN'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ChoiceChip(
                label: const Center(child: Text('தமிழ் (ta-IN)')),
                selected: voice.isTamil,
                selectedColor: AppTheme.accentAmber.withOpacity(0.22),
                backgroundColor: AppTheme.bgCard,
                side: BorderSide(
                  color: voice.isTamil ? AppTheme.accentAmber : AppTheme.borderGlow,
                ),
                onSelected: (_) => voice.setLanguage('ta-IN'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        _SettingTile(
          icon: Icons.hearing_rounded,
          title: 'Hands-Free Dialogue',
          subtitle: 'Keep listening automatically after reply',
          trailing: Switch(
            value: voice.handsFreeMode,
            onChanged: (_) => voice.toggleHandsFree(),
            activeColor: AppTheme.accentBlue,
          ),
        ),

        // Auto-speak toggle
        _SettingTile(
          icon: Icons.record_voice_over_rounded,
          title: 'Auto-Speak Replies',
          subtitle: 'ASTRA reads responses aloud via on-device TTS',
          trailing: Switch(
            value: chat.autoSpeak,
            onChanged: (_) => chat.toggleAutoSpeak(),
            activeColor: AppTheme.accentBlue,
          ),
        ),

        const Divider(color: AppTheme.divider),


          // 100% Free Built-in Wake-Word Engine (Zero Account, Zero Key)
          Consumer<FreeWakeWordService>(
            builder: (context, freeWake, _) {
              final active = freeWake.isListening;
              return Container(
                margin: const EdgeInsets.symmetric(vertical: 6),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.bgElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: active ? AppTheme.accentGreen.withOpacity(0.5) : AppTheme.borderGlow,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.hearing_rounded,
                      color: active ? AppTheme.accentGreen : AppTheme.textHint,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Built-in Free Wake-Word',
                            style: TextStyle(
                              color: AppTheme.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            active
                                ? 'Active • Say "Astra", "Hey Astra"\nUltra-low-power VAD (<0.2% CPU) • Zero cost'
                                : 'Paused • Say "Astra" to wake',
                            style: TextStyle(
                              color: active ? AppTheme.accentGreen : AppTheme.textHint,
                              fontSize: 11,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: active
                            ? AppTheme.accentGreen.withOpacity(0.15)
                            : AppTheme.borderGlow,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        active ? 'ACTIVE' : 'READY',
                        style: TextStyle(
                          color: active ? AppTheme.accentGreen : AppTheme.textHint,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),

          // Optional Picovoice Porcupine Engine Override
          Consumer<PorcupineService>(
            builder: (context, porcupine, _) {
              final hasKey = porcupine.accessKey != null && porcupine.accessKey!.isNotEmpty;
              final isReady = porcupine.isInitialized;
              return Container(
                margin: const EdgeInsets.symmetric(vertical: 6),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.bgElevated,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isReady
                        ? AppTheme.accentGreen.withOpacity(0.5)
                        : (hasKey ? Colors.orangeAccent.withOpacity(0.5) : AppTheme.borderGlow),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.vpn_key_rounded,
                          color: isReady ? AppTheme.accentGreen : AppTheme.textHint,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Picovoice AccessKey (Optional Override)',
                                style: TextStyle(
                                  color: AppTheme.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                ),
                              ),
                              Text(
                                isReady
                                    ? 'Porcupine active on ARM efficiency cores'
                                    : (hasKey ? (porcupine.errorMessage ?? 'Key saved') : 'Optional: Not needed if using free built-in wake-word'),
                                style: TextStyle(
                                  color: isReady
                                      ? AppTheme.accentGreen
                                      : (hasKey ? Colors.orangeAccent : AppTheme.textHint),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isReady)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: AppTheme.accentGreen.withOpacity(0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'OVERRIDE',
                              style: TextStyle(
                                color: AppTheme.accentGreen,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _picovoiceCtrl,
                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 12),
                            decoration: InputDecoration(
                              hintText: 'Paste Picovoice AccessKey (optional)',
                              hintStyle: const TextStyle(color: AppTheme.textHint, fontSize: 11),
                              filled: true,
                              fillColor: AppTheme.bgDeep,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: AppTheme.borderGlow),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: AppTheme.borderGlow),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(color: AppTheme.accentBlue),
                              ),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: _savingKey
                              ? null
                              : () async {
                                  setState(() => _savingKey = true);
                                  final key = _picovoiceCtrl.text.trim();
                                  final success = await porcupine.setAccessKey(key);
                                  if (mounted) {
                                    setState(() => _savingKey = false);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(success
                                            ? '✅ Picovoice JARVIS Wake-Word Activated!'
                                            : '❌ Failed: ${porcupine.errorMessage ?? "Invalid AccessKey"}'),
                                        backgroundColor: success
                                            ? AppTheme.accentGreen.withOpacity(0.85)
                                            : Colors.redAccent,
                                      ),
                                    );
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.accentBlue,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            minimumSize: Size.zero,
                          ),
                          child: _savingKey
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(color: Colors.black, strokeWidth: 2),
                                )
                              : const Text('Save', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),

          const Divider(color: AppTheme.divider),

          // Quick Contacts & Nicknames
          _SettingTile(
            icon: Icons.contact_phone_rounded,
            title: 'Quick Contacts & Nicknames',
            subtitle: 'Assign Mom, Dad, Sister, Brother & custom names for voice calling',
            trailing: const Icon(Icons.chevron_right_rounded, color: AppTheme.textHint),
            onTap: () {
              Navigator.pop(context);
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const QuickContactsScreen()),
              );
            },
          ),

          const Divider(color: AppTheme.divider),

          // Floating Assistant Bottom-Sheet Overlay
          Consumer<OverlayService>(
            builder: (context, overlay, _) {
              return _SettingTile(
                icon: Icons.picture_in_picture_alt_rounded,
                title: 'Floating Assistant Pop-Up',
                subtitle: overlay.hasPermission
                    ? (overlay.isEnabled ? 'Active • Siri/Gemini style overlay above apps' : 'Disabled • Tap switch to enable')
                    : 'Permission needed • Tap "Enable" to display over apps',
                trailing: overlay.hasPermission
                    ? Switch(
                        value: overlay.isEnabled,
                        onChanged: (val) => overlay.setEnabled(val),
                        activeColor: AppTheme.accentCyan,
                      )
                    : ElevatedButton(
                        onPressed: () async {
                          await overlay.requestPermission();
                          await Future.delayed(const Duration(seconds: 1));
                          await overlay.checkPermission();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.accentCyan,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          minimumSize: Size.zero,
                        ),
                        child: const Text('Enable', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                      ),
              );
            },
          ),

          const Divider(color: AppTheme.divider),

          // Native Biometric Security (Fingerprint & Face)
          _SettingTile(
            icon: Icons.fingerprint_rounded,
            title: 'Biometric Security (Fingerprint)',
            subtitle: 'Enforced for Laptop Shutdown, Emergency Lockdown & Financial Payments',
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.accentGreen.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'ENFORCED',
                style: TextStyle(
                  color: AppTheme.accentGreen,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            onTap: () async {
              final bio = BiometricService();
              final ok = await bio.authenticate(
                title: 'Biometric Verification Test',
                subtitle: 'Confirm your fingerprint to test sensor',
                description: 'Nothing Phone (2) In-Display Fingerprint Sensor',
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(ok
                        ? '✅ Biometric verified successfully!'
                        : '❌ Biometric verification cancelled or failed.'),
                    backgroundColor: ok ? AppTheme.accentGreen.withOpacity(0.9) : Colors.redAccent,
                  ),
                );
              }
            },
          ),

          const Divider(color: AppTheme.divider),

          // Owner Voice Signature (Voice ID Enrollment)
          _SettingTile(
            icon: Icons.record_voice_over_rounded,
            title: 'Owner Voice Signature',
            subtitle: 'Train JARVIS to ONLY wake to your voice (2D MFCC + DTW Biometrics)',
            trailing: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.accentCyan.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'ENROLL',
                style: TextStyle(
                  color: AppTheme.accentCyan,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            onTap: () => _showVoiceEnrollDialog(context),
          ),

          const Divider(color: AppTheme.divider),

          // Native Phone (Nothing Phone (2)) Status & Flashlight Control
          _SettingTile(
            icon: Icons.smartphone_rounded,
            title: _deviceInfo != null
                ? '${_deviceInfo!.manufacturer} ${_deviceInfo!.model}'
                : 'Native Hardware Bridge',
            subtitle: _batteryInfo != null
                ? '${_deviceInfo?.nothingOsVersion != null ? "Nothing OS ${_deviceInfo!.nothingOsVersion} • " : ""}'
                    'Battery: ${_batteryInfo!.percentage}% ${_batteryInfo!.isCharging ? "(Charging)" : ""}'
                : 'Hardware sensors, battery & torch active',
            trailing: IconButton(
              icon: Icon(
                _torchOn ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
                color: _torchOn ? AppTheme.accentGreen : AppTheme.textHint,
              ),
              tooltip: 'Toggle Flashlight',
              onPressed: () async {
                final newState = await NativeBridge().toggleFlashlight(on: !_torchOn);
                if (mounted) setState(() => _torchOn = newState);
              },
            ),
          ),

          const Divider(color: AppTheme.divider),


          // Nothing Phone (2) Glyph LED Interface Control
          _SettingTile(
            icon: Icons.lightbulb_circle_outlined,
            title: 'Nothing Glyph Interface',
            subtitle: GlyphService().isPhone2
                ? (GlyphService().isConnected ? 'Connected • 11 Zones • Tap for Studio' : 'Connecting to Glyph Proxy...')
                : 'Hardware Glyph Studio • Tap to Open',
            trailing: const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppTheme.textHint),
            onTap: () {
              Navigator.pop(context);
              widget.rootNavigator.push(
                MaterialPageRoute(
                  builder: (_) => const GlyphMatrixScreen(),
                ),
              );
            },
          ),

          const Divider(color: AppTheme.divider),


          // Server IP config
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.settings_ethernet_rounded,
                        color: AppTheme.accentBlue, size: 20),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text('PC Server Address',
                          style: TextStyle(color: AppTheme.textPrimary)),
                    ),
                    Icon(
                      chat.connected ? Icons.check_circle : Icons.error_outline,
                      color: chat.connected ? AppTheme.accentGreen : Colors.redAccent,
                      size: 18,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _hostCtrl,
                        style: const TextStyle(
                            color: AppTheme.textPrimary, fontSize: 13),
                        decoration: InputDecoration(
                          hintText: '192.168.137.1',
                          hintStyle: const TextStyle(
                              color: AppTheme.textHint, fontSize: 12),
                          labelText: 'IP Address',
                          labelStyle: const TextStyle(
                              color: AppTheme.textHint, fontSize: 12),
                          filled: true,
                          fillColor: AppTheme.bgElevated,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide:
                                const BorderSide(color: AppTheme.borderGlow),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide:
                                const BorderSide(color: AppTheme.borderGlow),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                                color: AppTheme.accentBlue),
                          ),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 10),
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 70,
                      child: TextField(
                        controller: _portCtrl,
                        style: const TextStyle(
                            color: AppTheme.textPrimary, fontSize: 13),
                        decoration: InputDecoration(
                          hintText: '7890',
                          labelText: 'Port',
                          labelStyle: const TextStyle(
                              color: AppTheme.textHint, fontSize: 12),
                          filled: true,
                          fillColor: AppTheme.bgElevated,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide:
                                const BorderSide(color: AppTheme.borderGlow),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide:
                                const BorderSide(color: AppTheme.borderGlow),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(
                                color: AppTheme.accentBlue),
                          ),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 10),
                        ),
                        keyboardType: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _saving ? null : _saveAndReconnect,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.accentBlue,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        minimumSize: Size.zero,
                      ),
                      child: _saving
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  color: Colors.black, strokeWidth: 2))
                          : const Text('Save',
                              style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Tip: Connect phone to PC hotspot, use 192.168.137.1',
                  style: TextStyle(
                      color: AppTheme.textHint.withOpacity(0.7),
                      fontSize: 10),
                ),
              ],
            ),
          ),

          const Divider(color: AppTheme.divider),


          // System status
          if (chat.systemStatus.isNotEmpty)
            _SettingTile(
              icon: Icons.memory_rounded,
              title: 'AI Mode',
              subtitle: chat.systemStatus['ai_mode']?.toString() ?? 'Unknown',
              trailing: const SizedBox.shrink(),
            ),

          const Divider(color: AppTheme.divider),


          // Phone screen context
          _SettingTile(
            icon: Icons.phone_android_rounded,
            title: 'Phone Screen Context',
            subtitle: 'Let JARVIS read your phone screen',
            trailing: const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppTheme.textHint),
            onTap: () {
              Navigator.pop(context);
              widget.rootNavigator.push(
                MaterialPageRoute(
                  builder: (_) => const PhoneContextScreen(),
                ),
              );
            },
          ),

          const Divider(color: AppTheme.divider),


          // Device management
          _SettingTile(
            icon: Icons.devices_rounded,
            title: 'Device Management',
            subtitle: 'Pair and manage connected devices',
            trailing: const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppTheme.textHint),
            onTap: () {
              Navigator.pop(context);
              widget.rootNavigator.push(
                MaterialPageRoute(
                  builder: (_) => const DevicePairingScreen(),
                ),
              );
            },
          ),

          const Divider(color: AppTheme.divider),


          // Screen control (PC)
          _SettingTile(
            icon: Icons.computer_rounded,
            title: 'PC Screen Control',
            subtitle: 'Let JARVIS see & click your PC screen',
            trailing: const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppTheme.textHint),
            onTap: () {
              Navigator.pop(context);
              // FIX: use the stable rootNavigator captured before the sheet opened
              widget.rootNavigator.push(
                MaterialPageRoute(
                  builder: (_) => const ScreenControlScreen(),
                ),
              );
            },
          ),

          const Divider(color: AppTheme.divider),

          // Diagnostics & System Logs
          _SettingTile(
            icon: Icons.monitor_heart_rounded,
            title: 'Diagnostics & System Logs',
            subtitle: 'Real-time logs, mic status, & self-rectification',
            trailing: const Icon(Icons.arrow_forward_ios_rounded,
                size: 14, color: AppTheme.textHint),
            onTap: () {
              Navigator.pop(context);
              widget.rootNavigator.push(
                MaterialPageRoute(
                  builder: (_) => const DiagnosticsScreen(),
                ),
              );
            },
          ),

          const SizedBox(height: 24),
        ],
      );
  }
}

class _SettingTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  const _SettingTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: AppTheme.accentBlue),
      title: Text(title, style: const TextStyle(color: AppTheme.textPrimary)),
      subtitle: Text(subtitle,
          style:
              const TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
      trailing: trailing,
      onTap: onTap,
    );
  }
}
