import 'package:flutter/services.dart';

enum IntentType {
  openApp,
  makeCall,
  navigate,
  setAlarm,
  glyphControl,
  uiAction,
  screenContext,
  volumeControl,
  brightnessControl,
  featureControl,
  saveContact,
  none,
}

class IntentResult {
  final IntentType type;
  final String target;
  final String confirmationMessage;

  const IntentResult({
    required this.type,
    required this.target,
    required this.confirmationMessage,
  });
}

class AppControlService {
  static const _channel = MethodChannel('com.jarvis.flutter/app_control');

  /// Open an application by common name (e.g. "youtube", "spotify", "whatsapp")
  /// or full Android package identifier.
  static Future<Map<String, dynamic>> openApp(String nameOrPackage) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'openApp',
        {'name': nameOrPackage, 'package': nameOrPackage},
      );
      return res ?? {'success': false};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Make a phone call or open the system dialer with a phone number or contact name.
  static Future<Map<String, dynamic>> makeCall(String target) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'makeCall',
        {'target': target},
      );
      return res ?? {'success': false};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Open turn-by-turn navigation in Google Maps to the requested destination.
  static Future<Map<String, dynamic>> navigate(String destination) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'navigate',
        {'destination': destination},
      );
      return res ?? {'success': false};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  /// Open a URL in the default browser.
  static Future<bool> openUrl(String url) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'openUrl',
        {'url': url},
      );
      return res?['success'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Parse user speech/text for direct device control actions.
  static IntentResult? parseLocalIntent(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;

    // 0. Glyph Toggle (English, Tanglish, Tamil + common STT phonetic variants like gliff/glifflite/back light)
    final glyphOffRegex = RegExp(
      r'\b(?:(?:turn\s*off|disable|stop|switch\s*off)\s*(?:the\s*)?(?:glyph|gliff|glifflite|cliff|back\s*light)(?:s|\s*light)?|(?:glyph|gliff|glifflite)(?:s|\s*light)?\s*(?:ah\s*)?off(?:\s*pannu)?|(?:glyph|gliff)(?:s)?\s*(?:moodu|anai)|(?:கிளிஃப்|கிளிப்)\s*(?:ஆஃப்|அணை|நிறுத்து))\b',
      caseSensitive: false,
    );
    if (glyphOffRegex.hasMatch(t)) {
      final isTamil = t.contains(RegExp(r'[\u0B80-\u0BFF]|pannu|moodu|anai'));
      return IntentResult(
        type: IntentType.glyphControl,
        target: 'off',
        confirmationMessage: isTamil ? 'கிளிஃப் இடைமுகம் அணைக்கப்பட்டது.' : 'Glyph interface disabled.',
      );
    }

    final glyphOnRegex = RegExp(
      r'\b(?:(?:turn\s*on|enable|start|switch\s*on)\s*(?:the\s*)?(?:glyph|gliff|glifflite|cliff|back\s*light)(?:s|\s*light)?|(?:glyph|gliff|glifflite)(?:s|\s*light)?\s*(?:ah\s*)?on(?:\s*pannu)?|(?:glyph|gliff)(?:s)?\s*(?:thira|vai)|(?:கிளிஃப்|கிளிப்)\s*(?:ஆன்|இயக்கு))\b',
      caseSensitive: false,
    );
    if (glyphOnRegex.hasMatch(t)) {
      final isTamil = t.contains(RegExp(r'[\u0B80-\u0BFF]|pannu|thira|vai'));
      return IntentResult(
        type: IntentType.glyphControl,
        target: 'on',
        confirmationMessage: isTamil ? 'கிளிஃப் இடைமுகம் இயக்கப்பட்டது.' : 'Glyph interface enabled.',
      );
    }

    // 0b. Volume Controls
    if (RegExp(r'\b(?:(?:turn\s*up|increase|raise|boost)\s*(?:the\s*)?volume|volume\s*up|louder)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.volumeControl,
        target: 'up',
        confirmationMessage: 'Increasing volume.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*down|decrease|lower|reduce)\s*(?:the\s*)?volume|volume\s*down|quieter|lower\s*volume)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.volumeControl,
        target: 'down',
        confirmationMessage: 'Decreasing volume.',
      );
    }
    if (RegExp(r'\b(?:mute(?:\s*(?:the\s*)?(?:audio|media|volume|sound))?|silence\s*(?:the\s*)?(?:audio|sound)?)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.volumeControl,
        target: 'mute',
        confirmationMessage: 'Media audio muted.',
      );
    }
    if (RegExp(r'\b(?:unmute(?:\s*(?:the\s*)?(?:audio|media|volume|sound))?)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.volumeControl,
        target: 'unmute',
        confirmationMessage: 'Media audio unmuted.',
      );
    }
    final volPctMatch = RegExp(r'\b(?:set\s*(?:the\s*)?volume\s*(?:to\s*)?|volume\s*(?:to\s*)?)(\d{1,3})\s*%?\b', caseSensitive: false).firstMatch(t);
    if (volPctMatch != null) {
      final pct = (int.tryParse(volPctMatch.group(1)!) ?? 50).clamp(0, 100);
      return IntentResult(
        type: IntentType.volumeControl,
        target: 'percent:$pct',
        confirmationMessage: 'Setting volume to $pct%.',
      );
    }

    // 0c. Brightness Controls
    if (RegExp(r'\b(?:(?:turn\s*up|increase|raise)\s*(?:the\s*)?brightness|brightness\s*up|brighter|make\s*it\s*brighter)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.brightnessControl,
        target: 'up',
        confirmationMessage: 'Increasing brightness.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*down|decrease|lower)\s*(?:the\s*)?brightness|brightness\s*down|dimmer|dim\s*(?:the\s*)?(?:screen|display)?)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.brightnessControl,
        target: 'down',
        confirmationMessage: 'Decreasing brightness.',
      );
    }
    final brightPctMatch = RegExp(r'\b(?:set\s*(?:the\s*)?brightness\s*(?:to\s*)?|brightness\s*(?:to\s*)?)(\d{1,3})\s*%?\b', caseSensitive: false).firstMatch(t);
    if (brightPctMatch != null) {
      final pct = (int.tryParse(brightPctMatch.group(1)!) ?? 50).clamp(0, 100);
      return IntentResult(
        type: IntentType.brightnessControl,
        target: 'percent:$pct',
        confirmationMessage: 'Setting brightness to $pct%.',
      );
    }

    // 0d. Feature Controls (Flashlight, Wake-Word, Overlay, Auto-Speak, Hands-Free)
    if (RegExp(r'\b(?:(?:turn\s*on|enable|start|light)\s*(?:the\s*)?(?:torch|flashlight)|(?:torch|flashlight)\s*on)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'flashlight:on',
        confirmationMessage: 'Flashlight turned on.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*off|disable|stop|kill)\s*(?:the\s*)?(?:torch|flashlight)|(?:torch|flashlight)\s*off)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'flashlight:off',
        confirmationMessage: 'Flashlight turned off.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*on|enable|start)\s*(?:the\s*)?(?:wake\s*word|hey\s*jarvis|hotword)|listen\s*for\s*wake\s*word)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'wake_word:on',
        confirmationMessage: 'Wake-word detection enabled.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*off|disable|stop)\s*(?:the\s*)?(?:wake\s*word|hey\s*jarvis|hotword)|stop\s*listening\s*for\s*wake\s*word)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'wake_word:off',
        confirmationMessage: 'Wake-word detection disabled.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*on|enable|show)\s*(?:the\s*)?(?:overlay|floating\s*window|floating\s*ui))\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'overlay:on',
        confirmationMessage: 'Floating overlay enabled.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*off|disable|hide)\s*(?:the\s*)?(?:overlay|floating\s*window|floating\s*ui))\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'overlay:off',
        confirmationMessage: 'Floating overlay disabled.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*on|enable)\s*(?:the\s*)?(?:auto\s*speak|voice\s*response|voice\s*replies|speech\s*output))\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'auto_speak:on',
        confirmationMessage: 'Voice responses enabled.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*off|disable|stop|mute)\s*(?:the\s*)?(?:auto\s*speak|voice\s*response|voice\s*replies|speech\s*output))\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'auto_speak:off',
        confirmationMessage: 'Voice responses disabled.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*on|enable|start)\s*(?:the\s*)?hands\s*free(?:\s*mode)?)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'hands_free:on',
        confirmationMessage: 'Hands-free dialogue mode enabled.',
      );
    }
    if (RegExp(r'\b(?:(?:turn\s*off|disable|stop)\s*(?:the\s*)?hands\s*free(?:\s*mode)?)\b', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.featureControl,
        target: 'hands_free:off',
        confirmationMessage: 'Hands-free dialogue mode disabled.',
      );
    }

    // 1. Navigation / Directions: "navigate to Central Park", "directions to home"
    final navRegex = RegExp(
      r'^(?:navigate(?:\s+me)?(?:\s+to)?|directions?\s+to|take\s+me\s+to)\s+(.+)$',
      caseSensitive: false,
    );
    final navMatch = navRegex.firstMatch(t);
    if (navMatch != null) {
      final dest = navMatch.group(1)!.trim();
      return IntentResult(
        type: IntentType.navigate,
        target: dest,
        confirmationMessage: 'Navigating to $dest...',
      );
    }

    // 1b. Save Quick Contact Alias:
    // Matches "save mom as 9876543210", "my brother's number is 9876543210",
    // "98765 43210 brother", "brother 9876543210", "98765,43210,brother"
    final saveContactMatch = RegExp(
      r'^(?:save|set|add)\s+(?:my\s+)?([a-zA-Z0-9\s]{1,25}?)(?:\x27s|\s+number)?\s+(?:as|to|is)\s+([+\d\s,\-()]{7,20})$',
      caseSensitive: false,
    ).firstMatch(t) ?? RegExp(
      r'^my\s+([a-zA-Z0-9\s]{1,25}?)(?:\x27s)?\s+number\s+is\s+([+\d\s,\-()]{7,20})$',
      caseSensitive: false,
    ).firstMatch(t);
    if (saveContactMatch != null) {
      final alias = saveContactMatch.group(1)!.trim();
      final number = saveContactMatch.group(2)!.replaceAll(RegExp(r'[\s,]'), '').trim();
      return IntentResult(
        type: IntentType.saveContact,
        target: '$alias|$number',
        confirmationMessage: 'Saved $alias ($number) to quick contacts.',
      );
    }

    // Flexible fallback: any message containing a 7-15 digit phone number + short contact name (e.g. "98765 43210 brother")
    final looseDigits = t.replaceAll(RegExp(r'[^0-9]'), '');
    if (looseDigits.length >= 7 && looseDigits.length <= 15 && !RegExp(r'\b(?:call|dial|phone|contact|ring|otp|code|alarm|time)\b', caseSensitive: false).hasMatch(t)) {
      final namePart = t
          .replaceAll(RegExp(r'[+\d\s,\-()]+'), ' ')
          .replaceAll(RegExp(r'\b(?:save|set|add|my|number|num|phone|mobile|contact|is|as|to|this|for|his|her)\b', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (namePart.isNotEmpty && namePart.split(' ').length <= 3) {
        return IntentResult(
          type: IntentType.saveContact,
          target: '$namePart|$looseDigits',
          confirmationMessage: 'Saved $namePart ($looseDigits) to quick contacts.',
        );
      }
    }

    // 2. Phone Calls: "call Mom", "call mom na", "contact bruh", "dial 100", "make a call to Dad"
    final callRegex = RegExp(
      r'^(?:call|dial|make\s+a\s+call\s+to|phone|contact|ring)\s+(.+)$',
      caseSensitive: false,
    );
    final callMatch = callRegex.firstMatch(t);
    if (callMatch != null) {
      var target = callMatch.group(1)!.trim();
      target = target
          .replaceAll(RegExp(r'^(?:my|to|the)\s+', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s+(?:na|anna|da|please|pls|now)$', caseSensitive: false), '')
          .trim();
      return IntentResult(
        type: IntentType.makeCall,
        target: target,
        confirmationMessage: 'Calling $target...',
      );
    }

    // 3. Open Apps: "open Spotify", "open YouTube", "launch WhatsApp", "open Camera"
    final appRegex = RegExp(
      r'^(?:open|launch|start|run)\s+(?:the\s+app\s+|app\s+)?(.+)$',
      caseSensitive: false,
    );
    final appMatch = appRegex.firstMatch(t);
    if (appMatch != null) {
      final appName = appMatch.group(1)!.trim();
      // Skip if it looks like a question or web search
      if (!appName.startsWith('the ') &&
          !appName.contains('website') &&
          !appName.contains('page') &&
          appName.split(' ').length <= 4) {
        return IntentResult(
          type: IntentType.openApp,
          target: appName,
          confirmationMessage: 'Opening $appName...',
        );
      }
    }

    // 4. UI Automation & Macro Actions
    // Scroll
    if (RegExp(r'^(?:scroll\s*down|scroll|swipe\s*down)$', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.uiAction,
        target: 'scroll_down',
        confirmationMessage: 'Scrolling down.',
      );
    }
    if (RegExp(r'^(?:scroll\s*up|swipe\s*up)$', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.uiAction,
        target: 'scroll_up',
        confirmationMessage: 'Scrolling up.',
      );
    }

    // Click / Tap
    final clickMatch = RegExp(r'^(?:click|tap|press)\s+(?:on\s+)?(.+)$', caseSensitive: false).firstMatch(t);
    if (clickMatch != null) {
      final target = clickMatch.group(1)!.trim();
      return IntentResult(
        type: IntentType.uiAction,
        target: 'click:$target',
        confirmationMessage: 'Tapping $target.',
      );
    }

    // Back / Home / Notifications / Screenshot
    if (RegExp(r'^(?:go\s*back|press\s*back|back)$', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.uiAction,
        target: 'back',
        confirmationMessage: 'Going back.',
      );
    }
    if (RegExp(r'^(?:go\s*home|press\s*home|home|home\s*screen)$', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.uiAction,
        target: 'home',
        confirmationMessage: 'Going home.',
      );
    }
    if (RegExp(r'^(?:show\s*notifications|open\s*notifications|notifications)$', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.uiAction,
        target: 'notifications',
        confirmationMessage: 'Opening notifications.',
      );
    }
    if (RegExp(r'^(?:take\s*(?:a\s*)?screenshot|screenshot|capture\s*screen)$', caseSensitive: false).hasMatch(t)) {
      return const IntentResult(
        type: IntentType.uiAction,
        target: 'screenshot',
        confirmationMessage: 'Capturing screenshot.',
      );
    }

    // 5. Screen Context / Visual Summarization
    if (RegExp(r'\b(?:what(?:\x27s|\s+is)\s+on\s+my\s+screen|summarize\s+(?:this|the\s+screen|article|page)|read\s+(?:this\s+)?(?:page|article|screen|message)|explain\s+(?:this\s+screen|what\s+i(?:\x27m|\s+am)\s+looking\s+at))\b', caseSensitive: false).hasMatch(t)) {
      return IntentResult(
        type: IntentType.screenContext,
        target: t,
        confirmationMessage: 'Reading your screen...',
      );
    }

    return null;
  }
}
