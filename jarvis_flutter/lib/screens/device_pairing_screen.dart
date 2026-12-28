import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/jarvis_api.dart';
import '../services/biometric_service.dart';
import '../screens/emergency_lockdown_screen.dart';
import '../theme/app_theme.dart';

/// Devices tab — embedded in the main HomeScreen 4-tab shell.
/// Has 3 internal sub-tabs: Pair Device, Devices, Safety.
class DevicePairingScreen extends StatefulWidget {
  const DevicePairingScreen({super.key});

  @override
  State<DevicePairingScreen> createState() => _DevicePairingScreenState();
}

class _DevicePairingScreenState extends State<DevicePairingScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // No Scaffold — this is embedded inside HomeScreen's IndexedStack
    return SafeArea(
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: [AppTheme.accentBlue, AppTheme.accentPurple],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.accentBlue.withOpacity(0.4),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                  child: const Icon(Icons.devices_rounded, color: Colors.white, size: 15),
                ),
                const SizedBox(width: 10),
                Text(
                  'Device Management',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: AppTheme.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Internal sub-tabs
          TabBar(
            controller: _tabs,
            labelColor: AppTheme.accentBlue,
            unselectedLabelColor: AppTheme.textHint,
            indicatorColor: AppTheme.accentBlue,
            indicatorWeight: 2.5,
            labelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, letterSpacing: 0.3),
            tabs: const [
              Tab(icon: Icon(Icons.qr_code_rounded, size: 18), text: 'Pair Device'),
              Tab(icon: Icon(Icons.device_hub_rounded, size: 18), text: 'Devices'),
              Tab(icon: Icon(Icons.shield_rounded, size: 18), text: 'Safety'),
            ],
          ),
          // Tab content
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: const [_PairTab(), _DevicesTab(), _SafetyTab()],
            ),
          ),
        ],
      ),
    );
  }
}

// ── TAB 1: Pair Device ────────────────────────────────────────────────────────

class _PairTab extends StatefulWidget {
  const _PairTab();
  @override
  State<_PairTab> createState() => _PairTabState();
}

