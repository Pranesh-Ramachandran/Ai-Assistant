import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// OG JARVIS Light & Clean Theme — matches neural_grid_ui/index.html.
class AppTheme {
  // ── Palette (from OG index.html) ──────────────────────────────────────────
  static const Color bgDeep        = Color(0xFFF8FAFF);   // clean white-blue background
  static const Color bgCard        = Color(0xFFFFFFFF);   // pure white card
  static const Color bgSurface     = Color(0xFFEEF2FA);   // light grey-blue pill/container
  static const Color bgElevated    = Color(0xFFF1F5F9);   // input field background

  static const Color accentBlue    = Color(0xFF0284C7);   // JARVIS electric blue
  static const Color accentCyan    = Color(0xFF0284C7);   // cyan accent
  static const Color accentPurple  = Color(0xFF7C3AED);   // thinking purple
  static const Color accentGreen   = Color(0xFF059669);   // speaking emerald green
  static const Color accentRed     = Color(0xFFEF4444);   // alert red
  static const Color accentIdle    = Color(0xFF94A3B8);   // idle slate blue

  static const Color userBubble    = Color(0xFFEEF2FA);   // user message bubble
  static const Color jarvisBubble  = Color(0xFFFFFFFF);   // jarvis white bubble

  static const Color textPrimary   = Color(0xFF1A2540);   // dark slate primary text
  static const Color textSecondary = Color(0xFF6B7A99);   // secondary slate text
  static const Color textHint      = Color(0xFF94A3B8);   // hint text

  static const Color borderGlow    = Color(0xFFDDE3F0);   // light border
  static const Color divider       = Color(0xFFE2E8F0);

  // Gradient definitions
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [accentBlue, Color(0xFF0369A1)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient bgGradient = LinearGradient(
    colors: [bgDeep, Color(0xFFEEF2FA)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static ThemeData get darkTheme {
    final base = ThemeData.light();

    return base.copyWith(
      scaffoldBackgroundColor: bgDeep,
      colorScheme: const ColorScheme.light(
        primary: accentBlue,
        secondary: accentCyan,
        surface: bgSurface,
        onPrimary: Colors.white,
        onSecondary: Colors.white,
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
        fillColor: bgCard,
        hintStyle: const TextStyle(color: textHint),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: borderGlow, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: borderGlow, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: accentBlue, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      ),
      dividerColor: divider,
      cardTheme: CardTheme(
        color: bgCard,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderGlow, width: 1),
        ),
      ),
    );
  }

  static TextTheme _buildTextTheme(TextTheme base) {
    return GoogleFonts.interTextTheme(base).copyWith(
      displayLarge : GoogleFonts.inter(color: textPrimary, fontWeight: FontWeight.w700, letterSpacing: -0.5),
      displayMedium: GoogleFonts.inter(color: textPrimary, fontWeight: FontWeight.w700),
      titleLarge   : GoogleFonts.inter(color: textPrimary, fontWeight: FontWeight.w600, fontSize: 18),
      titleMedium  : GoogleFonts.inter(color: textPrimary, fontWeight: FontWeight.w500, fontSize: 15),
      bodyLarge    : GoogleFonts.inter(color: textPrimary, fontSize: 14, height: 1.5),
      bodyMedium   : GoogleFonts.inter(color: textSecondary, fontSize: 13),
      bodySmall    : GoogleFonts.inter(color: textHint, fontSize: 11),
      labelLarge   : GoogleFonts.inter(color: accentBlue, fontWeight: FontWeight.w600, fontSize: 13),
    );
  }
}
