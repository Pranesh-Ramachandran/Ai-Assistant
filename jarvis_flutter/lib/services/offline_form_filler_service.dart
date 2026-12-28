import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Standalone on-device Google Form pre-filler when the laptop server is offline.
/// Resolves `forms.gle` / `docs.google.com/forms` URLs directly from the phone,
/// parses `FB_PUBLIC_LOAD_DATA_`, maps questions to the saved student profile,
/// and returns a pre-filled `viewform?usp=pp_url&entry...` link.
class OfflineFormFillerService {
  static const _profilePrefKey = 'astra_student_profile_v1';

  static const Map<String, String> _defaultProfile = {
    'full_name': 'Pranesh Ramachandran',
    'first_name': 'Pranesh',
    'last_name': 'Ramachandran',
    'reg_no': '727723EUCS164',
    'roll_no': '727723EUCS164',
    'department': 'CSE',
    'branch': 'Computer Science and Engineering',
    'gender': 'Male',
    'dob': '2006-02-23',
    'dob_day': '23',
    'dob_month': '02',
    'dob_year': '2006',
    'college_email': '727723eucs164@skcet.ac.in',
    'personal_email': 'pranesh.rr.18@gmail.com',
    'phone': '8300852808',
    'phone_with_country': '+918300852808',
    'tenth_percentage': '84',
    'twelfth_percentage': '74',
    'ug_cgpa': '8.05',
    'cgpa': '8.05',
    'arrear_count': '0',
    'history_of_arrears': '0',
    'standing_arrears': '0',
    'college_name': 'Sri Krishna College of Engineering and Technology (SKCET)',
    'degree': 'B.E',
    'graduation_year': '2027',
    'resume_link': 'https://drive.google.com/file/d/1wZaMBCmspDcsXLJkcefkqYTe66XSxCGq/view?usp=sharing',
    'github_link': 'https://github.com/Pranesh-Ramachandran',
    'leetcode_link': 'https://leetcode.com/u/Pranesh_Ramachandran/',
    'linkedin_link': 'https://www.linkedin.com/in/pranesh-ramachandran-rr?utm_source=share&utm_campaign=share_via&utm_content=profile&utm_medium=android_app',
    'coding_problem_count': '119',
  };

  static String? extractFormUrl(String text) {
    final match = RegExp(
      r'https?://(?:docs\.google\.com/forms/[^\s\)\>]+|forms\.gle/[^\s\)\>]+)',
      caseSensitive: false,
    ).firstMatch(text);
    return match?.group(0);
  }