class _PairTabState extends State<_PairTab> with AutomaticKeepAliveClientMixin {
  bool _generating = false;
  String? _generatedCode;
  int _ttlRemaining = 0;
  Timer? _countdown;

  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _nameCtrl = TextEditingController();
  bool _claiming = false;
  String? _claimSuccess;
  String? _claimError;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _countdown?.cancel();
    _codeCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _generateCode() async {
    setState(() { _generating = true; _generatedCode = null; _claimSuccess = null; _claimError = null; });
    _countdown?.cancel();
    try {
      final api = context.read<JarvisApi>();
      final result = await api.createPairingCode(
        name: 'Phone Pairing',
        deviceType: 'phone',
        capabilities: const ['lock', 'shutdown', 'status'],
        ttlSeconds: 300,
      );
      final code = result['code']?.toString() ?? result['pairing_code']?.toString() ?? '';
      final ttl = (result['ttl_seconds'] as num?)?.toInt() ?? 300;
      if (!mounted) return;
      setState(() { _generating = false; _generatedCode = code; _ttlRemaining = ttl; });
      _countdown = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() => _ttlRemaining--);
        if (_ttlRemaining <= 0) { _countdown?.cancel(); if (mounted) setState(() => _generatedCode = null); }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _generating = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e'), backgroundColor: Colors.redAccent));
    }
  }

  Future<void> _claimCode() async {
    final code = _codeCtrl.text.trim().toUpperCase();
    final name = _nameCtrl.text.trim();
    if (code.isEmpty || name.isEmpty) { setState(() => _claimError = 'Enter both a pairing code and device name.'); return; }
    setState(() { _claiming = true; _claimError = null; _claimSuccess = null; });
    try {
      final api = context.read<JarvisApi>();
      final result = await api.claimPairingCode(code: code, name: name, platform: 'android', capabilities: const ['lock', 'shutdown', 'status']);
      if (!mounted) return;
      final deviceId = result['device_id']?.toString() ?? '';
      setState(() {
        _claiming = false;
        _claimSuccess = deviceId.isNotEmpty ? 'Paired! Device ID: $deviceId' : 'Paired successfully!';
      });
      _codeCtrl.clear();
      _nameCtrl.clear();
    } catch (e) {
      if (!mounted) return;
      setState(() { _claiming = false; _claimError = 'Pairing failed. Check the code and try again.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionHeader(icon: Icons.add_link_rounded, color: AppTheme.accentBlue, title: 'Generate a Pairing Code', subtitle: 'Create a one-time code so another device can connect to ASTRA.')
              .animate().fadeIn(delay: 50.ms).slideY(begin: 0.1),
          const SizedBox(height: 16),
          if (_generatedCode != null)
            _CodeDisplay(code: _generatedCode!, ttlRemaining: _ttlRemaining,
              onCopy: () {
                Clipboard.setData(ClipboardData(text: _generatedCode!));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied!'), duration: Duration(seconds: 2)));
              },
              onRefresh: _generateCode,
            ).animate().fadeIn(duration: 300.ms).scale(begin: const Offset(0.95, 0.95))
          else
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _generating ? null : _generateCode,
                icon: _generating ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.generating_tokens_rounded),
                label: Text(_generating ? 'Generating...' : 'Generate Pairing Code'),
                style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 16), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              ),
            ).animate().fadeIn(delay: 100.ms),
          const SizedBox(height: 32),
          const Divider(color: AppTheme.divider),
          const SizedBox(height: 24),
          _SectionHeader(icon: Icons.smartphone_rounded, color: AppTheme.accentPurple, title: 'Register This Phone', subtitle: 'Enter a code generated by another ASTRA client to pair this phone.')
              .animate().fadeIn(delay: 150.ms).slideY(begin: 0.1),
          const SizedBox(height: 16),
          _StyledTextField(controller: _nameCtrl, label: 'Device Name', hint: 'e.g. My Pixel 9', icon: Icons.label_outline_rounded, enabled: !_claiming)
              .animate().fadeIn(delay: 200.ms),
          const SizedBox(height: 12),
          _StyledTextField(controller: _codeCtrl, label: 'Pairing Code', hint: 'e.g. A1B2C3', icon: Icons.pin_rounded, isCode: true, enabled: !_claiming)
              .animate().fadeIn(delay: 250.ms),
          const SizedBox(height: 16),
          if (_claimError != null) _FeedbackBanner(message: _claimError!, isError: true).animate().fadeIn().slideY(begin: -0.1),
          if (_claimSuccess != null) _FeedbackBanner(message: _claimSuccess!, isError: false).animate().fadeIn().slideY(begin: -0.1),
          if (_claimError != null || _claimSuccess != null) const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _claiming ? null : _claimCode,
              icon: _claiming ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.link_rounded),
              label: Text(_claiming ? 'Pairing...' : 'Pair This Phone'),
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentPurple, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 16), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)), textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ).animate().fadeIn(delay: 300.ms),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

// ── TAB 2: Devices ────────────────────────────────────────────────────────────

class _DevicesTab extends StatefulWidget {
  const _DevicesTab();
  @override
  State<_DevicesTab> createState() => _DevicesTabState();
}

class _DevicesTabState extends State<_DevicesTab> with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _devices = [];
  bool _loading = true;
  String? _error;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() { super.initState(); _loadDevices(); }

  Future<void> _loadDevices() async {
    setState(() { _loading = true; _error = null; });
    try {
      final api = context.read<JarvisApi>();
      List<Map<String, dynamic>> devices;
      try {
        devices = await api.listDevices();
      } catch (_) {
        // Retry once after auto-discovering active host (USB reverse vs LAN)
        final ok = await api.ping();
        if (!ok) rethrow;
        devices = await api.listDevices();
      }
      if (!mounted) return;
      setState(() { _devices = devices; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _error = 'Could not load devices. Is the ASTRA server running?'; _loading = false; });
    }
  }

  Future<void> _revokeDevice(String deviceId, String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppTheme.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('Revoke Device', style: TextStyle(color: AppTheme.textPrimary)),
        content: Text('Remove "$name" from ASTRA? It will no longer be able to send commands.', style: const TextStyle(color: AppTheme.textSecondary, height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel', style: TextStyle(color: AppTheme.textHint))),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
            child: const Text('Revoke'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final api = context.read<JarvisApi>();
      await api.revokeDevice(deviceId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$name revoked.'), backgroundColor: AppTheme.accentGreen));
      await _loadDevices();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Failed to revoke device.'), backgroundColor: Colors.redAccent));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const Center(child: CircularProgressIndicator(color: AppTheme.accentBlue));
    if (_error != null) return _ErrorState(message: _error!, onRetry: _loadDevices);
    return RefreshIndicator(
      color: AppTheme.accentBlue,
      backgroundColor: AppTheme.bgCard,
      onRefresh: _loadDevices,
      child: _devices.isEmpty
          ? _EmptyDevices(onRefresh: _loadDevices)
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _devices.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) return _DeviceListHeader(count: _devices.length).animate().fadeIn(delay: 50.ms);
                final device = _devices[i - 1];
                return _DeviceCard(
                  device: device,
                  onRevoke: () => _revokeDevice(device['device_id']?.toString() ?? '', device['name']?.toString() ?? 'Unknown'),
                ).animate().fadeIn(delay: (i * 60).ms).slideY(begin: 0.1, duration: 280.ms, curve: Curves.easeOut);
              },
            ),
    );
  }
}

