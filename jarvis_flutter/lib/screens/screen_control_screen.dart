import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../services/jarvis_api.dart';
import '../theme/app_theme.dart';

/// PC Screen Control — lets JARVIS see and interact with the PC desktop
/// by sending commands to the backend vision/control API.
class ScreenControlScreen extends StatefulWidget {
  const ScreenControlScreen({super.key});

  @override
  State<ScreenControlScreen> createState() => _ScreenControlScreenState();
}

class _ScreenControlScreenState extends State<ScreenControlScreen> {
  bool _requesting = false;
  String? _result;
  String? _error;
  final TextEditingController _commandCtrl = TextEditingController();

  @override
  void dispose() {
    _commandCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendCommand() async {
    final cmd = _commandCtrl.text.trim();
    if (cmd.isEmpty) return;

    setState(() {
      _requesting = true;
      _result = null;
      _error = null;
    });

    try {
      final api = context.read<JarvisApi>();
      final lower = cmd.toLowerCase();
      String response;
      if (lower.contains('screen') || lower.contains('screenshot') || lower.contains('what do you see') || lower.contains('what\'s on')) {
        final screenData = await api.readScreen();
        response = screenData['result']?.toString() ?? 'Screen captured and analyzed.';
      } else {
        response = await api.chat(
          'PC Screen Control command: $cmd. '
          'Execute or describe what you see on the PC screen and what action you would take.',
        );
      }
      if (mounted) {
        setState(() {
          _result = response;
          _requesting = false;
        });
        _commandCtrl.clear();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not reach JARVIS server: $e';
          _requesting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        title: const Text('PC Screen Control'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, color: AppTheme.accentBlue),
          onPressed: () => Navigator.of(context).pop(),
        ),
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarBrightness: Brightness.light,
          statusBarIconBrightness: Brightness.dark,
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Info card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.accentPurple.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.accentPurple.withOpacity(0.2)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.computer_rounded,
                        color: AppTheme.accentPurple, size: 20),
                    SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Control your PC through JARVIS. Type a command or ask what\'s '
                        'on screen and JARVIS will interact with your desktop.',
                        style: TextStyle(
                            color: AppTheme.textSecondary, fontSize: 13, height: 1.5),
                      ),
                    ),
                  ],
                ),
              ).animate().fadeIn(delay: 100.ms).slideY(begin: 0.1),

              const SizedBox(height: 24),

              // Quick action chips
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _QuickAction(
                    label: 'What\'s on screen?',
                    onTap: () {
                      _commandCtrl.text = 'What\'s on my PC screen right now?';
                    },
                  ),
                  _QuickAction(
                    label: 'Open browser',
                    onTap: () {
                      _commandCtrl.text = 'Open a web browser on my PC.';
                    },
                  ),
                  _QuickAction(
                    label: 'Take screenshot',
                    onTap: () {
                      _commandCtrl.text = 'Take a screenshot and describe what you see.';
                    },
                  ),
                  _QuickAction(
                    label: 'Volume up',
                    onTap: () {
                      _commandCtrl.text = 'Turn up the PC volume.';
                    },
                  ),
                ],
              ).animate().fadeIn(delay: 200.ms),

              const SizedBox(height: 24),

              // Result area
              if (_result != null)
                Expanded(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: AppTheme.bgCard,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.borderGlow),
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        _result!,
                        style: const TextStyle(
                            color: AppTheme.textPrimary, fontSize: 14, height: 1.6),
                      ),
                    ),
                  ).animate().fadeIn().slideY(begin: 0.1),
                )
              else
                const Spacer(),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ),

              // Command input + send
              Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTheme.bgElevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.borderGlow),
                      ),
                      child: TextField(
                        controller: _commandCtrl,
                        style: const TextStyle(
                            color: AppTheme.textPrimary, fontSize: 14),
                        maxLines: 3,
                        minLines: 1,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendCommand(),
                        decoration: const InputDecoration(
                          hintText: 'Tell JARVIS what to do on your PC...',
                          hintStyle: TextStyle(color: AppTheme.textHint, fontSize: 13),
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GestureDetector(
                    onTap: _requesting ? null : _sendCommand,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: _requesting
                            ? null
                            : const LinearGradient(
                                colors: [AppTheme.accentPurple, AppTheme.accentBlue],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                        color: _requesting ? AppTheme.bgElevated : null,
                      ),
                      child: _requesting
                          ? const Padding(
                              padding: EdgeInsets.all(14),
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: AppTheme.accentPurple))
                          : const Icon(Icons.send_rounded,
                              color: Colors.white, size: 20),
                    ),
                  ),
                ],
              ).animate().fadeIn(delay: 300.ms),

              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _QuickAction({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: AppTheme.accentPurple.withOpacity(0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppTheme.accentPurple.withOpacity(0.25)),
        ),
        child: Text(
          label,
          style: const TextStyle(
              color: AppTheme.accentPurple,
              fontSize: 12,
              fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}
