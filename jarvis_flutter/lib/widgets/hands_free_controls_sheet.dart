import 'package:flutter/material.dart';
import '../services/free_wake_word_service.dart';
import '../theme/app_theme.dart';

class HandsFreeControlsSheet extends StatefulWidget {
  const HandsFreeControlsSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.bgSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const HandsFreeControlsSheet(),
    );
  }

  @override
  State<HandsFreeControlsSheet> createState() => _HandsFreeControlsSheetState();
}

class _HandsFreeControlsSheetState extends State<HandsFreeControlsSheet> {
  final _wakeService = FreeWakeWordService();
  final _sosController = TextEditingController();

  bool _loading = true;
  bool _drivingOrChargingOnly = false;
  List<String> _history = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final drivingOnly = await _wakeService.getDrivingOrChargingOnly();
    final sos = await _wakeService.getSosNumber();
    final history = await _wakeService.getCommandHistory();
    if (!mounted) return;
    setState(() {
      _drivingOrChargingOnly = drivingOnly;
      _sosController.text = sos;
      _history = history;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _sosController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 14,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: _loading
            ? const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.tune_rounded, color: AppTheme.accentCyan, size: 20),
                      const SizedBox(width: 8),
                      const Text(
                        'Driving & Battery Controls',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Listen only when driving or charging',
                      style: TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                    ),
                    subtitle: const Text(
                      'Pauses background mic when idle to save battery.',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                    ),
                    value: _drivingOrChargingOnly,
                    activeColor: AppTheme.accentGreen,
                    onChanged: (v) async {
                      setState(() => _drivingOrChargingOnly = v);
                      await _wakeService.setDrivingOrChargingOnly(v);
                    },
                  ),
                  const Divider(height: 20),
                  const Text(
                    'SOS Emergency Number',
                    style: TextStyle(
                      color: AppTheme.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _sosController,
                          keyboardType: TextInputType.phone,
                          style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14),
                          decoration: const InputDecoration(
                            hintText: 'Defaults to 112 if empty',
                            hintStyle: TextStyle(color: AppTheme.textSecondary),
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () async {
                          await _wakeService.setSosNumber(_sosController.text.trim());
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('SOS number saved')),
                            );
                          }
                        },
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  Row(
                    children: [
                      const Text(
                        'Recent Voice Commands',
                        style: TextStyle(
                          color: AppTheme.textPrimary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      if (_history.isNotEmpty)
                        TextButton(
                          onPressed: () async {
                            await _wakeService.clearCommandHistory();
                            if (mounted) setState(() => _history = []);
                          },
                          child: const Text('Clear'),
                        ),
                    ],
                  ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 200),
                    child: _history.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 16),
                            child: Text(
                              'No commands recorded yet.',
                              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: _history.length,
                            separatorBuilder: (_, __) => const Divider(height: 8),
                            itemBuilder: (_, idx) => Text(
                              _history[idx],
                              style: const TextStyle(
                                color: AppTheme.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
      ),
    );
  }
}
