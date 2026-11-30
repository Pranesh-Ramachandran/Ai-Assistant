import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../services/jarvis_api.dart';
import '../services/screen_intelligence_service.dart';
import '../theme/app_theme.dart';

/// Phone Screen Context — lets JARVIS read what's on the user's phone screen
/// by capturing a screenshot and sending it to the PC backend for analysis.
class PhoneContextScreen extends StatefulWidget {
  const PhoneContextScreen({super.key});

  @override
  State<PhoneContextScreen> createState() => _PhoneContextScreenState();
}

class _PhoneContextScreenState extends State<PhoneContextScreen> {
  bool _analyzing = false;
  String? _result;
  String? _error;

  Future<void> _analyzeScreen() async {
    setState(() {
      _analyzing = true;
      _result = null;
      _error = null;
    });

    try {
      final screenService = ScreenIntelligenceService();
      final hasAccessibility = await screenService.isAccessibilityEnabled();
      if (!hasAccessibility) {
        if (mounted) {
          setState(() {
            _error = 'JARVIS Screen Reader is not enabled. Tap below to enable in Accessibility Settings.';
            _analyzing = false;
          });
        }
        await screenService.openAccessibilitySettings();
        return;
      }

      final ctx = await screenService.getScreenContext();
      final api = context.read<JarvisApi>();
      final response = await api.chat(
        'Please summarize and explain what is visible on this screen. Extract any important entities (dates, numbers, links, actionable items).',
        screenContext: ctx,
      );
      if (mounted) {
        setState(() {
          _result = response;
          _analyzing = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not reach JARVIS server or analyze screen: $e';
          _analyzing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        title: const Text('Phone Screen Context'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_rounded, color: AppTheme.accentBlue),
          onPressed: () => Navigator.of(context).pop(),
        ),
        systemOverlayStyle: const SystemUiOverlayStyle(
          statusBarBrightness: Brightness.light,
          statusBarIconBrightness: Brightness.dark,
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Info card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.accentBlue.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.accentBlue.withOpacity(0.2)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline_rounded,
                        color: AppTheme.accentBlue, size: 20),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'JARVIS can understand your phone screen context and provide '
                        'intelligent assistance based on what you\'re viewing.',
                        style: TextStyle(
                            color: AppTheme.textSecondary, fontSize: 13, height: 1.5),
                      ),
                    ),
                  ],
                ),
              ).animate().fadeIn(delay: 100.ms).slideY(begin: 0.1),

              const SizedBox(height: 24),

              // Feature tiles
              _FeatureTile(
                icon: Icons.visibility_rounded,
                title: 'Screen Reading',
                subtitle: 'JARVIS reads your current screen context',
                color: AppTheme.accentBlue,
              ).animate().fadeIn(delay: 200.ms).slideX(begin: -0.1),

              const SizedBox(height: 12),

              _FeatureTile(
                icon: Icons.psychology_rounded,
                title: 'Smart Suggestions',
                subtitle: 'Get AI-powered help for what you\'re doing',
                color: AppTheme.accentPurple,
              ).animate().fadeIn(delay: 300.ms).slideX(begin: -0.1),

              const SizedBox(height: 12),

              _FeatureTile(
                icon: Icons.chat_bubble_outline_rounded,
                title: 'Contextual Chat',
                subtitle: 'Ask questions about your current app or content',
                color: AppTheme.accentGreen,
              ).animate().fadeIn(delay: 400.ms).slideX(begin: -0.1),

              const SizedBox(height: 24),

              // Result area
              if (_result != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  margin: const EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: AppTheme.bgCard,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.borderGlow),
                  ),
                  child: Text(
                    _result!,
                    style: const TextStyle(
                        color: AppTheme.textPrimary, fontSize: 14, height: 1.6),
                  ),
                ).animate().fadeIn().slideY(begin: 0.1),

              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    _error!,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                    textAlign: TextAlign.center,
                  ),
                ),

              // Analyze button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _analyzing ? null : _analyzeScreen,
                  icon: _analyzing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.screen_search_desktop_rounded),
                  label: Text(_analyzing ? 'Analyzing...' : 'Analyze My Screen'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.accentBlue,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                    textStyle: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
              ).animate().fadeIn(delay: 500.ms),

              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;

  const _FeatureTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.bgCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.borderGlow),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withOpacity(0.12),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: AppTheme.textPrimary,
                        fontWeight: FontWeight.w500,
                        fontSize: 14)),
                Text(subtitle,
                    style: const TextStyle(
                        color: AppTheme.textSecondary, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
