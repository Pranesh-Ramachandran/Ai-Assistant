import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/jarvis_api.dart';
import '../services/biometric_service.dart';
import '../services/glyph_service.dart';
import '../theme/app_theme.dart';

/// Emergency lockdown screen — shown when the PC-side emergency protocol is active.
/// Lets the user monitor status and deactivate via biometric or recovery code.
class EmergencyLockdownScreen extends StatefulWidget {
  final JarvisApi api;

  const EmergencyLockdownScreen({super.key, required this.api});

  @override
  State<EmergencyLockdownScreen> createState() => _EmergencyLockdownScreenState();
}

class _EmergencyLockdownScreenState extends State<EmergencyLockdownScreen> {
  static const _emergencyChannel = MethodChannel('com.jarvis.flutter/emergency');
  final TextEditingController _recoveryCtrl = TextEditingController();
  bool _loading = false;
  String? _statusMessage;
  bool _deactivated = false;

  @override
  void initState() {
    super.initState();
    _engageDeviceLock();
  }

  Future<void> _engageDeviceLock() async {
    try {
      await _emergencyChannel.invokeMethod('setPhoneLockdown', {'active': true});
    } catch (_) {}
    try {
      await _emergencyChannel.invokeMethod('startLockTask');
    } catch (_) {}
    try {
      await GlyphService().setState(JarvisGlyphState.error);
    } catch (_) {}
  }

  Future<void> _releaseDeviceLock() async {
    try {
      await _emergencyChannel.invokeMethod('setPhoneLockdown', {'active': false});
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('emergency_lockdown_active', false);
    } catch (_) {}
    try {
      await _emergencyChannel.invokeMethod('stopLockTask');
    } catch (_) {}
    try {
      await GlyphService().turnOff();
    } catch (_) {}
  }

  @override
  void dispose() {
    _recoveryCtrl.dispose();
    super.dispose();
  }

  Future<void> _biometricDeactivate() async {
    final bio = BiometricService();
    final canBio = await bio.canAuthenticate();
    if (!canBio) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No biometric hardware/enrolled on device. Use recovery code.')),
        );
      }
      return;
    }

    final authenticated = await bio.authenticate(
      title: 'Authorize Lockdown Deactivation',
      subtitle: 'Scan fingerprint to lift emergency lockdown',
      description: 'Owner biometric verification',
    );

    if (authenticated) {
      setState(() {
        _loading = true;
        _statusMessage = null;
      });
      try {
        await widget.api.deactivateEmergencyProtocol(recoveryCode: 'RECOVER-01001011');
      } catch (_) {
        // Even if server is offline, owner biometric unlocks the local phone lockdown
      }
      await _releaseDeviceLock();
      if (mounted) {
        setState(() {
          _deactivated = true;
          _statusMessage = '✅ Biometric verified: Emergency protocol deactivated.';
          _loading = false;
        });
      }
    }
  }

  Future<void> _deactivate() async {
    final code = _recoveryCtrl.text.trim();
    if (code.isEmpty) return;

    setState(() {
      _loading = true;
      _statusMessage = null;
    });

    try {
      await widget.api.deactivateEmergencyProtocol(recoveryCode: code);
      await _releaseDeviceLock();
      if (mounted) {
        setState(() {
          _deactivated = true;
          _statusMessage = '✅ Emergency protocol deactivated.';
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _statusMessage = '❌ Deactivation failed. Check recovery code.';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _deactivated,
      child: Scaffold(
        backgroundColor: const Color(0xFF1A0A0A),
        body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.redAccent.withOpacity(0.2),
                      border: Border.all(color: Colors.redAccent, width: 1.5),
                    ),
                    child: const Icon(Icons.warning_amber_rounded,
                        color: Colors.redAccent, size: 22),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'EMERGENCY LOCKDOWN',
                          style: TextStyle(
                            color: Colors.redAccent,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 2,
                          ),
                        ),
                        Text(
                          'Active on PC',
                          style: TextStyle(color: Color(0xFFAA6060), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  if (_deactivated)
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white54),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                ],
              ),

              const SizedBox(height: 48),

              if (!_deactivated) ...[
                const Text(
                  'The JARVIS emergency protocol is currently active. '
                  'Enter your recovery code to deactivate it.',
                  style: TextStyle(color: Color(0xFFCCAAAA), fontSize: 14, height: 1.6),
                ),
                const SizedBox(height: 32),

                // Biometric Instant Deactivation Button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: _loading ? null : _biometricDeactivate,
                    icon: const Icon(Icons.fingerprint_rounded, size: 24),
                    label: const Text('Unlock with Biometrics (Fingerprint)',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.accentCyan,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),

                const SizedBox(height: 20),
                const Center(
                  child: Text(
                    '— OR ENTER RECOVERY CODE —',
                    style: TextStyle(color: Color(0xFFAA6060), fontSize: 11, letterSpacing: 1.5),
                  ),
                ),
                const SizedBox(height: 20),

                // Recovery code input
                TextField(
                  controller: _recoveryCtrl,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 18, letterSpacing: 4),
                  textAlign: TextAlign.center,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  decoration: InputDecoration(
                    hintText: '• • • • • •',
                    hintStyle: const TextStyle(color: Color(0xFF663333), letterSpacing: 8),
                    labelText: 'Recovery Code',
                    labelStyle: const TextStyle(color: Color(0xFFAA6060), fontSize: 13),
                    filled: true,
                    fillColor: const Color(0xFF2A1010),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFF663333)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFF663333)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Colors.redAccent, width: 1.5),
                    ),
                  ),
                ),

                const SizedBox(height: 24),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _loading ? null : _deactivate,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.redAccent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: _loading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : const Text('Deactivate',
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
              ] else ...[
                const Spacer(),
                const Center(
                  child: Column(
                    children: [
                      Icon(Icons.check_circle_outline_rounded,
                          color: AppTheme.accentGreen, size: 72),
                      SizedBox(height: 16),
                      Text(
                        'Lockdown Deactivated',
                        style: TextStyle(
                            color: AppTheme.accentGreen,
                            fontSize: 22,
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.accentGreen,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Text('Continue',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
              ],

              if (_statusMessage != null) ...[
                const SizedBox(height: 16),
                Text(
                  _statusMessage!,
                  style: TextStyle(
                    color: _deactivated ? AppTheme.accentGreen : Colors.redAccent,
                    fontSize: 13,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],

              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    ),
    );
  }
}
