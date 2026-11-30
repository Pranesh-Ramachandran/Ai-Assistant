import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../theme/app_theme.dart';

/// OG JARVIS Neural Dot Matrix Visualizer — 14x14 Borderless Hexagonal/Circular Dot Grid.
///
/// Features:
/// - NO outer circles or ring borders (clean, pure modern Nothing OS / Arc aesthetic).
/// - Dynamic multi-color gradients (per-dot chromatic interpolation).
/// - Distinct physical animation patterns per state:
///     • Idle: Calm 2D undulating quantum interference wave.
///     • Listening: Outward acoustic voice shockwaves reactive to microphone amplitude.
///     • Thinking: Mesmerizing double-spiral galaxy vortex with synaptic flashes.
///     • Speaking: Fluid harmonic vocalizer equalizer ripples with mint-emerald waves.
/// - Ultra-smooth single-pass GPU glow compositor.
class JarvisOrb extends StatefulWidget {
  final bool isListening;
  final bool isSpeaking;
  final bool isLoading;
  final double amplitude; // 0.0 – 1.0
  final String aiMode; // 'cloud' | 'ollama' | 'offline'
  final double size;
  final bool showBadge;

  const JarvisOrb({
    super.key,
    this.isListening = false,
    this.isSpeaking = false,
    this.isLoading = false,
    this.amplitude = 0.0,
    this.aiMode = 'cloud',
    this.size = 280.0,
    this.showBadge = true,
  });

  @override
  State<JarvisOrb> createState() => _JarvisOrbState();
}

class _JarvisOrbState extends State<JarvisOrb> with SingleTickerProviderStateMixin {
  late AnimationController _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 60),
    )..repeat();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final stateStr = widget.isLoading
        ? 'thinking'
        : widget.isSpeaking
            ? 'speaking'
            : widget.isListening
                ? 'listening'
                : 'idle';

    final double s = widget.size;

    return SizedBox(
      width: s,
      height: s,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // AI Mode Badge (Cloud 🟢 | Local 🟡 | Offline 🔴)
          if (widget.showBadge)
            Positioned(
              top: 0,
              right: 12,
              child: _buildModeBadge(),
            ),

          // Borderless Pure Neural Dot Matrix Grid Visualizer
          AnimatedBuilder(
            animation: _ticker,
            builder: (context, _) {
              final double t = _ticker.value * 60.0;
              return CustomPaint(
                size: Size(s * 0.95, s * 0.95),
                painter: DotMatrixPainter(
                  state: stateStr,
                  t: t,
                  amplitude: widget.amplitude,
                ),
              );
            },
          ),

          // Center status label text (shown on regular/large size)
          if (s >= 180)
            Positioned(
              bottom: 4,
              child: Text(
                widget.isLoading
                    ? 'Thinking...'
                    : widget.isSpeaking
                        ? 'Speaking...'
                        : widget.isListening
                            ? 'Listening...'
                            : 'Waiting for input',
                style: TextStyle(
                  color: widget.isSpeaking
                      ? const Color(0xFF00E676)
                      : widget.isListening
                          ? const Color(0xFF00F5FF)
                          : widget.isLoading
                              ? const Color(0xFFFF007F)
                              : AppTheme.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.5,
                ),
              ).animate(target: widget.isListening || widget.isSpeaking ? 1 : 0)
               .scaleXY(begin: 1, end: 1.05, duration: 300.ms),
            ),
        ],
      ),
    );
  }

  Widget _buildModeBadge() {
    final mode = widget.aiMode.toLowerCase();
    final Color badgeColor;
    final String label;

    if (mode == 'ollama' || mode == 'local') {
      badgeColor = Colors.amber.shade700;
      label = 'LOCAL';
    } else if (mode == 'offline') {
      badgeColor = Colors.redAccent;
      label = 'OFFLINE';
    } else {
      badgeColor = AppTheme.accentGreen;
      label = 'CLOUD';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: badgeColor.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: badgeColor.withOpacity(0.35)),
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
}

/// CustomPainter that renders a borderless, polished, multi-pattern Neural Dot Matrix.
class DotMatrixPainter extends CustomPainter {
  final String state;
  final double t;
  final double amplitude;

  static const int cols = 13;
  static const int rows = 13;

