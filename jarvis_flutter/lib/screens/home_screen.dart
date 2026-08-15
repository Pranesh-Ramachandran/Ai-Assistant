import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/chat_provider.dart';
import '../providers/voice_provider.dart';
import '../services/jarvis_api.dart';
import '../screens/emergency_lockdown_screen.dart';
import '../screens/screen_control_screen.dart';
import '../screens/phone_context_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/chat_list.dart';
import '../widgets/input_bar.dart';
import '../widgets/mic_button.dart';
import '../widgets/status_bar_widget.dart';
import '../widgets/jarvis_orb.dart';
import '../widgets/typing_indicator.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with TickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  late AnimationController _headerAnim;
  bool _showChat = false;

  // Keep a reference so we can remove the listener in dispose()
  ChatProvider? _chatProviderRef;
  void Function()? _chatListener;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppTheme.bgDeep,
    ));

    _headerAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..forward();

    // Wire voice results into chat & check lockdown status
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final voiceProvider = context.read<VoiceProvider>();
      final chatProvider  = context.read<ChatProvider>();
      final api           = context.read<JarvisApi>();

      voiceProvider.onVoiceResult = (transcript, reply) {
        chatProvider.handleVoiceListen(transcript, reply);
        if (!_showChat && transcript.isNotEmpty) {
          setState(() => _showChat = true);
        }
        _scrollToBottom();
      };

      // Auto-scroll when new messages arrive — store listener ref for cleanup
      _chatProviderRef = chatProvider;
      _chatListener = () {
        if (_showChat) _scrollToBottom();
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
  void dispose() {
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
          // Background gradient
          _buildBackground(),

          // Main content
          SafeArea(
            child: Column(
              children: [
                // Top bar
                _buildTopBar(),

                // Status indicator
                const StatusBarWidget(),

                // Body — orb + chat with smooth crossfade
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 350),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, 0.04),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    ),
                    child: _showChat
                        ? KeyedSubtree(key: const ValueKey('chat'), child: _buildChatView())
                        : KeyedSubtree(key: const ValueKey('orb'), child: _buildOrbView()),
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

  // ── Background ─────────────────────────────────────────────────────────────
  Widget _buildBackground() {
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

  // ── Top bar ────────────────────────────────────────────────────────────────
  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          // JARVIS Logo + title
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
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
                      blurRadius: 12,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.auto_awesome,
                  color: Colors.black,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'JARVIS',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 3,
                      foreground: Paint()
                        ..shader = const LinearGradient(
                          colors: [AppTheme.accentBlue, AppTheme.accentCyan],
                        ).createShader(const Rect.fromLTWH(0, 0, 80, 20)),
                    ),
                  ),
                  Text(
                    'AI Assistant',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      letterSpacing: 1.5,
                    ),
                  ),
                ],
              ),
            ],
          ).animate(controller: _headerAnim).fadeIn().slideX(begin: -0.2),

          const Spacer(),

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
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            child: Icon(
              icon,
              color: onTap == null
                  ? AppTheme.textHint
                  : AppTheme.textSecondary,
              size: 20,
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
    if (!chat.connected) return 'Start the JARVIS server first';
    if (voice.isProcessing) return 'Processing your voice...';
    if (voice.isListening) return 'Listening...';
    return 'Tap the mic or type below';
  }

  // ── Chat view ──────────────────────────────────────────────────────────────
  Widget _buildChatView() {
    return Consumer<ChatProvider>(
      builder: (context, chat, _) {
        return Column(
          children: [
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
      },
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
                  onSubmit: (text) {
                    chat.sendMessage(text);
                    setState(() => _showChat = true);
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
                    await chat.stopSpeaking();
                    return;
                  }
                  if (voice.isActive) {
                    await voice.cancel();
                    return;
                  }
                  setState(() => _showChat = false);
                  await voice.listenViaServer();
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
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const SettingsSheet(),
    );
  }
}

class SettingsSheet extends StatefulWidget {
  const SettingsSheet({super.key});

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  final TextEditingController _hostCtrl = TextEditingController();
  final TextEditingController _portCtrl = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadSavedHost();
  }

  Future<void> _loadSavedHost() async {
    final prefs = await SharedPreferences.getInstance();
    final host = prefs.getString('server_host') ?? '192.168.137.1';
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

    // Update the existing API instance's base URL (via refreshStatus ping)
    if (mounted) {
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

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final chat = context.watch<ChatProvider>();

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: AppTheme.divider,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Settings',
            style: Theme.of(context).textTheme.titleLarge,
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
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const PhoneContextScreen(),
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
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ScreenControlScreen(),
                ),
              );
            },
          ),

          const SizedBox(height: 16),
        ],
      ),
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