// ── Shared widgets ─────────────────────────────────────────────────────────────

class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  const _SectionHeader({required this.icon, required this.color, required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(width: 38, height: 38, decoration: BoxDecoration(shape: BoxShape.circle, color: color.withOpacity(0.12)), child: Icon(icon, color: color, size: 19)),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.w600, fontSize: 15)),
              const SizedBox(height: 2),
              Text(subtitle, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, height: 1.4)),
            ],
          ),
        ),
      ],
    );
  }
}

class _CodeDisplay extends StatelessWidget {
  final String code;
  final int ttlRemaining;
  final VoidCallback onCopy;
  final VoidCallback onRefresh;
  const _CodeDisplay({required this.code, required this.ttlRemaining, required this.onCopy, required this.onRefresh});

  String get _timeStr {
    final m = (ttlRemaining ~/ 60).toString().padLeft(2, '0');
    final s = (ttlRemaining % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Color get _timerColor {
    if (ttlRemaining > 120) return AppTheme.accentGreen;
    if (ttlRemaining > 30) return Colors.amber;
    return Colors.redAccent;
  }

  String get _displayCode => code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [AppTheme.accentBlue.withOpacity(0.06), AppTheme.accentPurple.withOpacity(0.06)]),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.accentBlue.withOpacity(0.25), width: 1.5),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: _timerColor.withOpacity(0.1), borderRadius: BorderRadius.circular(20), border: Border.all(color: _timerColor.withOpacity(0.35))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.timer_outlined, color: _timerColor, size: 13),
              const SizedBox(width: 4),
              Text('Expires in $_timeStr', style: TextStyle(color: _timerColor, fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.3)),
            ]),
          ),
          const SizedBox(height: 20),
          Text(_displayCode, style: const TextStyle(color: AppTheme.accentBlue, fontSize: 36, fontWeight: FontWeight.w800, letterSpacing: 10)),
          const SizedBox(height: 6),
          const Text('Share this code with the device to connect', style: TextStyle(color: AppTheme.textHint, fontSize: 12)),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: OutlinedButton.icon(onPressed: onCopy, icon: const Icon(Icons.copy_rounded, size: 16), label: const Text('Copy'), style: OutlinedButton.styleFrom(foregroundColor: AppTheme.accentBlue, side: const BorderSide(color: AppTheme.accentBlue), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), padding: const EdgeInsets.symmetric(vertical: 12)))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton.icon(onPressed: onRefresh, icon: const Icon(Icons.refresh_rounded, size: 16), label: const Text('New Code'), style: OutlinedButton.styleFrom(foregroundColor: AppTheme.accentPurple, side: const BorderSide(color: AppTheme.accentPurple), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), padding: const EdgeInsets.symmetric(vertical: 12)))),
          ]),
        ],
      ),
    );
  }
}

class _StyledTextField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final IconData icon;
  final bool isCode;
  final bool enabled;
  const _StyledTextField({required this.controller, required this.label, required this.hint, required this.icon, this.isCode = false, this.enabled = true});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      textCapitalization: isCode ? TextCapitalization.characters : TextCapitalization.words,
      style: TextStyle(color: AppTheme.textPrimary, fontSize: isCode ? 18 : 14, fontWeight: isCode ? FontWeight.w700 : FontWeight.normal, letterSpacing: isCode ? 4 : 0),
      decoration: InputDecoration(
        labelText: label, hintText: hint,
        prefixIcon: Icon(icon, color: AppTheme.accentBlue, size: 18),
        labelStyle: const TextStyle(color: AppTheme.textHint, fontSize: 13),
        hintStyle: const TextStyle(color: AppTheme.textHint, fontSize: 13),
        filled: true, fillColor: AppTheme.bgElevated,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.borderGlow)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.borderGlow)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.accentBlue, width: 1.5)),
        isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    );
  }
}

