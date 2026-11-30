import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Direct phone-to-cloud AI fallback when the PC Neural Grid server is offline.
/// Supports Groq, Gemini, and basic on-device offline replies (time/date/greetings).
class DirectAiService {
  static const _groqKeyPref = 'astra_groq_api_key';
  static const _geminiKeyPref = 'astra_gemini_api_key';
  static const _aiModePref = 'astra_ai_mode';

  static const _systemPrompt =
      'You are ASTRA, a warm, sharp, conversational AI companion running directly on the user\'s phone. '
      'Keep replies concise (1-3 sentences) and natural, never robotic. '
      'If the user writes in Tamil or Tanglish, reply in natural Tamil/Tanglish.';

  static Future<bool> hasCloudKeys() async {
    final prefs = await SharedPreferences.getInstance();
    final g = (prefs.getString(_groqKeyPref) ?? '').trim();
    final gem = (prefs.getString(_geminiKeyPref) ?? '').trim();
    return g.isNotEmpty || gem.isNotEmpty;
  }

  static Future<String> ask(String prompt) async {
    final prefs = await SharedPreferences.getInstance();
    final mode = prefs.getString(_aiModePref) ?? 'hybrid';
    final groqKey = (prefs.getString(_groqKeyPref) ?? '').trim();
    final geminiKey = (prefs.getString(_geminiKeyPref) ?? '').trim();

    if (mode != 'offline') {
      if ((mode == 'hybrid' || mode == 'groq') && groqKey.isNotEmpty) {
        final res = await _callGroq(groqKey, prompt);
        if (res != null && res.isNotEmpty) return res;
      }
      if ((mode == 'hybrid' || mode == 'gemini' || mode == 'groq') && geminiKey.isNotEmpty) {
        final res = await _callGemini(geminiKey, prompt);
        if (res != null && res.isNotEmpty) return res;
      }
    }

    return _offlineFallback(prompt, hasKeys: groqKey.isNotEmpty || geminiKey.isNotEmpty);
  }

  static Future<String?> _callGroq(String apiKey, String prompt) async {
    try {
      final resp = await http
          .post(
            Uri.parse('https://api.groq.com/openai/v1/chat/completions'),
            headers: {
              'Authorization': 'Bearer $apiKey',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'model': 'llama-3.3-70b-versatile',
              'messages': [
                {'role': 'system', 'content': _systemPrompt},
                {'role': 'user', 'content': prompt},
              ],
              'max_tokens': 250,
              'temperature': 0.7,
            }),
          )
          .timeout(const Duration(seconds: 12));

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final choices = data['choices'] as List?;
        if (choices != null && choices.isNotEmpty) {
          return choices[0]['message']?['content']?.toString().trim();
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> _callGemini(String apiKey, String prompt) async {
    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=$apiKey',
      );
      final resp = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': _systemPrompt}
                ]
              },
              'contents': [
                {
                  'parts': [
                    {'text': prompt}
                  ]
                }
              ],
              'generationConfig': {'maxOutputTokens': 250, 'temperature': 0.7},
            }),
          )
          .timeout(const Duration(seconds: 12));

      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final candidates = data['candidates'] as List?;
        if (candidates != null && candidates.isNotEmpty) {
          final parts = candidates[0]['content']?['parts'] as List?;
          if (parts != null && parts.isNotEmpty) {
            return parts[0]['text']?.toString().trim();
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static String _offlineFallback(String prompt, {required bool hasKeys}) {
    final q = prompt.toLowerCase().trim();
    final now = DateTime.now();
    if (RegExp(r'\b(time|mani)\b').hasMatch(q)) {
      final h = now.hour > 12 ? now.hour - 12 : (now.hour == 0 ? 12 : now.hour);
      final m = now.minute.toString().padLeft(2, '0');
      final ampm = now.hour >= 12 ? 'PM' : 'AM';
      return 'It\'s $h:$m $ampm.';
    }
    if (RegExp(r'\b(hi|hello|hey|vanakkam)\b').hasMatch(q)) {
      return 'Hey! Laptop server is off right now, but I\'m still here on your phone.';
    }
    if (!hasKeys) {
      return 'Your laptop server is offline. Add a Groq or Gemini API key in Settings → Standalone Cloud Mode so I can answer anywhere.';
    }
    return 'I couldn\'t reach the cloud AI or your laptop server right now. Check your internet connection and try again.';
  }
}
