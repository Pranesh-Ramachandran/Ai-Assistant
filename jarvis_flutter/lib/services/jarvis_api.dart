import 'dart:convert';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// API client for the JARVIS backend server running at localhost:7890
class JarvisApi {
  // FIX: mutable baseUrl so SettingsSheet can update it live without restart
  String baseUrl;
  final Duration timeout;

  JarvisApi({
    this.baseUrl = 'http://10.0.2.2:7890', // Android emulator → localhost
    this.timeout = const Duration(seconds: 30),
  });

  /// Use this when connecting from a **physical Android device**.
  /// Your PC's IPs:
  ///   Mobile Hotspot (phone connected to PC hotspot): 192.168.137.1
  ///   LAN/Wi-Fi (same router):  172.16.0.2 or 172.120.25.30
  /// Pick whichever network your phone is on.
  factory JarvisApi.forPhysicalDevice({
    String host = '192.168.137.1',
    int port = 7890,
  }) =>
      JarvisApi(baseUrl: 'http://$host:$port');

  // Legacy constant for reference — update host as needed
  static const String lanUrl = 'http://192.168.137.1:7890';

  /// FIX: update the live API base URL (called from SettingsSheet after saving prefs)
  void updateBaseUrl(String host, int port) {
    baseUrl = 'http://$host:$port';
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  Future<Map<String, dynamic>> _postJson(
    String path,
    Map<String, dynamic> body, {
    Duration? requestTimeout,
  }) async {
    http.Response resp;
    try {
      resp = await http
          .post(
            Uri.parse('$baseUrl$path'),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(requestTimeout ?? timeout);
    } catch (e) {
      // Auto-fallback to candidate hosts if baseUrl is unreachable (e.g. Wi-Fi AP isolation)
      bool recovered = false;
      http.Response? fallbackResp;
      final candidates = ['127.0.0.1', '192.168.31.69', '192.168.137.1', '10.0.2.2'];
      for (final host in candidates) {
        final altUrl = 'http://$host:7890';
        if (altUrl == baseUrl) continue;
        try {
          fallbackResp = await http
              .post(
                Uri.parse('$altUrl$path'),
                headers: _headers,
                body: jsonEncode(body),
              )
              .timeout(const Duration(milliseconds: 2500));
          baseUrl = altUrl;
          recovered = true;
          break;
        } catch (_) {}
      }
      if (recovered && fallbackResp != null) {
        resp = fallbackResp;
      } else {
        rethrow;
      }
    }
    final decoded = resp.body.isEmpty ? <String, dynamic>{} : jsonDecode(resp.body);
    
    // Auto-retry with confirmation token for 409 responses
    if (resp.statusCode == 409 && decoded is Map && decoded['needs_confirm'] == true) {
      final token = decoded['confirmation_token'] as String?;
      if (token != null) {
        final retryBody = {...body, 'confirmation_token': token};
        final retryResp = await http
            .post(
              Uri.parse('$baseUrl$path'),
              headers: _headers,
              body: jsonEncode(retryBody),
            )
            .timeout(requestTimeout ?? timeout);
        final retryDecoded = retryResp.body.isEmpty ? <String, dynamic>{} : jsonDecode(retryResp.body);
        if (retryResp.statusCode >= 200 && retryResp.statusCode < 300) {
          return retryDecoded as Map<String, dynamic>;
        }
        throw ApiException('Request failed: ${retryResp.statusCode}', retryResp.body);
      }
    }
    
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return decoded as Map<String, dynamic>;
    }
    throw ApiException('Request failed: ${resp.statusCode}', resp.body);
  }

  /// Generic POST helper — send any payload to any API path.
  Future<Map<String, dynamic>> post(
    String path,
    Map<String, dynamic> body, {
    Duration? requestTimeout,
  }) =>
      _postJson(path, body, requestTimeout: requestTimeout);

  // ── /api/chat ─────────────────────────────────────────────────────────────
  /// Send a text message; returns the AI reply string.
  Future<String> chat(
    String text, {
    double? latitude,
    double? longitude,
    Map<String, dynamic>? screenContext,
  }) async {
    final payload = <String, dynamic>{'message': text};
    if (latitude != null && longitude != null) {
      payload['latitude'] = latitude;
      payload['longitude'] = longitude;
    }
    if (screenContext != null) {
      payload['screen_context'] = screenContext;
    }
    final resp = await http
        .post(
          Uri.parse('$baseUrl/api/chat'),
          headers: _headers,
          body: jsonEncode(payload),
        )
        .timeout(timeout);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      return (data['reply'] ?? data['response'] ?? data['text'] ?? 'No reply').toString();
    }
    throw ApiException('Chat failed: ${resp.statusCode}', resp.body);
  }

