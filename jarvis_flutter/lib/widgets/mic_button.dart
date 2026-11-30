import 'package:flutter/material.dart';
import '../providers/voice_provider.dart';
import '../theme/app_theme.dart';

class MicButton extends StatefulWidget {
  final VoiceState state;
  final bool isSpeaking;
  final bool isConnected;
  final VoidCallback onTap;

  const MicButton({
    super.key,
    required this.state,
    required this.isSpeaking,
    required this.isConnected,
    required this.onTap,
  });

  @override
  State<MicButton> createState() => _MicButtonState();
}

class _MicButtonState extends State<MicButton> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  late final Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _scaleAnim = Tween<double>(begin: 1.0, end: 1.07).animate(
      CurvedAnimation(parent: _pulse, curve: Curves.easeInOutSine),
    );
    // FIX: start the pulse only if already active on init
    _updatePulse();
  }

  @override
  void didUpdateWidget(MicButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    // FIX: start/stop pulse based on actual active state to save CPU when idle
    _updatePulse();
  }

  void _updatePulse() {
    final bool shouldPulse = widget.state == VoiceState.listening ||
        widget.state == VoiceState.processing ||
        widget.isSpeaking;
    if (shouldPulse && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!shouldPulse && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0.0; // reset to rest position
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool active   = widget.state == VoiceState.listening || widget.state == VoiceState.processing;
    final bool loading  = widget.state == VoiceState.processing;
    final bool speaking = widget.isSpeaking;

    Color color;
    IconData icon;

    if (!widget.isConnected) {
      color = AppTheme.textHint;
      icon  = Icons.wifi_off_rounded;
    } else if (speaking) {
      color = AppTheme.accentPurple;
      icon  = Icons.stop_rounded;
    } else if (loading) {
      color = AppTheme.accentBlue;
      icon  = Icons.hourglass_top_rounded;
    } else if (active) {
      color = AppTheme.accentCyan;
      icon  = Icons.mic_rounded;
    } else {
      color = AppTheme.accentBlue;
      icon  = Icons.mic_none_rounded;
    }

    final core = AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeInOutCubic,
      width: 54,
      height: 54,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: active || speaking
            ? color.withOpacity(0.18)
            : AppTheme.bgElevated,
        border: Border.all(
          color: color,
          width: active || speaking ? 2 : 1,
        ),
        boxShadow: active || speaking
            ? [
                BoxShadow(
                  color: color.withOpacity(0.45),
                  blurRadius: 18,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      child: loading
          ? Padding(
              padding: const EdgeInsets.all(14),
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: color,
              ),
            )
          : Icon(icon, color: color, size: 24),
    );

    return GestureDetector(
      onTap: widget.isConnected ? widget.onTap : null,
      child: active || speaking
          ? AnimatedBuilder(
              animation: _scaleAnim,
              builder: (_, child) => Transform.scale(
                scale: _scaleAnim.value,
                child: child,
              ),
              child: core,
            )
          : core,
    );
  }
}
