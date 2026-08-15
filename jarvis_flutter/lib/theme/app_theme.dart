import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class AppTheme {
  // ── Color Palette ────────────────────────────────────────────────────────────
  static const Color bgDeep        = Color(0xFF080B14);   // near-black navy
  static const Color bgCard        = Color(0xFF0D1117);   // slightly lighter
  static const Color bgSurface     = Color(0xFF13192A);   // card surface
  static const Color bgElevated    = Color(0xFF1A2035);   // elevated elements

  static const Color accentBlue    = Color(0xFF4FC3F7);   // JARVIS electric blue
  static const Color accentCyan    = Color(0xFF00E5FF);   // bright cyan
  static const Color accentPurple  = Color(0xFF7B61FF);   // violet accent
  static const Color accentGreen   = Color(0xFF00E676);   // success / online green

  static const Color userBubble    = Color(0xFF1E3A5F);   // user message bubble
  static const Color jarvisBubble  = Color(0xFF0D2137);   // jarvis bubble

  static const Color textPrimary   = Color(0xFFE8F0FE);
  static const Color textSecondary = Color(0xFF8A9BB5);
  static const Color textHint      = Color(0xFF4A5568);

  static const Color borderGlow    = Color(0x3000E5FF);   // cyan glow border
  static const Color divider       = Color(0xFF1E293B);

  // Gradient definitions
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [accentBlue, accentCyan],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient bgGradient = LinearGradient(
    colors: [bgDeep, Color(0xFF0A0F1E)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const RadialGradient micGlowGradient = RadialGradient(
    colors: [Color(0xFF4FC3F780), Colors.transparent],
    radius: 0.8,
  );

  static ThemeData get darkTheme {
    final base = ThemeData.dark();

    return base.copyWith(
      scaffoldBackgroundColor: bgDeep,
      colorScheme: const ColorScheme.dark(
        primary: accentBlue,
        secondary: accentCyan,
        surface: bgSurface,
        onPrimary: Colors.black,
        onSecondary: Colors.black,
        onSurface: textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: accentBlue),
      ),
      textTheme: _buildTextTheme(base.textTheme),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgElevated,
        hintStyle: const TextStyle(color: textHint),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: const BorderSide(color: borderGlow, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: const BorderSide(color: borderGlow, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: const BorderSide(color: accentCyan, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      ),
      dividerColor: divider,
      cardTheme: CardThemeData(
        color: bgCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: borderGlow, width: 1),
        ),
      ),
    );
  }

  static TextTheme _buildTextTheme(TextTheme base) {
    return GoogleFonts.outfitTextTheme(base).copyWith(
      displayLarge : GoogleFonts.outfit(color: textPrimary, fontWeight: FontWeight.w700, letterSpacing: -1),
      displayMedium: GoogleFonts.outfit(color: textPrimary, fontWeight: FontWeight.w700),
      titleLarge   : GoogleFonts.outfit(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 20),
      titleMedium  : GoogleFonts.outfit(color: textPrimary, fontWeight: FontWeight.w500, fontSize: 16),
      bodyLarge    : GoogleFonts.outfit(color: textPrimary, fontSize: 15, height: 1.6),
      bodyMedium   : GoogleFonts.outfit(color: textSecondary, fontSize: 14),
      bodySmall    : GoogleFonts.outfit(color: textHint, fontSize: 12),
      labelLarge   : GoogleFonts.outfit(color: accentBlue, fontWeight: FontWeight.w600, fontSize: 14),
    );
  }
}
