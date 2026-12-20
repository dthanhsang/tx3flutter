import 'package:flutter/material.dart';

/// Bảng màu lấy cảm hứng trực tiếp từ bản iOS để Android và iOS nhìn đồng nhất 100%.
class CommalPalette {
  final bool isDark;
  const CommalPalette(this.isDark);

  Color get bg => isDark ? const Color(0xFF0A0F1A) : const Color(0xFFF2F4F8);
  Color get card => isDark ? const Color(0xFF141B2D) : Colors.white;
  Color get cardElevated => isDark ? const Color(0xFF1C263D) : const Color(0xFFF7F9FC);
  Color get inputBg => isDark ? const Color(0xFF0E1525) : const Color(0xFFEDF1F7);
  Color get border => isDark ? const Color(0xFF273452) : const Color(0xFFE1E6EF);
  Color get textPrimary => isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  Color get textSecondary => isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  Color get accent => isDark ? const Color(0xFF3B82F6) : const Color(0xFF007AFF);
  Color get accentSoft => accent.withOpacity(isDark ? 0.18 : 0.12);
  Color get success => isDark ? const Color(0xFF34D399) : const Color(0xFF10B981);
  Color get warning => isDark ? const Color(0xFFFBBF24) : const Color(0xFFF59E0B);
  Color get danger => isDark ? const Color(0xFFF87171) : const Color(0xFFEF4444);
  Color get dockBg => isDark ? const Color(0xFF111827).withOpacity(0.95) : Colors.white.withOpacity(0.95);
  Color get terminalBg => const Color(0xFF0B1120);
  Color get terminalText => const Color(0xFF4ADE80);

  static CommalPalette of(BuildContext context) =>
      CommalPalette(Theme.of(context).brightness == Brightness.dark);
}

ThemeData buildCommalTheme({required bool isDark}) {
  final p = CommalPalette(isDark);
  final scheme = ColorScheme.fromSeed(
    seedColor: p.accent,
    brightness: isDark ? Brightness.dark : Brightness.light,
  ).copyWith(
    primary: p.accent,
    surface: p.card,
    error: p.danger,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: isDark ? Brightness.dark : Brightness.light,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    cardTheme: CardThemeData(
      color: p.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.border, width: 0.9),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.inputBg,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: p.accent, width: 1.4),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: p.border),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.card,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
  );
}