  DotMatrixPainter({
    required this.state,
    required this.t,
    required this.amplitude,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double cx = size.width / 2;
    final double cy = size.height / 2;
    final double gw = size.width * 0.88;
    final double stepX = gw / (cols - 1);
    final double stepY = gw / (rows - 1);
    final double ox = cx - gw / 2;
    final double oy = cy - gw / 2;
    final double baseR = size.width / 115;

    final List<_DotData> dots = [];

    for (int r = 0; r < rows; r++) {
      for (int c = 0; c < cols; c++) {
        final double px = ox + c * stepX;
        final double py = oy + r * stepY;
        final double dx = (px - cx) / (gw / 2);
        final double dy = (py - cy) / (gw / 2);
        final double dist = math.sqrt(dx * dx + dy * dy);

        // Circular matrix boundary (pure dots, no outer rings)
        if (dist > 1.0) continue;

        final double angle = math.atan2(dy, dx);
        final double phase = (r * 19 + c * 37) % (math.pi * 2);

        double alpha = 0.2;
        double radiusScale = 1.0;
        Color dotColor;

        if (state == 'speaking') {
          // Dynamic vocalizer equalizer ripples across columns
          final double wave1 = math.sin(t * 5.0 - c * 0.65 + dist * 2.5);
          final double wave2 = math.cos(t * 3.5 + r * 0.5 - dist * 3.0);
          final double harmonic = ((wave1 + wave2) * 0.5).abs();

          alpha = 0.25 + 0.65 * harmonic + amplitude * 0.25;
          radiusScale = 0.85 + 0.95 * harmonic + amplitude * 0.8;

          // Gradient: Matrix Neon Green center -> Electric Mint Teal edges
          dotColor = Color.lerp(
            const Color(0xFF00E676),
            const Color(0xFF00E5FF),
            (dist * 0.85 + harmonic * 0.3).clamp(0.0, 1.0),
          )!;

        } else if (state == 'listening') {
          // Concentric shockwaves radiating from center reacting live to voice energy
          final double acousticPulse = math.sin(dist * 12.0 - t * 8.0) * (0.3 + amplitude * 0.7);
          final double bounce = math.sin(t * 4.5 + phase * 0.4) * 0.3 + 0.5;

          alpha = 0.20 + 0.50 * bounce * (1.0 - dist * 0.4) + amplitude * 0.65 + acousticPulse * 0.3;
          radiusScale = 0.80 + 0.65 * bounce + amplitude * 1.8 + acousticPulse * 0.5;

          // Dynamic Color: Electric Neon Cyan -> Deep Cyber Blue -> Flash white at peak amplitude
          final baseListeningColor = Color.lerp(
            const Color(0xFF00F5FF),
            const Color(0xFF2979FF),
            dist.clamp(0.0, 1.0),
          )!;

          if (amplitude > 0.08) {
            final double flashFactor = (amplitude * (1.1 - dist)).clamp(0.0, 0.85);
            dotColor = Color.lerp(baseListeningColor, Colors.white, flashFactor)!;
          } else {
            dotColor = baseListeningColor;
          }

        } else if (state == 'thinking') {
          // Double-spiral revolving galaxy vortex with synaptic flashes
          final double spiralAngle = angle * 2.0 + t * 3.2 - dist * 5.0;
          final double vortex = (math.sin(spiralAngle) * 0.5 + 0.5);
          final double synapse = (math.sin(t * 6.0 + phase * 1.5) > 0.75) ? 0.35 : 0.0;

          alpha = 0.18 + 0.65 * vortex + synapse;
          radiusScale = 0.75 + 0.90 * vortex + synapse * 0.5;

          // Gradient: Electric Magenta -> Deep Cyber Violet
          dotColor = Color.lerp(
            const Color(0xFFFF007F),
            const Color(0xFF7C3AED),
            (vortex * 0.6 + dist * 0.4).clamp(0.0, 1.0),
          )!;

        } else {
          // Idle: Calm 2D Lissajous quantum breathing wave
          final double nx = c / (cols - 1) * 2 - 1;
          final double ny = r / (rows - 1) * 2 - 1;
          final double sweep = (math.sin(t * 0.75 + nx * 2.2) * math.cos(t * 0.55 + ny * 2.2) * 0.5 + 0.5);
          final double breath = (math.sin(t * 1.0 + phase) * 0.5 + 0.5);

          alpha = 0.16 + 0.28 * sweep + 0.15 * breath * (1.0 - dist * 0.5);
          radiusScale = 0.80 + 0.35 * sweep + 0.25 * breath;

          // Gradient: Frosted Platinum White core -> Cyber Sky Blue outer
          dotColor = Color.lerp(
            const Color(0xFFF1F5F9),
            const Color(0xFF38BDF8),
            (dist * 0.7 + 0.3).clamp(0.0, 1.0),
          )!;
        }

        alpha = alpha.clamp(0.06, 1.0);
        final double radius = math.max(0.4, radiusScale) * baseR;
        dots.add(_DotData(px: px, py: py, alpha: alpha, radius: radius, color: dotColor));
      }
    }

    // Single-pass GPU ambient glow layer (no outer circle strokes!)
    final Paint glowPaint = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0);

    canvas.saveLayer(
      Rect.fromLTWH(0, 0, size.width, size.height),
      glowPaint,
    );
    for (final d in dots) {
      canvas.drawCircle(
        Offset(d.px, d.py),
        d.radius * 2.0,
        Paint()..color = d.color.withOpacity(d.alpha * 0.38),
      );
    }
    canvas.restore();

    // Draw solid crisp dots on top
    final Paint dotPaint = Paint()..style = PaintingStyle.fill;
    for (final d in dots) {
      dotPaint.color = d.color.withOpacity(d.alpha);
      canvas.drawCircle(Offset(d.px, d.py), d.radius, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant DotMatrixPainter oldDelegate) {
    return oldDelegate.t != t ||
        oldDelegate.state != state ||
        oldDelegate.amplitude != amplitude;
  }
}

/// Lightweight data container for per-dot computed values.
class _DotData {
  final double px, py, alpha, radius;
  final Color color;
  const _DotData({
    required this.px,
    required this.py,
    required this.alpha,
    required this.radius,
    required this.color,
  });
}