class _FeedbackBanner extends StatelessWidget {
  final String message;
  final bool isError;
  const _FeedbackBanner({required this.message, required this.isError});

  @override
  Widget build(BuildContext context) {
    final color = isError ? Colors.redAccent : AppTheme.accentGreen;
    final icon = isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: color.withOpacity(0.35))),
      child: Row(children: [
        Icon(icon, color: color, size: 16),
        const SizedBox(width: 8),
        Expanded(child: Text(message, style: TextStyle(color: color, fontSize: 12, height: 1.4))),
      ]),
    );
  }
}

class _DeviceListHeader extends StatelessWidget {
  final int count;
  const _DeviceListHeader({required this.count});
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        Text('$count device${count == 1 ? '' : 's'} connected', style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w500)),
        const Spacer(),
        const Text('Pull to refresh', style: TextStyle(color: AppTheme.textHint, fontSize: 11)),
        const SizedBox(width: 4),
        const Icon(Icons.arrow_downward_rounded, color: AppTheme.textHint, size: 11),
      ]),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  final Map<String, dynamic> device;
  final VoidCallback onRevoke;
  const _DeviceCard({required this.device, required this.onRevoke});

  @override
  Widget build(BuildContext context) {
    final name = device['name']?.toString() ?? 'Unknown Device';
    final deviceType = device['device_type']?.toString() ?? device['type']?.toString() ?? 'unknown';
    final status = device['status']?.toString() ?? 'unknown';
    final deviceId = device['device_id']?.toString() ?? '';
    final platform = device['platform']?.toString() ?? '';
    final capabilities = (device['capabilities'] as List?)?.map((e) => e.toString()).toList() ?? [];
    final isOnline = status == 'online';

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppTheme.bgCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isOnline ? AppTheme.accentGreen.withOpacity(0.25) : AppTheme.borderGlow, width: 1.5),
        boxShadow: [BoxShadow(color: (isOnline ? AppTheme.accentGreen : Colors.black).withOpacity(0.05), blurRadius: 12, offset: const Offset(0, 4))],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Container(width: 42, height: 42, decoration: BoxDecoration(shape: BoxShape.circle, color: _deviceColor(deviceType).withOpacity(0.12)), child: Icon(_deviceIcon(deviceType), color: _deviceColor(deviceType), size: 20)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: const TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.w600, fontSize: 15)),
                  const SizedBox(height: 2),
                  Row(children: [
                    Container(width: 7, height: 7, decoration: BoxDecoration(shape: BoxShape.circle, color: isOnline ? AppTheme.accentGreen : AppTheme.textHint)),
                    const SizedBox(width: 5),
                    Text(isOnline ? 'Online' : _capitalize(status), style: TextStyle(color: isOnline ? AppTheme.accentGreen : AppTheme.textHint, fontSize: 12, fontWeight: FontWeight.w500)),
                    if (platform.isNotEmpty) ...[
                      const Text(' · ', style: TextStyle(color: AppTheme.textHint, fontSize: 12)),
                      Text(_capitalize(platform), style: const TextStyle(color: AppTheme.textHint, fontSize: 12)),
                    ],
                  ]),
                ]),
              ),
              IconButton(
                onPressed: onRevoke,
                tooltip: 'Revoke device',
                style: IconButton.styleFrom(backgroundColor: Colors.redAccent.withOpacity(0.08), padding: const EdgeInsets.all(8)),
                icon: const Icon(Icons.link_off_rounded, color: Colors.redAccent, size: 18),
              ),
            ]),
            if (capabilities.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(color: AppTheme.divider, height: 1),
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: capabilities.map((cap) => _CapabilityChip(label: cap)).toList()),
            ],
            if (deviceId.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('ID: ${deviceId.length > 20 ? '${deviceId.substring(0, 20)}…' : deviceId}', style: const TextStyle(color: AppTheme.textHint, fontSize: 10, letterSpacing: 0.5, fontFamily: 'monospace')),
            ],
          ],
        ),
      ),
    );
  }

  IconData _deviceIcon(String type) {
    switch (type.toLowerCase()) {
      case 'phone': return Icons.smartphone_rounded;
      case 'tablet': return Icons.tablet_rounded;
      case 'pc': case 'desktop': case 'computer': return Icons.computer_rounded;
      case 'watch': return Icons.watch_rounded;
      default: return Icons.devices_other_rounded;
    }
  }

  Color _deviceColor(String type) {
    switch (type.toLowerCase()) {
      case 'phone': return AppTheme.accentBlue;
      case 'tablet': return AppTheme.accentCyan;
      case 'pc': case 'desktop': case 'computer': return AppTheme.accentPurple;
      default: return AppTheme.accentGreen;
    }
  }

  String _capitalize(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
}

