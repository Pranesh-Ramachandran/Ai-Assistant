import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';
import '../services/jarvis_api.dart';
import '../theme/app_theme.dart';

class ScreenControlScreen extends StatefulWidget {
  const ScreenControlScreen({super.key});

  @override
  State<ScreenControlScreen> createState() => _ScreenControlScreenState();
}

class _ScreenControlScreenState extends State<ScreenControlScreen>
    with TickerProviderStateMixin {
  final TextEditingController _cmdCtrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  final ScrollController _logScroll = ScrollController();

  late final AnimationController _pulseCtrl;

  bool _loading = false;
  bool _sessionActive = false;
  String _sessionSpeaker = '';
  double _sessionRemaining = 0;
  String? _screenshotB64;
  String? _lastResult;
  final List<_ActionLog> _logs = [];

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);
    _focus.addListener(() => setState(() {}));
    _refreshSessionStatus();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _cmdCtrl.dispose();
    _focus.dispose();
    _logScroll.dispose();
    super.dispose();
  }

  Future<void> _refreshSessionStatus() async {
    // Poll auth session info from server
    final api = context.read<JarvisApi>();
    try {
      final resp = await api.post('/api/screen_control', {
        'action': 'session_info',
        'command': '',
      });
      final session = resp['auth_session'] as Map? ?? {};
      if (mounted) {
        setState(() {
          _sessionActive    = session['active'] == true;
          _sessionSpeaker   = session['speaker'] ?? '';
          _sessionRemaining = (session['remaining_seconds'] as num?)?.toDouble() ?? 0;
        });
      }
    } catch (_) {}
  }

  Future<void> _sendCommand(String cmd) async {
    if (cmd.trim().isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _lastResult = null;
    });

    final api = context.read<JarvisApi>();
    try {
      final resp = await api.post('/api/screen_control', {'command': cmd.trim()});

      final result   = resp['result']?.toString() ?? resp['message']?.toString() ?? '';
      final afterB64 = resp['screenshot_after']?.toString();
      final session  = resp['auth_session'] as Map? ?? {};
      final ok       = resp['ok'] == true;

      if (mounted) {
        setState(() {
          _loading          = false;
          _lastResult       = result;
          _screenshotB64    = afterB64;
          _sessionActive    = session['active'] == true;
          _sessionSpeaker   = session['speaker'] ?? '';
          _sessionRemaining = (session['remaining_seconds'] as num?)?.toDouble() ?? 0;
          _logs.insert(0, _ActionLog(
            command: cmd,
            result: result,
            success: ok,
            timestamp: DateTime.now(),
          ));
          if (_logs.length > 30) _logs.removeLast();
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading    = false;
          _lastResult = 'Error: $e';
          _logs.insert(0, _ActionLog(
            command: cmd,
            result: 'Error: $e',
            success: false,
            timestamp: DateTime.now(),
          ));
        });
      }
    }
  }

  Future<void> _describeScreen() async {
    setState(() => _loading = true);
    final api = context.read<JarvisApi>();
    try {
      final resp = await api.post('/api/screen_describe', {'include_screenshot': true});
      if (mounted) {
        setState(() {
          _loading       = false;
          _lastResult    = resp['description']?.toString();
          _screenshotB64 = resp['screenshot_b64']?.toString();
        });
      }
    } catch (e) {
      if (mounted) setState(() { _loading = false; _lastResult = 'Error: $e'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: _buildAppBar(),
      body: Stack(
        children: [
          _buildBackground(),
          Column(
            children: [
              _buildAuthBadge(),
              Expanded(
                child: Row(
                  children: [
                    // Left: screenshot panel
                    Expanded(flex: 5, child: _buildScreenshotPanel()),
                    // Right: log + command
                    Expanded(flex: 4, child: _buildControlPanel()),
                  ],
                ),
              ),
              _buildCommandBar(),
              const SizedBox(height: 12),
            ],
          ),
          if (_loading) _buildLoadingOverlay(),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_rounded, color: AppTheme.textSecondary),
        onPressed: () => Navigator.pop(context),
      ),
      title: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: [AppTheme.accentBlue, AppTheme.accentCyan],
              ),
              boxShadow: [
                BoxShadow(color: AppTheme.accentBlue.withOpacity(0.4), blurRadius: 8),
              ],
            ),
            child: const Icon(Icons.computer_rounded, size: 16, color: Colors.black),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Screen Control',
                  style: TextStyle(color: AppTheme.textPrimary, fontSize: 16,
                      fontWeight: FontWeight.w700, letterSpacing: 0.5)),
              Text('Voice-gated computer control',
                  style: TextStyle(color: AppTheme.textHint.withOpacity(0.8),
                      fontSize: 11)),
            ],
          ),
        ],
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh_rounded, color: AppTheme.textSecondary),
          tooltip: 'Refresh screen',
          onPressed: _loading ? null : _describeScreen,
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  Widget _buildBackground() {
    return Container(
      decoration: const BoxDecoration(gradient: AppTheme.bgGradient),
      child: Stack(children: [
        Positioned(top: -60, left: -60,
          child: Container(width: 250, height: 250,
            decoration: BoxDecoration(shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                AppTheme.accentBlue.withOpacity(0.06), Colors.transparent,
              ])))),
        Positioned(bottom: -40, right: -40,
          child: Container(width: 200, height: 200,
            decoration: BoxDecoration(shape: BoxShape.circle,
              gradient: RadialGradient(colors: [
                AppTheme.accentCyan.withOpacity(0.04), Colors.transparent,
              ])))),
      ]),
    );
  }

  Widget _buildAuthBadge() {
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (_, __) {
        final glowAlpha = _sessionActive
            ? 0.15 + _pulseCtrl.value * 0.10
            : 0.04;
        final color = _sessionActive ? AppTheme.accentGreen : AppTheme.textHint;

        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: color.withOpacity(0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: color.withOpacity(glowAlpha + 0.1)),
            boxShadow: _sessionActive ? [
              BoxShadow(color: color.withOpacity(glowAlpha), blurRadius: 12),
            ] : null,
          ),
          child: Row(
            children: [
              Icon(
                _sessionActive ? Icons.lock_open_rounded : Icons.lock_rounded,
                size: 14, color: color,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _sessionActive
                      ? '🔓 Voice verified — $_sessionSpeaker · '
                        '${_sessionRemaining.toStringAsFixed(0)}s remaining'
                      : '🔒 Voice verification required for screen actions',
                  style: TextStyle(color: color, fontSize: 12),
                ),
              ),
              if (!_sessionActive)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: AppTheme.accentBlue,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.mic_rounded, size: 14),
                  label: const Text('Verify', style: TextStyle(fontSize: 12)),
                  onPressed: _loading ? null : () => _sendCommand('verify voice'),
                ),
            ],
          ),
        );
      },
    ).animate().fadeIn(duration: 400.ms).slideY(begin: -0.1, duration: 400.ms);
  }

  Widget _buildScreenshotPanel() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      decoration: BoxDecoration(
        color: AppTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderGlow),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                const Icon(Icons.desktop_windows_rounded, size: 14, color: AppTheme.accentCyan),
                const SizedBox(width: 6),
                const Text('Live Screen View',
                    style: TextStyle(color: AppTheme.textSecondary, fontSize: 12,
                        fontWeight: FontWeight.w600)),
                const Spacer(),
                if (_screenshotB64 != null)
                  Text('Tap to zoom', style: TextStyle(
                    color: AppTheme.textHint.withOpacity(0.6), fontSize: 10)),
              ],
            ),
          ),
          Divider(color: AppTheme.divider, height: 1),
          Expanded(
            child: _screenshotB64 != null
                ? GestureDetector(
                    onTap: () => _showFullScreenshot(context),
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
                      child: Image.memory(
                        base64Decode(_screenshotB64!),
                        fit: BoxFit.contain,
                        width: double.infinity,
                      ),
                    ).animate().fadeIn(duration: 300.ms),
                  )
                : Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.desktop_windows_rounded, size: 48,
                            color: AppTheme.textHint.withOpacity(0.3)),
                        const SizedBox(height: 12),
                        Text('Press 👁 to capture screen',
                            style: TextStyle(
                              color: AppTheme.textHint.withOpacity(0.5),
                              fontSize: 13,
                            )),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlPanel() {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 0, 16, 0),
      child: Column(
        children: [
          // Quick action chips
          _buildQuickActions(),
          const SizedBox(height: 8),

          // Last result
          if (_lastResult != null) _buildResultCard(),

          // Action log
          Expanded(child: _buildActionLog()),
        ],
      ),
    );
  }

  Widget _buildQuickActions() {
    final actions = [
      ('👁 View Screen', 'describe screen'),
      ('📖 Read Text', 'read screen'),
      ('⬆ Scroll Up', 'scroll up'),
      ('⬇ Scroll Down', 'scroll down'),
      ('↩ Enter', 'press enter'),
      ('✕ Escape', 'press escape'),
    ];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: actions.map((a) => ActionChip(
        label: Text(a.$1, style: const TextStyle(fontSize: 11, color: AppTheme.textPrimary)),
        backgroundColor: AppTheme.bgElevated,
        side: const BorderSide(color: AppTheme.borderGlow),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 0),
        onPressed: _loading ? null : () => _sendCommand(a.$2),
        visualDensity: VisualDensity.compact,
      )).toList(),
    );
  }

  Widget _buildResultCard() {
    final isError = _lastResult!.toLowerCase().startsWith('error');
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (isError ? Colors.redAccent : AppTheme.accentGreen).withOpacity(0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: (isError ? Colors.redAccent : AppTheme.accentGreen).withOpacity(0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(isError ? Icons.error_outline : Icons.check_circle_outline,
              size: 14,
              color: isError ? Colors.redAccent : AppTheme.accentGreen),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _lastResult!,
              style: TextStyle(
                color: isError ? Colors.redAccent : AppTheme.accentGreen,
                fontSize: 12,
              ),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    ).animate().fadeIn(duration: 250.ms).slideY(begin: -0.1, duration: 250.ms);
  }

  Widget _buildActionLog() {
    if (_logs.isEmpty) {
      return Center(
        child: Text('No actions yet',
            style: TextStyle(color: AppTheme.textHint.withOpacity(0.4), fontSize: 12)),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderGlow),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Text('Action Log',
                style: TextStyle(color: AppTheme.textHint, fontSize: 11,
                    fontWeight: FontWeight.w600, letterSpacing: 0.5)),
          ),
          const Divider(color: AppTheme.divider, height: 1),
          Expanded(
            child: ListView.separated(
              controller: _logScroll,
              padding: const EdgeInsets.all(8),
              itemCount: _logs.length,
              separatorBuilder: (_, __) => const Divider(color: AppTheme.divider, height: 8),
              itemBuilder: (_, i) {
                final log = _logs[i];
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(log.success ? Icons.check_circle : Icons.cancel,
                            size: 10,
                            color: log.success ? AppTheme.accentGreen : Colors.redAccent),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(log.command,
                              style: const TextStyle(
                                  color: AppTheme.textPrimary, fontSize: 11,
                                  fontWeight: FontWeight.w500),
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                        Text(_formatTime(log.timestamp),
                            style: const TextStyle(
                                color: AppTheme.textHint, fontSize: 9)),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(log.result,
                        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 10),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCommandBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
        decoration: BoxDecoration(
          color: AppTheme.bgElevated,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: _focus.hasFocus
                ? AppTheme.accentCyan.withOpacity(0.7)
                : AppTheme.borderGlow,
            width: _focus.hasFocus ? 1.5 : 1,
          ),
          boxShadow: _focus.hasFocus ? [
            BoxShadow(color: AppTheme.accentCyan.withOpacity(0.10),
                blurRadius: 14, spreadRadius: 2),
          ] : null,
        ),
        child: Row(
          children: [
            const SizedBox(width: 16),
            const Icon(Icons.terminal_rounded, size: 16, color: AppTheme.textHint),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _cmdCtrl,
                focusNode: _focus,
                enabled: !_loading,
                style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                textInputAction: TextInputAction.send,
                onSubmitted: (v) {
                  _sendCommand(v);
                  _cmdCtrl.clear();
                },
                decoration: const InputDecoration(
                  hintText: 'e.g. "click the Submit button" or "type Hello"',
                  hintStyle: TextStyle(color: AppTheme.textHint, fontSize: 13),
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(vertical: 14),
                  isDense: true,
                ),
              ),
            ),
            // Describe-screen button
            IconButton(
              icon: const Icon(Icons.remove_red_eye_rounded, size: 18,
                  color: AppTheme.accentCyan),
              tooltip: 'View screen',
              onPressed: _loading ? null : _describeScreen,
            ),
            // Send button
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _loading ? null : () {
                    _sendCommand(_cmdCtrl.text);
                    _cmdCtrl.clear();
                  },
                  child: Container(
                    width: 36, height: 36,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: AppTheme.primaryGradient,
                    ),
                    child: const Icon(Icons.send_rounded, color: Colors.black, size: 16),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingOverlay() {
    return Container(
      color: AppTheme.bgDeep.withOpacity(0.55),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.bgCard,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppTheme.borderGlow),
              ),
              child: Column(
                children: [
                  const CircularProgressIndicator(
                    color: AppTheme.accentCyan, strokeWidth: 2),
                  const SizedBox(height: 14),
                  const Text('Executing action...',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
                ],
              ),
            ),
          ],
        ),
      ),
    ).animate().fadeIn(duration: 150.ms);
  }

  void _showFullScreenshot(BuildContext context) {
    if (_screenshotB64 == null) return;
    showDialog(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(8),
        child: InteractiveViewer(
          child: Image.memory(base64Decode(_screenshotB64!)),
        ),
      ),
    );
  }

  String _formatTime(DateTime t) {
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    final s = t.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }
}

class _ActionLog {
  final String command;
  final String result;
  final bool success;
  final DateTime timestamp;

  const _ActionLog({
    required this.command,
    required this.result,
    required this.success,
    required this.timestamp,
  });
}
