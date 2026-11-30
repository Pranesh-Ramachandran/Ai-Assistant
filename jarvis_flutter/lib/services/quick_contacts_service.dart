import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class QuickContact {
  final String alias;
  final String displayName;
  final String number;

  const QuickContact({
    required this.alias,
    required this.displayName,
    required this.number,
  });

  Map<String, dynamic> toJson() => {
        'alias': alias,
        'displayName': displayName,
        'number': number,
      };

  factory QuickContact.fromJson(Map<String, dynamic> json) => QuickContact(
        alias: json['alias']?.toString() ?? '',
        displayName: json['displayName']?.toString() ?? json['alias']?.toString() ?? '',
        number: json['number']?.toString() ?? '',
      );
}

/// Manages user-defined nickname -> phone number mappings (e.g. Mom, Dad, Sister, Brother)
/// so voice commands like "call mom" or "call my sister" dial instantly and accurately.
class QuickContactsService extends ChangeNotifier {
  static final QuickContactsService _instance = QuickContactsService._internal();
  factory QuickContactsService() => _instance;
  QuickContactsService._internal();

  static const _prefsKey = 'jarvis_quick_contacts_v1';
  final Map<String, QuickContact> _contacts = {};
  bool _loaded = false;

  List<QuickContact> get contacts => _contacts.values.toList()
    ..sort((a, b) => a.alias.compareTo(b.alias));

  Future<void> init() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _contacts.clear();
        for (final entry in decoded.entries) {
          _contacts[entry.key.toLowerCase()] =
              QuickContact.fromJson(Map<String, dynamic>.from(entry.value));
        }
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[QuickContactsService] init error: $e');
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(
        _contacts.map((k, v) => MapEntry(k, v.toJson())),
      );
      await prefs.setString(_prefsKey, encoded);
    } catch (e) {
      debugPrint('[QuickContactsService] persist error: $e');
    }
  }

  Future<void> saveContact(String alias, String number, {String? displayName}) async {
    await init();
    final key = normalizeAlias(alias);
    if (key.isEmpty || number.trim().isEmpty) return;
    final cleanNum = number.replaceAll(RegExp(r'[^0-9+]'), '');
    if (cleanNum.isEmpty) return;

    final label = (displayName != null && displayName.trim().isNotEmpty)
        ? displayName.trim()
        : alias.trim();

    _contacts[key] = QuickContact(
      alias: key,
      displayName: label,
      number: cleanNum,
    );
    notifyListeners();
    await _persist();
  }

  Future<void> deleteContact(String alias) async {
    await init();
    final key = normalizeAlias(alias);
    if (_contacts.remove(key) != null) {
      notifyListeners();
      await _persist();
    }
  }

  /// Cleans filler words like "my ", "to ", "na", "da", "bro" around a spoken contact name.
  static String normalizeAlias(String raw) {
    var s = raw.trim().toLowerCase();
    s = s.replaceAll(RegExp(r'^(?:my|to|the)\s+'), '');
    s = s.replaceAll(RegExp(r'\s+(?:na|anna|da|please|pls|now)$'), '');
    s = s.replaceAll(RegExp(r"'s$"), '');
    return s.trim();
  }

  /// Resolve a spoken contact name against user's predefined nicknames.
  Future<QuickContact?> resolve(String query) async {
    await init();
    final q = normalizeAlias(query);
    if (q.isEmpty) return null;

    // 1. Exact alias match (e.g. "mom", "bruh", "mano bruh")
    if (_contacts.containsKey(q)) {
      return _contacts[q];
    }

    // 2. Exact displayName match
    for (final c in _contacts.values) {
      if (c.displayName.toLowerCase() == q) {
        return c;
      }
    }

    // 3. Common synonym normalization (amma -> mom, appa -> dad, akka/thangachi -> sister, anna/thambi -> brother)
    const synonyms = {
      'amma': 'mom',
      'mother': 'mom',
      'mummy': 'mom',
      'appa': 'dad',
      'father': 'dad',
      'daddy': 'dad',
      'papa': 'dad',
      'akka': 'sister',
      'thangachi': 'sister',
      'sis': 'sister',
      'anna': 'brother',
      'thambi': 'brother',
      'bro': 'brother',
    };
    final mapped = synonyms[q];
    if (mapped != null && _contacts.containsKey(mapped)) {
      return _contacts[mapped];
    }

    return null;
  }
}
