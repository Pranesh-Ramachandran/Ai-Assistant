import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'biometric_service.dart';
import 'free_wake_word_service.dart';

enum LogLevel { info, warn, error, success }

class LogEntry {
  final DateTime timestamp;
  final String tag;
  final String message;
  final LogLevel level;

  LogEntry({
    required this.tag,
    required this.message,
    this.level = LogLevel.info,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  String get timeFormatted {
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    final s = timestamp.second.toString().padLeft(2, '0');
    final ms = timestamp.millisecond.toString().padLeft(3, '0');
    return '$h:$m:$s.$ms';
  }

  @override
  String toString() => '[$timeFormatted] [${level.name.toUpperCase()}] [$tag] $message';
}

/// Central Diagnostic & Health Engine for JARVIS.
/// Collects runtime errors, subsystem states, and enables automated self-rectification.
class DiagnosticService extends ChangeNotifier {
  static final DiagnosticService _instance = DiagnosticService._internal();
  factory DiagnosticService() => _instance;
  DiagnosticService._internal();

  final List<LogEntry> _logs = [];
  List<LogEntry> get logs => List.unmodifiable(_logs);

  Timer? _syncTimer;
  String _serverBaseUrl = 'http://127.0.0.1:7890';

  // Subsystem health cache
  Map<String, String> _subsystemHealth = {
    'Mic HAL': 'Initializing',
    'Wake Word': 'Standby',
    'Brain Link': 'Checking...',
    'Biometrics': 'Checking...',
    'System Control': 'Ready',
  };
  Map<String, String> get subsystemHealth => Map.unmodifiable(_subsystemHealth);

  void init({String? serverUrl}) {
    if (serverUrl != null) _serverBaseUrl = serverUrl;
    log('SYSTEM', 'DiagnosticService initialized', level: LogLevel.success);

    // Periodically sync error logs with server
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 45), (_) => syncLogsWithServer());

    refreshHealthStatus();
  }

  void log(String tag, String message, {LogLevel level = LogLevel.info}) {
    final entry = LogEntry(tag: tag, message: message, level: level);
    _logs.add(entry);
    if (_logs.length > 300) {
      _logs.removeAt(0);
    }
    debugPrint(entry.toString());
    notifyListeners();
  }

  void clearLogs() {
    _logs.clear();
    log('SYSTEM', 'Diagnostics log cleared');
  }

  Future<void> refreshHealthStatus() async {
    // 1. Check Mic Permission
    final mic = await Permission.microphone.status;
    _subsystemHealth['Mic HAL'] = mic.isGranted ? 'OK (Granted)' : 'Denied';

    // 2. Check Wake Word Engine
    final kwsActive = FreeWakeWordService().isListening;
    _subsystemHealth['Wake Word'] = kwsActive ? 'Active (Silent VAD)' : 'Standby';

    // 3. Check Biometrics
    final bio = BiometricService();
    final canBio = await bio.canAuthenticate();
    _subsystemHealth['Biometrics'] = canBio ? 'Ready (Fingerprint)' : 'Unavailable';

    // 4. Check Brain Link
    try {
      final res = await http.get(Uri.parse('$_serverBaseUrl/api/system/info')).timeout(const Duration(milliseconds: 900));
      _subsystemHealth['Brain Link'] = res.statusCode == 200 ? 'Online (200 OK)' : 'HTTP ${res.statusCode}';
    } catch (_) {
      _subsystemHealth['Brain Link'] = 'Offline (Check Wi-Fi/Port)';
    }

    notifyListeners();
  }

  /// Self-Rectify: Automatically diagnoses system faults and executes recovery actions.
  Future<String> autoDiagnoseAndRectify() async {
    final actions = <String>[];
    log('RECTIFY', 'Beginning autonomous system diagnosis & rectification...', level: LogLevel.info);

    // 1. Mic permission
    final micStatus = await Permission.microphone.status;
    if (!micStatus.isGranted) {
      final req = await Permission.microphone.request();
      actions.add(req.isGranted ? '✅ Re-granted microphone permission' : '❌ Mic permission denied');
    } else {
      actions.add('✅ Microphone permission verified');
    }

    // 2. Restart silent wake-word engine
    try {
      await FreeWakeWordService().stop();
      await Future.delayed(const Duration(milliseconds: 200));
      final restarted = await FreeWakeWordService().start();
      actions.add(restarted ? '✅ Silent Wake-Word detector restarted clean' : '⚠️ Wake-word restart returned false');
    } catch (e) {
      actions.add('❌ Wake-word recovery error: $e');
    }

    // 3. Check Server connectivity
    try {
      final res = await http.get(Uri.parse('$_serverBaseUrl/api/system/info')).timeout(const Duration(milliseconds: 1200));
      if (res.statusCode == 200) {
        actions.add('✅ Brain Link operational (200 OK)');
      } else {
        actions.add('⚠️ Brain Link returned status ${res.statusCode}');
      }
    } catch (e) {
      actions.add('⚠️ Brain Link offline: Ensure adb reverse tcp:7890 tcp:7890 or Wi-Fi IP is active');
    }

    await refreshHealthStatus();
    final summary = actions.join('\n');
    log('RECTIFY', 'Self-rectification complete:\n$summary', level: LogLevel.success);
    return summary;
  }

  /// Send diagnostic logs to the PC server
  Future<bool> syncLogsWithServer() async {
    if (_logs.isEmpty) return true;
    try {
      final rawLines = _logs.map((e) => e.toString()).toList();
      final body = jsonEncode({
        'device': 'NothingPhone2',
        'logs': rawLines,
      });
      final res = await http.post(
        Uri.parse('$_serverBaseUrl/api/diagnostics/log'),
        headers: {'Content-Type': 'application/json'},
        body: body,
      ).timeout(const Duration(seconds: 4));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
