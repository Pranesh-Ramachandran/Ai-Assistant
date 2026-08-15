import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../theme/app_theme.dart';

/// Animated JARVIS orb — the main visual centrepiece.
/// Pulses when speaking, ripples when listening, glows when idle.
class JarvisOrb extends StatefulWidget {
  final bool isListening;
  final bool isSpeaking;
  final bool isLoading;
  final double amplitude; // 0.0 – 1.0
  final String aiMode; // 'cloud' | 'ollama' | 'offline'

  const JarvisOrb({
    super.key,
    this.isListening = false,
    this.isSpeaking = false,
    this.isLoading = false,
    this.amplitude = 0.0,
    this.aiMode = 'cloud',
  });

  @override
  State<JarvisOrb> createState() => _JarvisOrbState();
}

class _JarvisOrbState extends State<JarvisOrb> with TickerProviderStateMixin {
  late AnimationController _pulse;
  late AnimationController _ripple;
  late AnimationController _rotate;
  late AnimationController _speak;

  late CurvedAnimation _pulseEased;

  @override
  void initState() {
    super.initState();
    _pulse  = AnimationController(vsync: this, duration: 2400.ms)..repeat(reverse: true);
    _pulseEased = CurvedAnimation(parent: _pulse, curve: Curves.easeInOutSine);
    _ripple = AnimationController(vsync: this, duration: 1800.ms)..repeat();
    _rotate = AnimationController(vsync: this, duration: 10000.ms)..repeat();
    _speak  = AnimationController(vsync: this, duration: 500.ms)..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseEased.dispose();
    _pulse.dispose();
    _ripple.dispose();
    _rotate.dispose();
    _speak.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 240,
      height: 240,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // AI Mode Badge (Cloud 🟢 | Ollama 🟡 | Offline 🔴)
          Positioned(
            top: 4,
            right: 8,
            child: _buildModeBadge(),
          ),
          // Outer ripple rings (when listening)
          if (widget.isListening) ...[
            _rippleRing(scale: 1.8, opacity: 0.2, delay: 0),
            _rippleRing(scale: 2.2, opacity: 0.12, delay: 400),
            _rippleRing(scale: 2.6, opacity: 0.06, delay: 800),
          ],

          // Outer glow ring
          AnimatedBuilder(
            animation: _pulseEased,
            builder: (_, __) {
              final scale = 1.0 + (_pulseEased.value * 0.07) + (widget.amplitude * 0.14);
              final opacity = 0.12 + (_pulseEased.value * 0.13);
              return Transform.scale(
                scale: scale,
                child: Container(
                  width: 180,
                  height: 180,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppTheme.accentCyan.withOpacity(opacity),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.accentBlue.withOpacity(opacity * 0.5),
                        blurRadius: 40,
                        spreadRadius: 5,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          // Rotating orbital ring
          AnimatedBuilder(
            animation: _rotate,
            builder: (_, __) => Transform.rotate(
              angle: _rotate.value * 2 * math.pi,
              child: Container(
                width: 160,
                height: 160,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppTheme.accentPurple.withOpacity(0.20),
                    width: 1,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(top: 2),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppTheme.accentPurple,
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.accentPurple,
                            blurRadius: 6,
                            spreadRadius: 1,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Core orb
          AnimatedBuilder(
            animation: Listenable.merge([_pulseEased, _speak]),
            builder: (_, __) {
              double extra = 0;
              if (widget.isSpeaking) extra = _speak.value * 10;
              if (widget.isListening) extra = widget.amplitude * 20;

              return AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeInOutCubic,
                width: 120 + extra,
                height: 120 + extra,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: widget.isListening
                        ? [
                            AppTheme.accentCyan.withOpacity(0.9),
                            AppTheme.accentBlue.withOpacity(0.6),
                            AppTheme.bgDeep.withOpacity(0.8),
                          ]
                        : widget.isSpeaking
                            ? [
                                AppTheme.accentPurple.withOpacity(0.9),
                                AppTheme.accentBlue.withOpacity(0.6),
                                AppTheme.bgDeep.withOpacity(0.8),
                              ]
                            : [
                                AppTheme.accentBlue.withOpacity(0.7),
                                AppTheme.accentBlue.withOpacity(0.3),
                                AppTheme.bgDeep.withOpacity(0.8),
                              ],
                    stops: const [0.0, 0.5, 1.0],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (widget.isListening
                              ? AppTheme.accentCyan
                              : widget.isSpeaking
                                  ? AppTheme.accentPurple
                                  : AppTheme.accentBlue)
                          .withOpacity(0.5 + widget.amplitude * 0.3),
                      blurRadius: 30 + extra,
                      spreadRadius: 2 + extra * 0.5,
                    ),
                  ],
                ),
                child: Center(
                  child: _buildCoreIcon(),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCoreIcon() {
    if (widget.isLoading) {
      return SizedBox(
        width: 32,
        height: 32,
        child: CircularProgressIndicator(
          color: Colors.white.withOpacity(0.9),
          strokeWidth: 2,
        ),
      );
    }
    if (widget.isListening) {
      return const Icon(Icons.mic, color: Colors.white, size: 36);
    }
    if (widget.isSpeaking) {
      return const Icon(Icons.volume_up_rounded, color: Colors.white, size: 32);
    }
    return const Icon(Icons.auto_awesome, color: Colors.white, size: 30);
  }

  Widget _buildModeBadge() {
    final mode = widget.aiMode.toLowerCase();
    final Color badgeColor;
    final String label;

    if (mode == 'ollama' || mode == 'local') {
      badgeColor = Colors.amberAccent;
      label = 'LOCAL';
    } else if (mode == 'offline') {
      badgeColor = Colors.orangeAccent;
      label = 'OFFLINE';
    } else {
      badgeColor = AppTheme.accentGreen;
      label = 'CLOUD';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: badgeColor.withOpacity(0.15),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: badgeColor.withOpacity(0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(shape: BoxShape.circle, color: badgeColor),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              color: badgeColor,
              fontSize: 9,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _rippleRing({required double scale, required double opacity, required int delay}) {
    return AnimatedBuilder(
      animation: _ripple,
      builder: (_, __) {
        final v = ((_ripple.value + delay / 1800) % 1.0);
        // Ease-in for expansion, ease-out for fade — smoother ripple feel
        final easedV = Curves.easeOut.transform(v);
        return Transform.scale(
          scale: (0.5 + easedV * (scale - 0.5)),
          child: Opacity(
            opacity: opacity * (1 - easedV),
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppTheme.accentCyan,
                  width: 1.5,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
