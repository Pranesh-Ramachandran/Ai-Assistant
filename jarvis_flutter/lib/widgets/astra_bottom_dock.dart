import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../providers/chat_provider.dart';
import '../providers/voice_provider.dart';
import '../theme/app_theme.dart';

/// Compact unified bottom dock combining status line, composer pill / live
/// listening waveform, and 4-tab navigation with amber active dot.
class AstraBottomDock extends StatefulWidget {
  final int selectedTab;
  final ValueChanged<int> onSelectTab;
  final VoidCallback onMicTap;
  final VoidCallback? onMessageSent;

  const AstraBottomDock({
    super.key,
    required this.selectedTab,
    required this.onSelectTab,
    required this.onMicTap,
    this.onMessageSent,
  });

  @override
  State<AstraBottomDock> createState() => _AstraBottomDockState();
}

class _AstraBottomDockState extends State<AstraBottomDock> {
  final TextEditingController _textCtrl = TextEditingController();
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _textCtrl.addListener(() {
      final has = _textCtrl.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickAndSendFile(ChatProvider chat) async {
    HapticFeedback.selectionClick();
    try {
      final res = await FilePicker.platform.pickFiles(withData: true);
      if (res == null || res.files.isEmpty) return;
      final file = res.files.first;
      final bytes = file.bytes;
      if (bytes == null || bytes.isEmpty) return;
      final caption = _textCtrl.text.trim();
      _textCtrl.clear();
      await chat.sendDocument(
        filename: file.name,
        bytes: bytes,
        query: caption.isNotEmpty ? caption : null,
      );
      widget.onSelectTab(1);
      widget.onMessageSent?.call();
    } catch (_) {}
  }

  void _submitText(ChatProvider chat) {
    final text = _textCtrl.text.trim();
    if (text.isEmpty || chat.isLoading || !chat.connected) return;
    _textCtrl.clear();
    FocusScope.of(context).unfocus();
    chat.sendMessage(text);
    if (widget.selectedTab != 0) widget.onSelectTab(0);
    widget.onMessageSent?.call();
  }

  String _statusText(ChatProvider chat, VoiceProvider voice) {
    if (voice.isListening) {
      return voice.isTamil ? 'கேட்கிறேன்...' : 'Listening...';
    }
    if (chat.isLoading || voice.isProcessing) {
      return voice.isTamil ? 'சிந்திக்கிறேன்...' : 'Thinking...';
    }
    final statusStr = '${chat.systemStatus['ai_mode'] ?? ''} ${chat.errorMessage ?? ''}'.toLowerCase();
    if (chat.systemStatus['quota_hit'] == true ||
        statusStr.contains('quota') ||
        statusStr.contains('rate limit') ||
        statusStr.contains('429')) {
      return 'API quota hit • Offline fallback';
    }
    if (!chat.connected) return 'Server offline • Tap retry above';
    return 'Tap the mic or type';
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<ChatProvider, VoiceProvider>(
      builder: (context, chat, voice, _) {
        final isListening = voice.isListening;
        final isQuotaOrOffline = !chat.connected || chat.systemStatus['quota_hit'] == true;
        final statusColor = isListening
            ? AppTheme.accentAmber
            : isQuotaOrOffline
                ? AppTheme.accentAmber
                : AppTheme.textSecondary;

        return Container(
          decoration: const BoxDecoration(
            color: AppTheme.bgDeep,
            border: Border(top: BorderSide(color: AppTheme.divider, width: 1)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Short status line above the pill
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _statusText(chat, voice),
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 12.5,
                        fontWeight: isListening ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),

                  // Composer pill (idle vs listening)
                  Container(
                    height: 54,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: AppTheme.bgSurface,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: isListening ? AppTheme.accentBlue : AppTheme.borderGlow,
                        width: isListening ? 1.4 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        // Left button: '+' attach when idle, 'X' cancel when listening
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton(
                            onPressed: isListening
                                ? () {
                                    HapticFeedback.mediumImpact();
                                    voice.cancel();
                                  }
                                : () => _pickAndSendFile(chat),
                            icon: Icon(
                              isListening ? Icons.close_rounded : Icons.add_rounded,
                              color: AppTheme.textSecondary,
                              size: 22,
                            ),
                            tooltip: isListening ? 'Cancel' : 'Attach document',
                          ),
                        ),

                        // Center: Live waveform when listening, "Ask Astra" field when idle
                        Expanded(
                          child: isListening
                              ? _LiveWaveform(amplitude: voice.amplitude)
                              : TextField(
                                  controller: _textCtrl,
                                  enabled: !chat.isLoading && chat.connected,
                                  textInputAction: TextInputAction.send,
                                  onSubmitted: (_) => _submitText(chat),
                                  style: const TextStyle(
                                    color: AppTheme.textPrimary,
                                    fontSize: 15,
                                  ),
                                  decoration: const InputDecoration(
                                    hintText: 'Ask Astra',
                                    hintStyle: TextStyle(
                                      color: AppTheme.textSecondary,
                                      fontSize: 15,
                                    ),
                                    border: InputBorder.none,
                                    isDense: true,
                                    contentPadding: EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                                  ),
                                ),
                        ),

                        // Right action: Bright ice-white mic (or send), amber stop when listening
                        GestureDetector(
                          onTap: () {
                            HapticFeedback.mediumImpact();
                            if (!isListening && _hasText) {
                              _submitText(chat);
                            } else {
                              widget.onMicTap();
                            }
                          },
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: isListening
                                  ? AppTheme.accentAmber
                                  : AppTheme.textPrimary,
                            ),
                            child: Icon(
                              isListening
                                  ? Icons.stop_rounded
                                  : (_hasText ? Icons.arrow_upward_rounded : Icons.mic_rounded),
                              color: AppTheme.bgDeep,
                              size: 22,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 8),

                  // 4-tab row with small amber dot under active tab; dims when listening
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: isListening ? 0.35 : 1.0,
                    child: IgnorePointer(
                      ignoring: isListening,
                      child: Row(
                        children: [
                          _DockTabItem(
                            icon: Icons.auto_awesome_outlined,
                            activeIcon: Icons.auto_awesome,
                            label: 'Talk',
                            selected: widget.selectedTab == 0,
                            onTap: () => _selectTab(0),
                          ),
                          _DockTabItem(
                            icon: Icons.description_outlined,
                            activeIcon: Icons.description_rounded,
                            label: 'Docs',
                            selected: widget.selectedTab == 1,
                            onTap: () => _selectTab(1),
                          ),
                          _DockTabItem(
                            icon: Icons.devices_outlined,
                            activeIcon: Icons.devices_rounded,
                            label: 'Devices',
                            selected: widget.selectedTab == 2,
                            onTap: () => _selectTab(2),
                          ),
                          _DockTabItem(
                            icon: Icons.tune_outlined,
                            activeIcon: Icons.tune_rounded,
                            label: 'Settings',
                            selected: widget.selectedTab == 3,
                            onTap: () => _selectTab(3),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _selectTab(int idx) {
    HapticFeedback.selectionClick();
    widget.onSelectTab(idx);
  }
}

class _DockTabItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _DockTabItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppTheme.textPrimary : AppTheme.textSecondary;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(selected ? activeIcon : icon, color: color, size: 21),
              const SizedBox(height: 2),
              Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              const SizedBox(height: 3),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: selected ? 5 : 0,
                height: selected ? 5 : 0,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppTheme.accentAmber,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveWaveform extends StatelessWidget {
  final double amplitude;
  const _LiveWaveform({required this.amplitude});

  @override
  Widget build(BuildContext context) {
    const weights = [0.40, 0.72, 1.00, 0.62, 0.96, 0.70, 0.42];
    final norm = amplitude.clamp(0.12, 1.0);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(weights.length, (i) {
        final h = 8.0 + (20.0 * norm * weights[i]);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          width: 4,
          height: h,
          margin: const EdgeInsets.symmetric(horizontal: 3),
          decoration: BoxDecoration(
            color: AppTheme.accentBlue,
            borderRadius: BorderRadius.circular(4),
          ),
        );
      }),
    );
  }
}
