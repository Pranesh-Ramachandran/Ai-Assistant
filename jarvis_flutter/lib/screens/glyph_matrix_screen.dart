import 'package:flutter/material.dart';
import '../services/glyph_service.dart';
import '../services/native_bridge.dart';
import '../theme/app_theme.dart';

/// Cyberpunk Nothing Phone (2) Glyph Studio & LED Matrix Controller
class GlyphMatrixScreen extends StatefulWidget {
  const GlyphMatrixScreen({super.key});

  @override
  State<GlyphMatrixScreen> createState() => _GlyphMatrixScreenState();
}

class _GlyphMatrixScreenState extends State<GlyphMatrixScreen> {
  final GlyphService _glyph = GlyphService();
  final NativeBridge _bridge = NativeBridge();

  double _progressValue = 50.0;
  bool _torchOn = false;
  String _activePreset = 'Idle';

  @override
  void initState() {
    super.initState();
    _checkTorch();
    _glyph.addListener(_onGlyphChanged);
  }

  void _onGlyphChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _glyph.removeListener(_onGlyphChanged);
    super.dispose();
  }

  Future<void> _checkTorch() async {
    final state = await _bridge.getFlashlightState();
    if (mounted) {
      setState(() => _torchOn = state['is_on'] == true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isConnected = _glyph.isConnected;
    final isPhone2 = _glyph.isPhone2;

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'GLYPH MATRIX STUDIO',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            letterSpacing: 2.0,
            color: AppTheme.textPrimary,
          ),
        ),
        actions: [
          Row(
            children: [
              Text(
                _glyph.isEnabled ? 'ON' : 'OFF',
                style: TextStyle(
                  color: _glyph.isEnabled ? AppTheme.accentGreen : AppTheme.textHint,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Switch(
                value: _glyph.isEnabled,
                activeColor: AppTheme.accentGreen,
                onChanged: (val) async {
                  await _glyph.setEnabled(val);
                  if (mounted) {
                    setState(() {
                      if (!val) _activePreset = 'Off';
                    });
                  }
                },
              ),
            ],
          ),
          IconButton(
            icon: Icon(
              _torchOn ? Icons.flashlight_on_rounded : Icons.flashlight_off_rounded,
              color: _torchOn ? AppTheme.accentGreen : AppTheme.textHint,
            ),
            tooltip: 'Toggle Camera Torch',
            onPressed: () async {
              final s = await _bridge.toggleFlashlight(on: !_torchOn);
              if (mounted) setState(() => _torchOn = s);
            },
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          children: [
            // Status Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.bgCard,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isPhone2 ? AppTheme.borderGlow : Colors.redAccent.withOpacity(0.3),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: (isPhone2 ? AppTheme.accentBlue : Colors.orangeAccent).withOpacity(0.15),
                    ),
                    child: Icon(
                      Icons.lightbulb_rounded,
                      color: isPhone2 ? AppTheme.accentBlue : Colors.orangeAccent,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isPhone2 ? 'Nothing Phone (2) Detected' : 'Physical Hardware Ready',
                          style: const TextStyle(
                            color: AppTheme.textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isConnected
                              ? '11 LED Zones Connected • Debug Mode 1'
                              : 'Ketchum Glyph Proxy Link Active',
                          style: TextStyle(
                            color: isConnected ? AppTheme.accentGreen : AppTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: (isConnected ? AppTheme.accentGreen : AppTheme.accentBlue).withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _activePreset.toUpperCase(),
                      style: TextStyle(
                        color: isConnected ? AppTheme.accentGreen : AppTheme.accentBlue,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            // Visual Phone 2 Backplate Schematic
            Center(
              child: _Phone2BackplateWidget(
                activePreset: _activePreset,
                progress: _progressValue,
              ),
            ),

            const SizedBox(height: 24),

            // Section: JARVIS State Presets
            const Text(
              'JARVIS STATE PRESETS',
              style: TextStyle(
                color: AppTheme.textHint,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),

            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _PresetButton(
                  label: '🎙️ Listening',
                  desc: 'Center breathing pulse',
                  isActive: _activePreset == 'Listening',
                  onTap: () async {
                    setState(() => _activePreset = 'Listening');
                    await _glyph.setState(JarvisGlyphState.listening);
                  },
                ),
                _PresetButton(
                  label: '🧠 Thinking',
                  desc: 'Sequential chase loop',
                  isActive: _activePreset == 'Thinking',
                  onTap: () async {
                    setState(() => _activePreset = 'Thinking');
                    await _glyph.setState(JarvisGlyphState.thinking);
                  },
                ),
                _PresetButton(
                  label: '🔊 Speaking',
                  desc: 'Full contour steady',
                  isActive: _activePreset == 'Speaking',
                  onTap: () async {
                    setState(() => _activePreset = 'Speaking');
                    await _glyph.setState(JarvisGlyphState.speaking);
                  },
                ),
                _PresetButton(
                  label: '⚡ Alert',
                  desc: 'Double strobe pulse',
                  isActive: _activePreset == 'Alert',
                  onTap: () async {
                    setState(() => _activePreset = 'Alert');
                    await _glyph.setState(JarvisGlyphState.notification);
                  },
                ),
                _PresetButton(
                  label: '🛑 All Off',
                  desc: 'Turn off all LEDs',
                  isActive: _activePreset == 'Idle',
                  onTap: () async {
                    setState(() => _activePreset = 'Idle');
                    await _glyph.turnOff();
                  },
                ),
                _PresetButton(
                  label: '✨ Test Run',
                  desc: 'Choreographed burst',
                  isActive: _activePreset == 'Test Run',
                  onTap: () async {
                    setState(() => _activePreset = 'Test Run');
                    await _glyph.runTestSequence();
                  },
                ),
              ],
            ),

            const SizedBox(height: 24),

            // Section: 16-Segment Battery / Timer Indicator
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.bgCard,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.borderGlow),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        '16-SEGMENT C1 GLYPH BAR',
                        style: TextStyle(
                          color: AppTheme.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${_progressValue.toInt()}%',
                        style: const TextStyle(
                          color: AppTheme.accentBlue,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      activeTrackColor: AppTheme.accentBlue,
                      inactiveTrackColor: AppTheme.bgElevated,
                      thumbColor: Colors.white,
                      overlayColor: AppTheme.accentBlue.withOpacity(0.2),
                    ),
                    child: Slider(
                      value: _progressValue,
                      min: 0,
                      max: 100,
                      divisions: 16,
                      onChanged: (val) {
                        setState(() {
                          _progressValue = val;
                          _activePreset = 'Progress ${val.toInt()}%';
                        });
                        _glyph.setProgress(val.toInt());
                      },
                    ),
                  ),
                  const Text(
                    'Controls the physical segmented LED strip on the back of Nothing Phone (2)',
                    style: TextStyle(color: AppTheme.textHint, fontSize: 11),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 20),

            // Section: Direct Zone Triggers
            const Text(
              'INDIVIDUAL ZONE TRIGGERS',
              style: TextStyle(
                color: AppTheme.textHint,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                _ZoneChip(
                  label: 'Zone A',
                  sub: 'Cameras',
                  onTap: () => _glyph.breatheZone('A'),
                ),
                const SizedBox(width: 8),
                _ZoneChip(
                  label: 'Zone B',
                  sub: 'Slant',
                  onTap: () => _glyph.breatheZone('B'),
                ),
                const SizedBox(width: 8),
                _ZoneChip(
                  label: 'Zone C',
                  sub: 'Center Ring',
                  onTap: () => _glyph.breatheZone('C'),
                ),
                const SizedBox(width: 8),
                _ZoneChip(
                  label: 'Zone D',
                  sub: 'Line',
                  onTap: () => _glyph.breatheZone('D'),
                ),
                const SizedBox(width: 8),
                _ZoneChip(
                  label: 'Zone E',
                  sub: 'Dot',
                  onTap: () => _glyph.breatheZone('E'),
                ),
              ],
            ),

            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}

class _PresetButton extends StatelessWidget {
  final String label;
  final String desc;
  final bool isActive;
  final VoidCallback onTap;

  const _PresetButton({
    required this.label,
    required this.desc,
    required this.isActive,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Container(
        width: (MediaQuery.of(context).size.width - 60) / 2,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isActive ? AppTheme.accentBlue.withOpacity(0.18) : AppTheme.bgCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isActive ? AppTheme.accentBlue : AppTheme.borderGlow,
            width: isActive ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(
                color: isActive ? AppTheme.accentBlue : AppTheme.textPrimary,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              desc,
              style: const TextStyle(color: AppTheme.textHint, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoneChip extends StatelessWidget {
  final String label;
  final String sub;
  final VoidCallback onTap;

  const _ZoneChip({
    required this.label,
    required this.sub,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.bgElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppTheme.borderGlow),
          ),
          child: Column(
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: AppTheme.textPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                style: const TextStyle(color: AppTheme.textHint, fontSize: 9),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Visual Schematic representation of Nothing Phone (2) transparent back
class _Phone2BackplateWidget extends StatelessWidget {
  final String activePreset;
  final double progress;

  const _Phone2BackplateWidget({
    required this.activePreset,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final bool isLit = activePreset != 'Idle';
    final Color ledColor = Colors.white;

    return Container(
      width: 170,
      height: 310,
      decoration: BoxDecoration(
        color: const Color(0xFF14171E),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: const Color(0xFF2C3240), width: 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.5),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Upper Left Camera Ring (Zone A)
          Positioned(
            top: 36,
            left: 28,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: (isLit && (activePreset == 'Speaking' || activePreset == 'Test Run'))
                      ? ledColor
                      : Colors.white24,
                  width: 2.5,
                ),
              ),
            ),
          ),

          // Diagonal Slant Bar (Zone B)
          Positioned(
            top: 48,
            right: 32,
            child: Transform.rotate(
              angle: 0.6,
              child: Container(
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: (isLit && (activePreset == 'Thinking' || activePreset == 'Speaking' || activePreset == 'Test Run'))
                      ? ledColor
                      : Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),

          // Central Wireless Charging Ring (Zone C)
          Positioned(
            top: 105,
            child: Container(
              width: 100,
              height: 100,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: (isLit && (activePreset == 'Listening' || activePreset == 'Speaking' || activePreset == 'Test Run'))
                      ? ledColor
                      : Colors.white24,
                  width: 3.5,
                ),
              ),
            ),
          ),

          // Bottom Vertical Indicator Line (Zone D)
          Positioned(
            bottom: 44,
            child: Container(
              width: 4,
              height: 36,
              decoration: BoxDecoration(
                color: (isLit && (activePreset == 'Alert' || activePreset == 'Test Run'))
                    ? ledColor
                    : Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),

          // Bottom Dot (Zone E)
          Positioned(
            bottom: 26,
            child: Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: (isLit && (activePreset == 'Alert' || activePreset == 'Test Run'))
                    ? ledColor
                    : Colors.white24,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