  /// Send device GPS coordinates to the server brain.
  Future<void> sendLocation(double latitude, double longitude) async {
    try {
      await http.post(
        Uri.parse('$baseUrl/api/location'),
        headers: _headers,
        body: jsonEncode({'latitude': latitude, 'longitude': longitude}),
      ).timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  // ── /api/devices ─────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> createPairingCode({
    String name = '',
    String deviceType = 'unknown',
    List<String> capabilities = const ['lock', 'shutdown', 'status'],
    int ttlSeconds = 300,
  }) {
    return _postJson('/api/devices', {
      'action': 'create_pairing_code',
      'name': name,
      'device_type': deviceType,
      'capabilities': capabilities,
      'ttl_seconds': ttlSeconds,
    });
  }

  Future<Map<String, dynamic>> claimPairingCode({
    required String code,
    required String name,
    String platform = 'android',
    String address = '',
    List<String> capabilities = const ['lock', 'shutdown', 'status'],
    Map<String, dynamic> metadata = const {},
  }) {
    return _postJson('/api/devices', {
      'action': 'claim_pairing_code',
      'code': code,
      'name': name,
      'platform': platform,
      'address': address,
      'capabilities': capabilities,
      'metadata': metadata,
    });
  }

  Future<List<Map<String, dynamic>>> listDevices() async {
    final data = await _postJson('/api/devices', {'action': 'list'});
    final devices = data['devices'];
    if (devices is List) {
      return devices.cast<Map<String, dynamic>>();
    }
    return const [];
  }

  Future<void> revokeDevice(String deviceId) async {
    await _postJson('/api/devices', {
      'action': 'revoke',
      'device_id': deviceId,
    });
  }

  Future<Map<String, dynamic>> sendDeviceHeartbeat({
    required String deviceId,
    required String deviceToken,
    String status = 'online',
    Map<String, dynamic> metadata = const {},
  }) {
    return _postJson('/api/devices', {
      'action': 'heartbeat',
      'device_id': deviceId,
      'device_token': deviceToken,
      'status': status,
      'metadata': metadata,
    });
  }