  static Future<Map<String, String>> loadProfile() async {
    final merged = Map<String, String>.from(_defaultProfile);
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_profilePrefKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        for (final e in decoded.entries) {
          if (e.value != null && e.value.toString().isNotEmpty) {
            merged[e.key] = e.value.toString();
          }
        }
      }
    } catch (_) {}
    return merged;
  }

  static Future<String> _resolveAndNormalizeUrl(String url) async {
    var clean = url.trim();
    if (clean.contains('forms.gle/')) {
      try {
        final client = http.Client();
        final req = http.Request('GET', Uri.parse(clean))..followRedirects = true;
        final streamed = await client.send(req).timeout(const Duration(seconds: 10));
        clean = streamed.request?.url.toString() ?? clean;
        client.close();
      } catch (_) {}
    }
    clean = clean.replaceAll('/u/1/', '/').replaceAll('/u/0/', '/').replaceAll('/formResponse', '/viewform');
    if (!clean.endsWith('/viewform') && !clean.contains('/viewform?')) {
      if (clean.contains('?')) {
        final parts = clean.split('?');
        clean = '${parts[0].replaceAll(RegExp(r'/+$'), '')}/viewform?${parts[1]}';
      } else {
        clean = '${clean.replaceAll(RegExp(r'/+$'), '')}/viewform';
      }
    }
    return clean;
  }

  static String _matchChoice(List<String> options, String target) {
    final lowTarget = target.trim().toLowerCase();
    for (final opt in options) {
      if (opt.trim().toLowerCase() == lowTarget) return opt;
    }
    for (final opt in options) {
      final lo = opt.trim().toLowerCase();
      if (lo.contains(lowTarget) || lowTarget.contains(lo)) return opt;
    }
    if (lowTarget == '0') {
      for (final opt in options) {
        final lo = opt.trim().toLowerCase();
        if (lo == 'no' || lo == 'none' || lo == 'nil' || lo.startsWith('0')) return opt;
      }
    }
    return target;
  }

  static String? _mapQuestion(String title, int qType, List<String> options, Map<String, String> p) {
    final low = title.trim().toLowerCase();

    if (RegExp(r'\b(full\s*name|candidate\s*name|student\s*name|your\s*name)\b').hasMatch(low) || low == 'name') {
      return p['full_name'];
    }
    if (RegExp(r'\b(college\s*email|official\s*email|institutional\s*email|inst\s*email|edu\s*email)\b').hasMatch(low)) {
      return p['college_email'];
    }
    if (RegExp(r'\b(personal\s*email|alternate\s*email|gmail|private\s*email)\b').hasMatch(low)) {
      return p['personal_email'];
    }
    if (RegExp(r'\b(email|e-mail)\b').hasMatch(low)) {
      return p['personal_email'] ?? p['college_email'];
    }
    if (RegExp(r'\b(reg(?:istration|ister)?(?:\s*(?:no|num|number))?|roll(?:\s*(?:no|num|number))?|usn|register\s*number)\b').hasMatch(low) ||
        (RegExp(r'\b(student\s*id|college\s*id)\b').hasMatch(low) && !low.contains('email'))) {
      return p['reg_no'];
    }
    if (RegExp(r'\b(dept|department|branch|stream|course)\b').hasMatch(low)) {
      final v = p['department'] ?? 'CSE';
      return options.isNotEmpty ? _matchChoice(options, v) : v;
    }
    if (RegExp(r'\b(gender|sex)\b').hasMatch(low)) {
      final v = p['gender'] ?? 'Male';
      return options.isNotEmpty ? _matchChoice(options, v) : v;
    }
    if (RegExp(r'\b(phone\s*(?:no|num|number)?|mobile\s*(?:no|num|number)?|contact\s*(?:no|num|number)?|whatsapp)\b').hasMatch(low)) {
      return p['phone'];
    }
    if (RegExp(r'\b(10th|sslc|tenth|secondary)\b').hasMatch(low)) return p['tenth_percentage'];
    if (RegExp(r'\b(12th|hsc|diploma|twelfth|higher\s*secondary)\b').hasMatch(low)) return p['twelfth_percentage'];
    if (RegExp(r'\b(u\.?g\.?\s*cgpa|cgpa|ug\s*gpa|current\s*cgpa|overall\s*cgpa|aggregate)\b').hasMatch(low)) {
      return p['ug_cgpa'];
    }
    if (RegExp(r'\b(arrear|backlog|standing\s*arrear|history\s*of\s*arrear)\b').hasMatch(low)) {
      final v = p['arrear_count'] ?? '0';
      return options.isNotEmpty ? _matchChoice(options, v) : v;
    }
    if (RegExp(r'\b(resume|cv|curriculum\s*vitae)\b').hasMatch(low)) return p['resume_link'];
    if (RegExp(r'\b(github|git)\b').hasMatch(low)) return p['github_link'];
    if (RegExp(r'\b(linkedin)\b').hasMatch(low)) return p['linkedin_link'];
    if (RegExp(r'\b(leetcode|gfg|codeforces|hackerrank|coding\s*platform)\b').hasMatch(low)) {
      return RegExp(r'\b(count|number|solved|problem)\b').hasMatch(low) ? p['coding_problem_count'] : p['leetcode_link'];
    }
    if (RegExp(r'\b(problem\s*count|problems\s*solved)\b').hasMatch(low)) return p['coding_problem_count'];
    if (RegExp(r'\b(college\s*name|institution|university)\b').hasMatch(low)) return p['college_name'];
    if (RegExp(r'\b(batch|graduation\s*year|passing\s*(?:out)?\s*year|yop)\b').hasMatch(low)) return p['graduation_year'];
    if (RegExp(r'\b(degree)\b').hasMatch(low)) {
      final v = p['degree'] ?? 'B.E';
      return options.isNotEmpty ? _matchChoice(options, v) : v;
    }
    return null;
  }

  /// Fetch, parse, and pre-fill a Google Form directly from the phone.
  static Future<String> fillForm(String rawUrl) async {
    try {
      final viewUrl = await _resolveAndNormalizeUrl(rawUrl);
      final resp = await http.get(
        Uri.parse(viewUrl),
        headers: const {
          'User-Agent': 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36',
        },
      ).timeout(const Duration(seconds: 12));

      if (resp.statusCode != 200) {
        return 'Could not open Google Form (HTTP ${resp.statusCode}). Make sure the form is public and your phone has internet.';
      }

      final match = RegExp(r'FB_PUBLIC_LOAD_DATA_\s*=\s*(.*?);</script>', dotAll: true).firstMatch(resp.body);
      if (match == null) {
        return 'Could not read form fields. This form may require Google sign-in.';
      }

      final rawData = jsonDecode(match.group(1)!) as List<dynamic>;
      final formBody = rawData[1] as List<dynamic>;
      final title = (formBody.length > 8 && formBody[8] != null && formBody[8].toString().isNotEmpty)
          ? formBody[8].toString()
          : (formBody[0]?.toString() ?? 'Google Form');
      final rawQuestions = (formBody[1] as List<dynamic>?) ?? const [];

      final profile = await loadProfile();
      final queryParams = <String, String>{'usp': 'pp_url'};
      final filledSummary = <String, String>{};

      for (final item in rawQuestions) {
        if (item is! List || item.length <= 4 || item[4] is! List || (item[4] as List).isEmpty) continue;
        final qTitle = (item[1] ?? '').toString();
        final qType = (item.length > 3 && item[3] is int) ? item[3] as int : 0;
        final metaList = (item[4] as List)[0] as List;
        if (metaList.isEmpty) continue;

        final entryId = metaList[0].toString();
        final options = <String>[];
        if (metaList.length > 1 && metaList[1] is List) {
          for (final opt in metaList[1] as List) {
            if (opt is List && opt.isNotEmpty && opt[0] != null) {
              options.add(opt[0].toString());
            }
          }
        }

        final low = qTitle.trim().toLowerCase();
        if (RegExp(r'\b(date\s*of\s*birth|dob|birth\s*date)\b').hasMatch(low) || qType == 9) {
          queryParams['entry.${entryId}_year'] = profile['dob_year'] ?? '2006';
          queryParams['entry.${entryId}_month'] = profile['dob_month'] ?? '02';
          queryParams['entry.${entryId}_day'] = profile['dob_day'] ?? '23';
          queryParams['entry.$entryId'] = profile['dob'] ?? '2006-02-23';
          filledSummary[qTitle] = profile['dob'] ?? '2006-02-23';
          continue;
        }

        final val = _mapQuestion(qTitle, qType, options, profile);
        if (val != null && val.isNotEmpty) {
          queryParams['entry.$entryId'] = val;
          filledSummary[qTitle] = val;
        }
      }

      final baseUri = Uri.parse(viewUrl);
      final mergedParams = Map<String, String>.from(baseUri.queryParameters)..addAll(queryParams);
      final prefilledUrl = baseUri.replace(queryParameters: mergedParams).toString();

      final summaryLines = filledSummary.entries.map((e) => '- **${e.key}**: ${e.value}').join('\n');
      return '**$title** (Pre-filled on device)\n\n'
          'Filled ${filledSummary.length} field(s):\n'
          '${summaryLines.isNotEmpty ? summaryLines : '- No matching profile fields detected'}\n\n'
          '$prefilledUrl';
    } catch (e) {
      return 'Offline form autofill failed: $e';
    }
  }
}
