import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

enum AstraVisualState {
  idle,
  listening,
  thinking,
  speaking,
  offlineFallback,
  quotaHit,
}

/// Center ASTRA mark matching the 4-point star + tilted orbit ring + gold orb icon.
///
/// - Idle: gentle breathing glow + slow orb drift
/// - Listening: star + outer halo pulse reactively to [amplitude]
/// - Thinking: orbit ring rotates smoothly with accelerated orb
/// - Speaking: emerald/cyan harmonic star pulse
/// - Offline / Quota Hit: amber warning ring + muted star
class AstraMark extends StatefulWidget {
  final AstraVisualState state;
  final double amplitude;
  final double size;
  final VoidCallback? onTap;

  const AstraMark({
    super.key,
    required this.state,
    this.amplitude = 0.0,
    this.size = 210.0,
    this.onTap,
  });

  @override
  State<AstraMark> createState() => _AstraMarkState();
}

class _AstraMarkState extends State<AstraMark> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Color _ringColor() {
    switch (widget.state) {
      case AstraVisualState.listening:
        return AppTheme.accentCyan;
      case AstraVisualState.thinking:
        return AppTheme.accentPurple;
      case AstraVisualState.speaking:
        return AppTheme.accentGreen;
      case AstraVisualState.offlineFallback:
      case AstraVisualState.quotaHit:
        return AppTheme.accentAmber;
      case AstraVisualState.idle:
        return AppTheme.accentBlue;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ringColor = _ringColor();

    return GestureDetector(
      onTap: widget.onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value * 2 * math.pi;
            final isListening = widget.state == AstraVisualState.listening;
            final isThinking = widget.state == AstraVisualState.thinking;
            final isSpeaking = widget.state == AstraVisualState.speaking;

            // Star scale: pulse with amplitude when listening, gentle breath otherwise
            final breath = math.sin(t * 2) * 0.03;
            final ampBoost = isListening ? (widget.amplitude.clamp(0.0, 1.0) * 0.16) : 0.0;
            final speakBoost = isSpeaking ? (0.05 + math.sin(t * 6).abs() * 0.07) : 0.0;
            final starScale = 1.0 + breath + ampBoost + speakBoost;

            // Ring tilt & rotation: rotates continuously while thinking
            final baseTilt = -0.48; // ~ -27.5 degrees matching icon
            final ringTilt = isThinking ? baseTilt + (t * 2.0) : baseTilt;

            // Orb angle along ellipse
            final orbAngle = isThinking
                ? t * 3.0
                : (isListening ? -0.65 + math.sin(t * 2) * 0.25 : -0.65 + t * 0.5);

            // Pulse halo for listening
            final haloRadius = isListening
                ? (0.36 + widget.amplitude.clamp(0.0, 1.0) * 0.14 + math.sin(t * 4) * 0.02)
                : 0.34;

            return CustomPaint(
              painter: _AstraMarkPainter(
                ringColor: ringColor,
                orbColor: AppTheme.accentAmber,
                starColor: AppTheme.textPrimary,
                starScale: starScale,
                ringTilt: ringTilt,
                orbAngle: orbAngle,
                haloRadiusFraction: haloRadius,
                isListening: isListening,
                isThinking: isThinking,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _AstraMarkPainter extends CustomPainter {
  final Color ringColor;
  final Color orbColor;
  final Color starColor;
  final double starScale;
  final double ringTilt;
  final double orbAngle;
  final double haloRadiusFraction;
  final bool isListening;
  final bool isThinking;

  _AstraMarkPainter({
    required this.ringColor,
    required this.orbColor,
    required this.starColor,
    required this.starScale,
    required this.ringTilt,
    required this.orbAngle,
    required this.haloRadiusFraction,
    required this.isListening,
    required this.isThinking,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width * 0.5;

    // 1. Ambient radial glow
    final glowPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          ringColor.withOpacity(isListening ? 0.32 : 0.18),
          ringColor.withOpacity(0.04),
          Colors.transparent,
        ],
        stops: const [0.0, 0.58, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: r * (haloRadiusFraction * 2.6)));
    canvas.drawCircle(center, r * 0.95, glowPaint);

    // Listening pulse ring
    if (isListening) {
      final pulsePaint = Paint()
        ..color = ringColor.withOpacity(0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0;
      canvas.drawCircle(center, r * (haloRadiusFraction * 2.15), pulsePaint);
    }

    // 2. Tilted orbit ring + warm amber orb
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(ringTilt);

    final rx = size.width * 0.36;
    final ry = size.height * 0.145;
    final ovalRect = Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2);

    final ringPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = isThinking ? 5.5 : 5.0
      ..strokeCap = StrokeCap.round;

    canvas.drawOval(ovalRect, ringPaint);

    // Gold orb on the orbit path
    final orbX = rx * math.cos(orbAngle);
    final orbY = ry * math.sin(orbAngle);
    final orbPos = Offset(orbX, orbY);

    final orbGlow = Paint()
      ..color = orbColor.withOpacity(0.45)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    canvas.drawCircle(orbPos, size.width * 0.055, orbGlow);

    final orbPaint = Paint()..color = orbColor;
    canvas.drawCircle(orbPos, size.width * 0.042, orbPaint);

    canvas.restore();

    // 3. Center 4-point concave star (ice-white)
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(starScale);

    final outer = size.width * 0.255;
    final inner = size.width * 0.072;

    final starPath = Path()
      ..moveTo(0, -outer)
      ..quadraticBezierTo(inner * 0.55, -inner * 0.55, outer, 0)
      ..quadraticBezierTo(inner * 0.55, inner * 0.55, 0, outer)
      ..quadraticBezierTo(-inner * 0.55, inner * 0.55, -outer, 0)
      ..quadraticBezierTo(-inner * 0.55, -inner * 0.55, 0, -outer)
      ..close();

    final starGlow = Paint()
      ..color = starColor.withOpacity(0.28)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
    canvas.drawPath(starPath, starGlow);

    final starPaint = Paint()..color = starColor;
    canvas.drawPath(starPath, starPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _AstraMarkPainter oldDelegate) {
    return oldDelegate.starScale != starScale ||
        oldDelegate.ringTilt != ringTilt ||
        oldDelegate.orbAngle != orbAngle ||
        oldDelegate.ringColor != ringColor ||
        oldDelegate.haloRadiusFraction != haloRadiusFraction ||
        oldDelegate.isListening != isListening ||
        oldDelegate.isThinking != isThinking;
  }
}
