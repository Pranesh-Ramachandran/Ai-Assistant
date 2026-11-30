import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// ASTRA Dark Theme — derived from the Astra star + orbit icon palette.
class AppTheme {
  // ── Palette (from Astra Icon) ────────────────────────────────────────────
  static const Color bgDeep        = Color(0xFF0A0F24);   // deep space navy
  static const Color bgCard        = Color(0xFF121A36);   // elevated navy card
  static const Color bgSurface     = Color(0xFF182246);   // pill/container surface
  static const Color bgElevated    = Color(0xFF1E2A54);   // input field background

  static const Color accentBlue    = Color(0xFF4A6BFF);   // cobalt orbit ring
  static const Color accentCyan    = Color(0xFF70A1FF);   // bright orbital highlight
  static const Color accentAmber   = Color(0xFFFFC857);   // warm gold orb
  static const Color accentPurple  = Color(0xFF9D7BFF);   // thinking violet
  static const Color accentGreen   = Color(0xFF10B981);   // speaking emerald
  static const Color accentRed     = Color(0xFFEF4444);   // alert / emergency red
  static const Color accentIdle    = Color(0xFF64748B);   // idle slate

  static const Color userBubble    = Color(0xFF1C2850);   // user message bubble
  static const Color jarvisBubble  = Color(0xFF121A36);   // astra message bubble

  static const Color textPrimary   = Color(0xFFEDF4FF);   // ice-white star text
  static const Color textSecondary = Color(0xFF94A3B8);   // secondary slate text
  static const Color textHint      = Color(0xFF64748B);   // hint text

  static const Color borderGlow    = Color(0xFF273668);   // subtle indigo border
  static const Color divider       = Color(0xFF1D284D);

  // Gradient definitions
  static const LinearGradient primaryGradient = LinearGradient(
    colors: [accentBlue, accentCyan],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient bgGradient = LinearGradient(
    colors: [bgDeep, Color(0xFF0E1633)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static ThemeData get darkTheme {
    final base = ThemeData.dark();

    return base.copyWith(
      scaffoldBackgroundColor: bgDeep,
      colorScheme: const ColorScheme.dark(
        primary: accentBlue,
        secondary: accentAmber,
        surface: bgSurface,
        onPrimary: textPrimary,
        onSecondary: bgDeep,
        onSurface: textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: textPrimary),
      ),
      textTheme: _buildTextTheme(base.textTheme),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bgCard,
        hintStyle: const TextStyle(color: textHint),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: borderGlow, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: borderGlow, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: const BorderSide(color: accentBlue, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
      dividerColor: divider,
      cardTheme: CardTheme(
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
