import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/quick_contacts_service.dart';
import '../theme/app_theme.dart';

class QuickContactsScreen extends StatefulWidget {
  const QuickContactsScreen({super.key});

  @override
  State<QuickContactsScreen> createState() => _QuickContactsScreenState();
}

class _QuickContactsScreenState extends State<QuickContactsScreen> {
  static const _channel = MethodChannel('com.jarvis.flutter/app_control');
  final QuickContactsService _service = QuickContactsService();

  static const _presetAliases = [
    ('Mom', Icons.favorite_rounded),
    ('Dad', Icons.shield_rounded),
    ('Sister', Icons.face_3_rounded),
    ('Brother', Icons.face_rounded),
  ];

  @override
  void initState() {
    super.initState();
    _service.init();
    _service.addListener(_refresh);
  }

  @override
  void dispose() {
    _service.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<List<Map<String, String>>> _searchPhoneContacts(String query) async {
    try {
      final res = await _channel.invokeMethod('searchContacts', {'query': query});
      if (res is List) {
        return res
            .map((e) => {
                  'name': (e['name'] ?? '').toString(),
                  'number': (e['number'] ?? '').toString(),
                })
            .where((e) => e['name']!.isNotEmpty && e['number']!.isNotEmpty)
            .toList();
      }
    } catch (e) {
      debugPrint('[QuickContactsScreen] searchContacts error: $e');
    }
    return [];
  }

  Future<void> _showAddEditDialog({String initialAlias = '', String initialNumber = ''}) async {
    final aliasCtrl = TextEditingController(text: initialAlias);
    final numberCtrl = TextEditingController(text: initialNumber);
    List<Map<String, String>> suggestions = [];
    bool searching = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: AppTheme.borderGlow),
          ),
          title: Text(
            initialAlias.isEmpty ? 'Add Quick Contact' : 'Assign "$initialAlias"',
            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 17),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: aliasCtrl,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Nickname / Voice Name',
                    hintText: 'e.g. Mom, Dad, Sister, Bruh',
                    labelStyle: TextStyle(color: AppTheme.textSecondary),
                    hintStyle: TextStyle(color: AppTheme.textHint),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: numberCtrl,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: AppTheme.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Phone Number',
                    hintText: 'e.g. 9876543210',
                    labelStyle: const TextStyle(color: AppTheme.textSecondary),
                    hintStyle: const TextStyle(color: AppTheme.textHint),
                    suffixIcon: IconButton(
                      tooltip: 'Search Phone Contacts',
                      icon: const Icon(Icons.contacts_rounded, color: AppTheme.accentBlue),
                      onPressed: () async {
                        setDialogState(() => searching = true);
                        final results = await _searchPhoneContacts(aliasCtrl.text.trim());
                        setDialogState(() {
                          suggestions = results;
                          searching = false;
                        });
                      },
                    ),
                  ),
                ),
                if (searching)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(color: AppTheme.accentBlue),
                  ),
                if (suggestions.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Tap a contact from your phone:',
                      style: TextStyle(color: AppTheme.textHint, fontSize: 11),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 150,
                    width: double.maxFinite,
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: suggestions.length,
                      itemBuilder: (_, i) {
                        final item = suggestions[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            item['name']!,
                            style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                          ),
                          subtitle: Text(
                            item['number']!,
                            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 11),
                          ),
                          onTap: () {
                            numberCtrl.text = item['number']!;
                            if (aliasCtrl.text.trim().isEmpty) {
                              aliasCtrl.text = item['name']!;
                            }
                            setDialogState(() => suggestions = []);
                          },
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel', style: TextStyle(color: AppTheme.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.accentBlue,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final alias = aliasCtrl.text.trim();
                final num = numberCtrl.text.trim();
                if (alias.isNotEmpty && num.isNotEmpty) {
                  await _service.saveContact(alias, num, displayName: alias);
                  if (ctx.mounted) Navigator.pop(ctx);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final saved = _service.contacts;

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'QUICK CONTACTS & ALIASES',
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.5,
            color: AppTheme.textPrimary,
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.accentBlue,
        foregroundColor: Colors.white,
        onPressed: () => _showAddEditDialog(),
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('Add Alias'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppTheme.bgCard,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.borderGlow),
            ),
            child: const Text(
              'Map family & friend nicknames (like "Mom", "Dad", "Sister", "Brother", or "Bruh") to exact numbers. You can also teach JARVIS by saying:\n"Save Mom as 9876543210"',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12.5, height: 1.45),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'QUICK FAMILY PRESETS',
            style: TextStyle(
              color: AppTheme.textHint,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _presetAliases.map((preset) {
              final existing = saved.where((c) => c.alias == preset.$1.toLowerCase()).firstOrNull;
              return ActionChip(
                avatar: Icon(
                  preset.$2,
                  size: 16,
                  color: existing != null ? AppTheme.accentGreen : AppTheme.accentBlue,
                ),
                backgroundColor: AppTheme.bgCard,
                side: BorderSide(
                  color: existing != null
                      ? AppTheme.accentGreen.withOpacity(0.5)
                      : AppTheme.borderGlow,
                ),
                label: Text(
                  existing != null ? '${preset.$1} ✓' : '+ ${preset.$1}',
                  style: const TextStyle(color: AppTheme.textPrimary, fontSize: 12.5),
                ),
                onPressed: () => _showAddEditDialog(
                  initialAlias: preset.$1,
                  initialNumber: existing?.number ?? '',
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 22),
          const Text(
            'SAVED VOICE CONTACTS',
            style: TextStyle(
              color: AppTheme.textHint,
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 10),
          if (saved.isEmpty)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.bgCard,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text(
                'No predefined contacts yet. Tap a preset above or "+ Add Alias" to set one.',
                style: TextStyle(color: AppTheme.textHint, fontSize: 13),
                textAlign: TextAlign.center,
              ),
            )
          else
            ...saved.map((c) => Card(
                  color: AppTheme.bgCard,
                  margin: const EdgeInsets.only(bottom: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: AppTheme.borderGlow),
                  ),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppTheme.accentBlue.withOpacity(0.15),
                      child: const Icon(Icons.phone_rounded, color: AppTheme.accentBlue, size: 20),
                    ),
                    title: Text(
                      c.displayName,
                      style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      c.number,
                      style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12.5),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.edit_rounded, color: AppTheme.textSecondary, size: 19),
                          onPressed: () => _showAddEditDialog(
                            initialAlias: c.displayName,
                            initialNumber: c.number,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 19),
                          onPressed: () => _service.deleteContact(c.alias),
                        ),
                      ],
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}