class _CapabilityChip extends StatelessWidget {
  final String label;
  const _CapabilityChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final color = _colorFor(label);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: color.withOpacity(0.08), borderRadius: BorderRadius.circular(20), border: Border.all(color: color.withOpacity(0.3))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(_iconFor(label), color: color, size: 11),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w500, letterSpacing: 0.2)),
      ]),
    );
  }

  Color _colorFor(String cap) {
    switch (cap.toLowerCase()) {
      case 'lock': return Colors.redAccent;
      case 'shutdown': return Colors.deepOrange;
      case 'status': return AppTheme.accentBlue;
      case 'screen': return AppTheme.accentPurple;
      default: return AppTheme.accentGreen;
    }
  }

  IconData _iconFor(String cap) {
    switch (cap.toLowerCase()) {
      case 'lock': return Icons.lock_outline_rounded;
      case 'shutdown': return Icons.power_settings_new_rounded;
      case 'status': return Icons.bar_chart_rounded;
      case 'screen': return Icons.screenshot_monitor_rounded;
      default: return Icons.check_circle_outline_rounded;
    }
  }
}

class _EmptyDevices extends StatelessWidget {
  final VoidCallback onRefresh;
  const _EmptyDevices({required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return ListView(children: [
      SizedBox(
        height: MediaQuery.of(context).size.height * 0.55,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(width: 72, height: 72, decoration: BoxDecoration(shape: BoxShape.circle, color: AppTheme.accentBlue.withOpacity(0.08)), child: const Icon(Icons.device_hub_rounded, color: AppTheme.accentBlue, size: 34))
              .animate(onPlay: (c) => c.repeat(reverse: true)).scaleXY(begin: 1.0, end: 1.08, duration: 1800.ms, curve: Curves.easeInOut),
          const SizedBox(height: 20),
          const Text('No devices paired yet', style: TextStyle(color: AppTheme.textPrimary, fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text('Generate a pairing code from the\n"Pair Device" tab to connect one.', style: TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.5), textAlign: TextAlign.center),
          const SizedBox(height: 24),
          OutlinedButton.icon(onPressed: onRefresh, icon: const Icon(Icons.refresh_rounded, size: 16), label: const Text('Refresh'), style: OutlinedButton.styleFrom(foregroundColor: AppTheme.accentBlue, side: const BorderSide(color: AppTheme.accentBlue), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)))),
        ]),
      ),
    ]);
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.wifi_off_rounded, color: Colors.redAccent, size: 48),
          const SizedBox(height: 16),
          Text(message, style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13, height: 1.5), textAlign: TextAlign.center),
          const SizedBox(height: 20),
          ElevatedButton.icon(onPressed: onRetry, icon: const Icon(Icons.refresh_rounded), label: const Text('Retry'), style: ElevatedButton.styleFrom(backgroundColor: AppTheme.accentBlue, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)))),
        ]),
      ),
    );
  }
}

// ── TAB 3: Safety (Emergency Protocol) ────────────────────────────────────────

class _SafetyTab extends StatefulWidget {
  const _SafetyTab();

  @override
  State<_SafetyTab> createState() => _SafetyTabState();
}

