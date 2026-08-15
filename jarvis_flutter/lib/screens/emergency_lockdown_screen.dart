import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/jarvis_api.dart';

/// Mobile Emergency Lockdown Screen.
/// Covers the entire screen, enables Android LockTask (kiosk pinning),
/// and requires the JARVIS recovery code or server deactivation to unlock.
class EmergencyLockdownScreen extends StatefulWidget {
  final JarvisApi api;
  final VoidCallback? onUnlocked;

  const EmergencyLockdownScreen({
    super.key,
    required this.api,
    this.onUnlocked,
  });

  @override
  State<EmergencyLockdownScreen> createState() => _EmergencyLockdownScreenState();
}

class _EmergencyLockdownScreenState extends State<EmergencyLockdownScreen> {
  static const MethodChannel _emergencyChannel = MethodChannel('com.jarvis.flutter/emergency');

  final TextEditingController _codeCtrl = TextEditingController();
  Timer? _statusTimer;
  bool _isLoading = false;
  String _errorMessage = '';
  String _statusText = 'EMERGENCY PROTOCOL 01001011 ACTIVE';

  @override
  void initState() {
    super.initState();
    _enableLockdownMode();
    // Poll server every 3 seconds to check if emergency is deactivated
    _statusTimer = Timer.periodic(const Duration(seconds: 3), (_) => _checkServerStatus());
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _enableLockdownMode() async {
    // Save to SharedPreferences so it persists across reboots
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('emergency_lockdown_active', true);

    try {
      // Trigger native Kiosk pinning mode
      await _emergencyChannel.invokeMethod('startLockTask');
    } catch (_) {}

    try {
      // Trigger native screen lock
      await _emergencyChannel.invokeMethod('lockDevice');
    } catch (_) {}
  }

  Future<void> _disableLockdownMode() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('emergency_lockdown_active', false);

    try {
      await _emergencyChannel.invokeMethod('stopLockTask');
    } catch (_) {}

    widget.onUnlocked?.call();
  }

  Future<void> _checkServerStatus() async {
    try {
      final res = await widget.api.getEmergencyStatus();
      final emergency = res['emergency'] as Map<String, dynamic>?;
      if (emergency != null && emergency['active'] == false) {
        _statusTimer?.cancel();
        await _disableLockdownMode();
        if (mounted) {
          Navigator.of(context).pop();
        }
      }
    } catch (_) {}
  }

  Future<void> _attemptUnlock() async {
    final code = _codeCtrl.text.trim();
    if (code.isEmpty) return;

    setState(() {
      _isLoading = true;
      _errorMessage = '';
    });

    try {
      final res = await widget.api.deactivateEmergencyProtocol(recoveryCode: code);
      if (res['ok'] == true) {
        _statusTimer?.cancel();
        await _disableLockdownMode();
        if (mounted) {
          Navigator.of(context).pop();
        }
      } else {
        setState(() {
          _errorMessage = res['error']?.toString() ?? 'Invalid recovery code';
          _isLoading = false;
        });
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Invalid recovery code or server offline';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false, // Prevent back button exit
      child: Scaffold(
        backgroundColor: const Color(0xFF0F0404),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Spacer(),

                // Warning Shield Icon
                Container(
                  width: 96,
                  height: 96,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.red.withOpacity(0.15),
                    border: Border.all(color: Colors.red, width: 2),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.red.withOpacity(0.4),
                        blurRadius: 24,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.security,
                    color: Colors.red,
                    size: 48,
                  ),
                ),

                const SizedBox(height: 24),

                Text(
                  'SYSTEM LOCKDOWN',
                  style: const TextStyle(
                    color: Colors.red,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 3,
                  ),
                ),

                const SizedBox(height: 8),

                Text(
                  _statusText,
                  style: TextStyle(
                    color: Colors.red.shade200,
                    fontSize: 12,
                    letterSpacing: 1.5,
                  ),
                ),

                const SizedBox(height: 32),

                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E0A0A),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.red.withOpacity(0.3)),
                  ),
                  child: Column(
                    children: [
                      const Text(
                        'ENTER RECOVERY CODE TO UNLOCK',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1,
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _codeCtrl,
                        obscureText: true,
                        keyboardType: TextInputType.text,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          letterSpacing: 4,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: InputDecoration(
                          hintText: '••••••••',
                          hintStyle: TextStyle(color: Colors.white.withOpacity(0.3)),
                          filled: true,
                          fillColor: Colors.black45,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: Colors.red.withValues(alpha: 0.5)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: Colors.red, width: 2),
                          ),
                        ),
                        onSubmitted: (_) => _attemptUnlock(),
                      ),
                      if (_errorMessage.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          _errorMessage,
                          style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: ElevatedButton(
                          onPressed: _isLoading ? null : _attemptUnlock,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.red.shade800,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: _isLoading
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                                )
                              : const Text(
                                  'UNLOCK DEVICE',
                                  style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.5),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),

                const Spacer(),

                Text(
                  'JARVIS Security System v3.0 • Hardware Node Enforced',
                  style: TextStyle(color: Colors.white.withOpacity(0.3), fontSize: 10),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