  // ── /api/emergency ───────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getEmergencyStatus() {
    return _postJson('/api/emergency', {'action': 'status'});
  }

  Future<Map<String, dynamic>> activateEmergencyProtocol({
    required String code,
    int level = 1,
    List<String>? actions,
    String triggeredBy = 'phone',
    String reason = '',
    int? timeoutSeconds,
  }) {
    return _postJson('/api/emergency', {
      'action': 'activate',
      'code': code,
      'level': level,
      if (actions != null) 'actions': actions,
      'triggered_by': triggeredBy,
      'reason': reason,
      if (timeoutSeconds != null) 'timeout_seconds': timeoutSeconds,
    });
  }

  Future<Map<String, dynamic>> escalateEmergencyProtocol({
    required String code,
    required int level,
    List<String>? actions,
    String actor = 'phone',
    String reason = '',
  }) {
    return _postJson('/api/emergency', {
      'action': 'escalate',
      'code': code,
      'level': level,
      if (actions != null) 'actions': actions,
      'actor': actor,
      'reason': reason,
    });
  }

  Future<Map<String, dynamic>> biometricActivateEmergencyProtocol({
    required String code,
    int level = 1,
    List<String>? actions,
    String triggeredBy = 'phone',
    String reason = '',
    int? timeoutSeconds,
    String? faceImageBase64,
    String? voiceSampleBase64,
  }) {
    return _postJson('/api/emergency', {
      'action': 'biometric_activate',
      'code': code,
      'level': level,
      if (actions != null) 'actions': actions,
      'triggered_by': triggeredBy,
      'reason': reason,
      if (timeoutSeconds != null) 'timeout_seconds': timeoutSeconds,
      if (faceImageBase64 != null) 'face_image_b64': faceImageBase64,
      if (voiceSampleBase64 != null) 'voice_sample_b64': voiceSampleBase64,
    });
  }

  Future<Map<String, dynamic>> deactivateEmergencyProtocol({
    required String recoveryCode,
    String actor = 'phone',
  }) {
    return _postJson('/api/emergency', {
      'action': 'deactivate',
      'recovery_code': recoveryCode,
      'actor': actor,
    });
  }

  // ── /api/listen ───────────────────────────────────────────────────────────
  /// Trigger server-side mic listen (single utterance). Returns transcript + reply.
  Future<Map<String, dynamic>> listen() async {
    final resp = await http
        .post(
          Uri.parse('$baseUrl/api/listen'),
          headers: _headers,
          body: jsonEncode({}),
        )
        .timeout(const Duration(seconds: 45)); // extra time for STT
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException('Listen failed: ${resp.statusCode}', resp.body);
  }

  // ── /api/status ───────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getStatus() async {
    final resp = await http
        .post(
          Uri.parse('$baseUrl/api/status'),
          headers: _headers,
          body: jsonEncode({}),
        )
        .timeout(timeout);
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException('Status failed: ${resp.statusCode}', resp.body);
  }

  // ── /api/system ───────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getSystemInfo() async {
    final resp = await http
        .post(
          Uri.parse('$baseUrl/api/system'),
          headers: _headers,
          body: jsonEncode({}),
        )
        .timeout(timeout);
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw ApiException('System info failed: ${resp.statusCode}', resp.body);
  }

  /// Execute system action on PC (e.g. 'shutdown', 'lock', 'processes', 'cpu')
  Future<Map<String, dynamic>> executeSystemAction(String action) {
    return _postJson('/api/system', {'action': action});
  }

  /// Enroll voice signature for speaker verification
  Future<Map<String, dynamic>> enrollVoiceSignature({
    String name = 'Owner',
    String? audioBase64,
    String code = '01001011',
    String variation = 'baseline',
  }) {
    return _postJson('/api/voice/enroll', {
      'name': name,
      if (audioBase64 != null) 'audio_b64': audioBase64,
      'code': code,
      'variation': variation,
    });
  }

  /// Verify if audio sample matches enrolled owner voiceprint
  Future<Map<String, dynamic>> verifyVoiceSignature({required String audioBase64}) {
    return _postJson('/api/voice/verify', {'audio_b64': audioBase64});
  }

  /// Get list of enrolled voice profiles
  Future<List<String>> getVoiceProfiles() async {
    try {
      final resp = await http.get(Uri.parse('$baseUrl/api/voice/profiles'), headers: _headers).timeout(timeout);
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final list = (data['profiles'] as List?)?.map((e) => e.toString()).toList() ?? [];
        return list;
      }
    } catch (_) {}
    return [];
  }

  // ── /api/clear ────────────────────────────────────────────────────────────
  Future<void> clearMemory() async {
    await http
        .post(
          Uri.parse('$baseUrl/api/clear'),
          headers: _headers,
          body: jsonEncode({}),
        )
        .timeout(timeout);
  }

  // ── /api/tts_stop ─────────────────────────────────────────────────────────
  Future<void> stopTts() async {
    await http
        .post(
          Uri.parse('$baseUrl/api/tts_stop'),
          headers: _headers,
          body: jsonEncode({}),
        )
        .timeout(timeout);
  }

  // ── /api/tts_status ───────────────────────────────────────────────────────
  Future<bool> isSpeaking() async {
    final resp = await http
        .post(
          Uri.parse('$baseUrl/api/tts_status'),
          headers: _headers,
          body: jsonEncode({}),
        )
        .timeout(timeout);
    if (resp.statusCode == 200) {
      final data = jsonDecode(resp.body);
      return data['speaking'] == true;
    }
    return false;
  }

  // ── /api/document ─────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> processDocument({
    String action = 'process',
    String? fileB64,
    String? filePath,
    String filename = 'document.pdf',
    String? query,
  }) {
    return _postJson(
      '/api/document',
      {
        'action': action,
        if (fileB64 != null) 'file_b64': fileB64,
        if (filePath != null) 'file_path': filePath,
        'filename': filename,
        if (query != null) 'query': query,
      },
      requestTimeout: const Duration(seconds: 60),
    );
  }

  // ── /api/vision ───────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> readScreen({bool cloud = false}) {
    return _postJson(
      '/api/vision/screen',
      {'cloud': cloud},
      requestTimeout: const Duration(seconds: 45),
    );
  }

  Future<Map<String, dynamic>> captureVision({String? prompt, bool cloud = false}) {
    return _postJson(
      '/api/vision/capture',
      {'prompt': prompt ?? 'Describe what you see in detail.', 'cloud': cloud},
      requestTimeout: const Duration(seconds: 45),
    );
  }

  // ── SSE /api/events ───────────────────────────────────────────────────────
  /// Stream server-sent events from the backend. Yields parsed event maps.
  /// Automatically reconnects on network drop when [autoReconnect] is true.
  Stream<Map<String, dynamic>> connectEvents({bool autoReconnect = true}) async* {
    int backoffSeconds = 2;
    while (true) {
      final client = http.Client();
      try {
        final request = http.Request('GET', Uri.parse('$baseUrl/api/events'));
        request.headers['Accept'] = 'text/event-stream';
        request.headers['Cache-Control'] = 'no-cache';

        final response = await client.send(request);
        final stream = response.stream.transform(utf8.decoder).transform(const LineSplitter());

        String eventType = '';
        String dataBuffer = '';
        backoffSeconds = 2; // Reset backoff on successful connection

        await for (final line in stream) {
          if (line.startsWith('event:')) {
            eventType = line.substring(6).trim();
          } else if (line.startsWith('data:')) {
            dataBuffer += line.substring(5).trim();
          } else if (line.isEmpty && dataBuffer.isNotEmpty) {
            try {
              final data = jsonDecode(dataBuffer) as Map<String, dynamic>;
              yield {'event': eventType, ...data};
            } catch (_) {
              yield {'event': eventType, 'raw': dataBuffer};
            }
            eventType = '';
            dataBuffer = '';
          }
        }
      } catch (e) {
        yield {'event': 'error', 'message': e.toString()};
      } finally {
        client.close();
      }

      if (!autoReconnect) break;
      await Future.delayed(Duration(seconds: backoffSeconds));
      backoffSeconds = (backoffSeconds * 2).clamp(2, 30);
    }
  }

  // ── Connectivity check ────────────────────────────────────────────────────
  Future<bool> ping() async {
    // 1. Try current baseUrl first
    try {
      final resp = await http
          .post(
            Uri.parse('$baseUrl/api/status'),
            headers: _headers,
            body: jsonEncode({}),
          )
          .timeout(const Duration(milliseconds: 1500));
      if (resp.statusCode == 200) return true;
    } catch (_) {}

    // 2. Auto-fallback across LAN / USB reverse candidate hosts
    final candidates = ['127.0.0.1', '192.168.31.69', '192.168.137.1', '10.0.2.2'];
    for (final host in candidates) {
      final candidateUrl = 'http://$host:7890';
      if (candidateUrl == baseUrl) continue;
      try {
        final resp = await http
            .post(
              Uri.parse('$candidateUrl/api/status'),
              headers: _headers,
              body: jsonEncode({}),
            )
            .timeout(const Duration(milliseconds: 1000));
        if (resp.statusCode == 200) {
          baseUrl = candidateUrl;
          debugPrint('[JarvisApi] Connected via auto-fallback host: $baseUrl');
          return true;
        }
      } catch (_) {}
    }
    return false;
  }
}

class ApiException implements Exception {
  final String message;
  final String? body;
  ApiException(this.message, [this.body]);
  @override
  String toString() => 'ApiException: $message\n$body';
}