class _SafetyTabState extends State<_SafetyTab> with AutomaticKeepAliveClientMixin {
  bool _loading = false;
  bool _lockdownActive = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _checkStatus();
  }

  Future<void> _checkStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final localLock = prefs.getBool('emergency_lockdown_active') ?? false;

    try {
      final api = context.read<JarvisApi>();
      final status = await api.getEmergencyStatus();
      if (!mounted) return;
      final serverActive = status['active'] == true || status['status'] == 'active' || (status['level'] != null && (status['level'] as num) > 0);
      setState(() {
        _lockdownActive = serverActive || localLock;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _lockdownActive = localLock;
      });
    }
  }

  Future<void> _triggerEmergencyProtocol() async {
    // Require biometric approval before triggering
    final bio = BiometricService();
    final canBio = await bio.canAuthenticate();

    if (!canBio) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Biometric verification required to activate Emergency Protocol.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final authenticated = await bio.authenticate(
      title: 'Authorize Emergency Lockdown',
      subtitle: 'Scan fingerprint to activate system-wide lockdown',
      description: 'Owner biometric verification required for emergency protocol',
    );

    if (!authenticated) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Biometric authentication failed or canceled.'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _loading = true);

    try {
      final api = context.read<JarvisApi>();
      await api.biometricActivateEmergencyProtocol(
        code: '01001011',
        level: 2,
        actions: const ['lock', 'network_restrict'],
        reason: 'Manually triggered via ASTRA Safety Tab with Biometric Authorization',
      );
    } catch (e) {
      debugPrint('[SafetyTab] Server activation error: $e');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('emergency_lockdown_active', true);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _loading = false;
      _lockdownActive = true;
    });

    final api = context.read<JarvisApi>();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EmergencyLockdownScreen(api: api),
      ),
    ).then((_) => _checkStatus());
  }

  void _openLockdownScreen() {
    final api = context.read<JarvisApi>();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => EmergencyLockdownScreen(api: api),
      ),
    ).then((_) => _checkStatus());
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionHeader(
            icon: Icons.shield_outlined,
            color: Colors.redAccent,
            title: 'ASTRA Safety & Emergency Protocol',
            subtitle: 'High-security defense controls requiring owner biometric verification.',
          ).animate().fadeIn(delay: 50.ms).slideY(begin: 0.1),

          const SizedBox(height: 20),

          // Status Card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: _lockdownActive
                  ? Colors.redAccent.withOpacity(0.12)
                  : AppTheme.bgCard,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _lockdownActive ? Colors.redAccent : AppTheme.borderGlow,
                width: 1.5,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      _lockdownActive ? Icons.lock_rounded : Icons.lock_open_rounded,
                      color: _lockdownActive ? Colors.redAccent : AppTheme.accentGreen,
                      size: 24,
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _lockdownActive ? 'EMERGENCY LOCKDOWN ACTIVE' : 'Security Status: Normal',
                          style: TextStyle(
                            color: _lockdownActive ? Colors.redAccent : AppTheme.accentGreen,
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            letterSpacing: 0.5,
                          ),
                        ),
                        Text(
                          _lockdownActive
                              ? 'PC Neural Grid & Mobile are locked'
                              : 'All systems operational',
                          style: const TextStyle(
                            color: AppTheme.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (_lockdownActive) ...[
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _openLockdownScreen,
                      icon: const Icon(Icons.key_rounded, size: 18),
                      label: const Text('Enter Recovery Flow / Deactivate'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.redAccent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ).animate().fadeIn(delay: 100.ms),

          const SizedBox(height: 28),
          const Divider(color: AppTheme.divider),
          const SizedBox(height: 20),

          // Protocol Trigger Section
          const Text(
            'Emergency Protocol Activation',
            style: TextStyle(
              color: AppTheme.textPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Activating the Emergency Protocol locks all PC displays, terminates unauthorized active sessions, enforces device lock, and alerts trusted nodes. To prevent accidental triggers, this requires hardware biometric authentication.',
            style: TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12.5,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 20),

          // Biometric Activation Button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: (_loading || _lockdownActive) ? null : _triggerEmergencyProtocol,
              icon: _loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.fingerprint_rounded, size: 22),
              label: Text(_lockdownActive ? 'Protocol Already Active' : 'Authorize Emergency Lockdown'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent.shade700,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
              ),
            ),
          ).animate().fadeIn(delay: 150.ms),

          const SizedBox(height: 24),

          // Info box
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.bgSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.borderGlow),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline_rounded, color: AppTheme.accentAmber, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Deactivation requires owner fingerprint verification or the master recovery code: RECOVER-01001011',
                    style: TextStyle(
                      color: AppTheme.textHint,
                      fontSize: 12,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ).animate().fadeIn(delay: 200.ms),
        ],
      ),
    );
  }
}
