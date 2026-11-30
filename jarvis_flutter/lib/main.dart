import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'services/jarvis_api.dart';
import 'services/tts_service.dart';
import 'services/glyph_service.dart';
import 'services/porcupine_service.dart';
import 'services/free_wake_word_service.dart';
import 'services/overlay_service.dart';
import 'providers/chat_provider.dart';
import 'providers/voice_provider.dart';
import 'screens/home_screen.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Animate defaults
  Animate.restartOnHotReload = true;

  // Initialize Nothing OS Glyph Service
  unawaited(GlyphService().init());

  // Initialize System-Level Floating Bottom-Sheet Overlay
  unawaited(OverlayService().init());

  // Initialize 100% Free Built-in Wake-Word Service
  unawaited(FreeWakeWordService().init());

  // Load saved server host (set in Settings; defaults to PC Mobile Hotspot IP)
  final prefs = await SharedPreferences.getInstance();
  final savedHost = prefs.getString('server_host') ?? '127.0.0.1';
  final savedPort = prefs.getInt('server_port') ?? 7890;

  runApp(JarvisApp(serverHost: savedHost, serverPort: savedPort));
}

class JarvisApp extends StatelessWidget {
  final String serverHost;
  final int serverPort;

  const JarvisApp({
    super.key,
    required this.serverHost,
    required this.serverPort,
  });

  @override
  Widget build(BuildContext context) {
    final ttsService = TtsService();
    final api = JarvisApi(baseUrl: 'http://$serverHost:$serverPort');

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<TtsService>.value(value: ttsService),
        ChangeNotifierProvider<PorcupineService>.value(value: PorcupineService()),
        ChangeNotifierProvider<FreeWakeWordService>.value(value: FreeWakeWordService()),
        ChangeNotifierProvider<OverlayService>.value(value: OverlayService()),
        Provider<JarvisApi>.value(value: api),
        ChangeNotifierProvider(
          create: (_) => ChatProvider(
            api: api,
            tts: ttsService,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => VoiceProvider(api),
        ),
      ],
      child: MaterialApp(
        title: 'JARVIS',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.darkTheme,
        home: const HomeScreen(),
      ),
    );
  }
}
