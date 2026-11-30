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
import '../widgets/input_bar.dart';
import '../widgets/mic_button.dart';
import '../widgets/status_bar_widget.dart';
import '../widgets/jarvis_orb.dart';
import '../widgets/typing_indicator.dart';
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
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => EmergencyLockdownScreen(api: api),
            ),
          );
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
      if (isLockdown && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => EmergencyLockdownScreen(api: api),
          ),
        );
      }
    });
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
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      debugPrint('[HomeScreen] App in background — ensuring Background Foreground Service is listening');
      // Keep background Foreground Service running so saying "Hey Jarvis" wakes the phone anytime!
      FreeWakeWordService().startService();
    } else if (state == AppLifecycleState.resumed) {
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
          // Background gradient — extracted to const to avoid unnecessary rebuilds
          const _AppBackground(),

          // Main content
          SafeArea(
            child: Column(
              children: [
                // Top bar
                _buildTopBar(),

                // Status indicator
                const StatusBarWidget(),

                // Body — Unified Neural Grid & Scrollable Conversation Window
                Expanded(
                  child: Consumer2<ChatProvider, VoiceProvider>(
                    builder: (context, chat, voice, _) {
                      return _buildUnifiedBody(chat, voice);
                    },
                  ),
                ),

                // Input area
                _buildInputArea(),

                const SizedBox(height: 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Top bar ────────────────────────────────────────────────────────────────
  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          // JARVIS Logo + title
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [AppTheme.accentBlue, AppTheme.accentCyan],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.accentBlue.withOpacity(0.5),
                      blurRadius: 10,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: Colors.black,
                  size: 16,
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ASTRA',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 2,
                      foreground: Paint()
                        ..shader = const LinearGradient(
                          colors: [AppTheme.accentBlue, AppTheme.accentCyan],
                        ).createShader(const Rect.fromLTWH(0, 0, 70, 20)),
                    ),
                  ),
                  Text(
                    'AI Assistant',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      letterSpacing: 1.2,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ).animate(controller: _headerAnim).fadeIn().slideX(begin: -0.2),

          const Spacer(),

          // Wake-word status badge
          Consumer2<PorcupineService, FreeWakeWordService>(
            builder: (_, porcupine, freeWake, __) {
              final isPorcupine = porcupine.isListening;
              final isFree = freeWake.isListening;
              final active = isPorcupine || isFree;
              final label = isPorcupine
                  ? 'ARM KWS'
                  : (isFree ? 'KWS Free' : 'Standby');

              return GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DiagnosticsScreen()),
                ),
                child: Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: active
                        ? AppTheme.accentGreen.withOpacity(0.12)
                        : AppTheme.accentBlue.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: active
                          ? AppTheme.accentGreen.withOpacity(0.4)
                          : AppTheme.accentBlue.withOpacity(0.3),
                      width: 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        active ? Icons.sensors_rounded : Icons.sensors_off_rounded,
                        size: 12,
                        color: active ? AppTheme.accentGreen : AppTheme.accentBlue,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        label,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: active ? AppTheme.accentGreen : AppTheme.accentBlue,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          // Actions
          Row(
            children: [
              // Toggle chat/orb
              if (_showChat)
                _iconBtn(
                  Icons.home_rounded,
                  tooltip: 'Orb View',
                  onTap: () => setState(() => _showChat = false),
                ),

              // Phone screen context shortcut
              _iconBtn(
                Icons.phone_android_rounded,
                tooltip: 'Phone Screen',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const PhoneContextScreen()),
                ),
              ),

              // Clear chat
              Consumer<ChatProvider>(
                builder: (_, chat, __) => _iconBtn(
                  Icons.delete_outline_rounded,
                  tooltip: 'Clear',
                  onTap: chat.messages.isEmpty
                      ? null
                      : () {
                          chat.clearConversation();
                          setState(() => _showChat = false);
                        },
                ),
              ),

              // Hands-Free Dialogue Mode Toggle
              Consumer<VoiceProvider>(
                builder: (_, voice, __) => _iconBtn(
                  voice.handsFreeMode ? Icons.hearing_rounded : Icons.hearing_disabled_rounded,
                  tooltip: voice.handsFreeMode ? 'Hands-Free Dialogue: Active' : 'Hands-Free Dialogue: Off',
                  onTap: () {
                    voice.toggleHandsFree();
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          voice.handsFreeMode ? 'Hands-Free Continuous Voice: ON' : 'Hands-Free Continuous Voice: OFF',
                        ),
                        duration: const Duration(seconds: 2),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                ),
              ),

              // Settings
              _iconBtn(
                Icons.tune_rounded,
                tooltip: 'Settings',
                onTap: () => _showSettingsSheet(),
              ),
            ],
          ).animate(controller: _headerAnim).fadeIn().slideX(begin: 0.2),
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon, {String? tooltip, VoidCallback? onTap}) {
    return Tooltip(
      message: tooltip ?? '',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            child: Icon(
              icon,
              color: onTap == null
                  ? AppTheme.textHint.withOpacity(0.4)
                  : AppTheme.textSecondary,
              size: 19,
            ),
          ),
        ),
      ),
    );
  }

  // ── Orb / Welcome view ─────────────────────────────────────────────────────
  Widget _buildOrbView() {
    return Consumer2<ChatProvider, VoiceProvider>(
      builder: (context, chat, voice, _) {
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // Animated orb
            JarvisOrb(
              isListening: voice.isListening || voice.isProcessing,
              isSpeaking: chat.isSpeaking,
              isLoading: chat.isLoading,
              amplitude: voice.amplitude,
              aiMode: chat.systemStatus['ai_mode']?.toString() ?? 'cloud',
            ),

            const SizedBox(height: 32),

            // Greeting text
            Text(
              _getGreeting(chat),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppTheme.textSecondary,
                letterSpacing: 0.5,
              ),
              textAlign: TextAlign.center,
            ).animate().fadeIn(delay: 600.ms),

            const SizedBox(height: 8),

            // Hint
            Text(
              _getHint(voice, chat),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: AppTheme.textHint,
                letterSpacing: 0.3,
              ),
              textAlign: TextAlign.center,
            ).animate().fadeIn(delay: 800.ms),

            // Error
            if (voice.errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  voice.errorMessage!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ),

            if (chat.errorMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  chat.errorMessage!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                  textAlign: TextAlign.center,
                ),
              ),
          ],
        );
      },
    );
  }

  String _getGreeting(ChatProvider chat) {
    if (!chat.connected) return 'Server Offline';
    if (chat.isLoading) return 'Thinking...';
    if (chat.isSpeaking) return 'Speaking...';
    return 'How can I help you?';
  }

  String _getHint(VoiceProvider voice, ChatProvider chat) {
    if (!chat.connected) return 'Start the ASTRA server first';
    if (chat.isLoading) return 'Thinking...';
    if (chat.isSpeaking) return 'Speaking reply...';
    if (voice.partialText.isNotEmpty) return '"${voice.partialText}"';
    if (voice.isListening) return 'Listening for "Hey Astra" or speech...';
    if (voice.isProcessing) return 'Transcribing...';
    return 'Say "Hey Astra" or tap mic';
  }

  // ── Unified View: Dot Matrix Grid UP, Scrollable Chat DOWN ──────────────────
  Widget _buildUnifiedBody(ChatProvider chat, VoiceProvider voice) {
    if (chat.messages.isEmpty) {
      // Empty state: Welcoming central Orb view
      return _buildOrbView();
    }

    return Column(
      children: [
        // Live Neural Dot Matrix Grid Header Banner
        Container(
          margin: const EdgeInsets.only(left: 12, right: 12, top: 2, bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: AppTheme.bgCard.withOpacity(0.65),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppTheme.borderGlow),
          ),
          child: Row(
            children: [
              JarvisOrb(
                size: 92,
                isListening: voice.isListening || voice.isProcessing,
                isSpeaking: chat.isSpeaking,
                isLoading: chat.isLoading,
                amplitude: voice.amplitude,
                aiMode: chat.systemStatus['ai_mode']?.toString() ?? 'cloud',
                showBadge: false,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          chat.isLoading
                              ? 'THINKING...'
                              : chat.isSpeaking
                                  ? 'ASTRA SPEAKING'
                                  : voice.isListening
                                      ? 'LISTENING TO YOU'
                                      : 'NEURAL GRID ACTIVE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                            color: chat.isSpeaking
                                ? AppTheme.accentGreen
                                : voice.isListening
                                    ? AppTheme.accentBlue
                                    : chat.isLoading
                                        ? AppTheme.accentPurple
                                        : AppTheme.accentCyan,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${chat.messages.length} msgs',
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppTheme.textHint,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _getHint(voice, chat),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.textSecondary,
                        fontSize: 12,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Scrollable Chat area with today's conversation and context window
        Expanded(
          child: ChatList(
            messages: chat.messages,
            scrollController: _scrollController,
            onSpeak: (msg) => chat.speakMessage(msg),
          ),
        ),
        if (chat.isLoading)
          const TypingIndicator()
              .animate()
              .fadeIn(duration: 200.ms)
              .slideY(begin: 0.2, duration: 200.ms, curve: Curves.easeOut),
      ],
    );
  }

  // ── Input area ─────────────────────────────────────────────────────────────
  Widget _buildInputArea() {
    return Consumer2<ChatProvider, VoiceProvider>(
      builder: (ctx, chat, voice, _) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // Text input bar
              Expanded(
                child: InputBar(
                  onSubmit: (text, attachment) {
                    setState(() => _showChat = true);
                    if (attachment != null) {
                      chat.sendDocument(
                        filename: attachment.name,
                        bytes: attachment.bytes,
                        query: text.isNotEmpty ? text : null,
                      );
                    } else {
                      chat.sendMessage(text);
                    }
                    _scrollToBottom();
                  },
                  enabled: !chat.isLoading && chat.connected,
                ),
              ),
              const SizedBox(width: 10),

              // Mic button
              MicButton(
                state: voice.state,
                isSpeaking: chat.isSpeaking,
                isConnected: chat.connected,
                onTap: () async {
                  if (chat.isSpeaking) {
                    // Tap stop button: cleanly interrupt speech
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
                },
              ),
            ],
          ),
        );
      },
    );
  }

  // ── Settings sheet ─────────────────────────────────────────────────────────
  void _showSettingsSheet() {
    // FIX: capture a stable root Navigator context BEFORE opening the sheet.
    // SettingsSheet uses this to push new routes after popping itself,
    // avoiding the "Navigator not in scope" error from the ephemeral sheet context.
    final rootNavigator = Navigator.of(context);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.75,
        minChildSize: 0.4,
        maxChildSize: 0.92,
        expand: false,
        builder: (_, scrollController) => SettingsSheet(
          rootNavigator: rootNavigator,
          scrollController: scrollController,
        ),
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
  bool _saving = false;
  bool _savingKey = false;
  BatteryInfo? _batteryInfo;
  DeviceInfo? _deviceInfo;
  bool _torchOn = false;

  @override
  void initState() {
    super.initState();
    _loadSavedHost();
    _loadSavedKey();
    _loadNativeHardwareInfo();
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

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppTheme.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: Text(
            'Settings',
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 24),

          // Auto-speak toggle
          _SettingTile(
            icon: Icons.record_voice_over_rounded,
            title: 'Auto-Speak Replies',
            subtitle: 'JARVIS reads responses aloud',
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
