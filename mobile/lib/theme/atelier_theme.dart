import 'dart:ui';

import 'package:flutter/material.dart';

/// Velvet Crimson & Liquid Gold design tokens sampled directly from the
/// Atelier Voice branding emblem (`assets/branding/atelier_logo.png`).
///
/// Honors pure black (`#000000`) in Dark Mode and pure white (`#FFFFFF`) in
/// Light Mode while carrying the same luxurious studio identity across both.
@immutable
final class AtelierPalette extends ThemeExtension<AtelierPalette> {
  const AtelierPalette({
    required this.isDark,
    required this.scaffoldBg,
    required this.stageHaloTop,
    required this.stageHaloMid,
    required this.surface,
    required this.surfaceElevated,
    required this.surfacePressed,
    required this.goldBright,
    required this.goldMid,
    required this.goldDeep,
    required this.crimsonAccent,
    required this.goldHairline,
    required this.goldHairlineStrong,
    required this.recordCrimson,
    required this.safeEmerald,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.onGoldInk,
  });

  static const AtelierPalette dark = AtelierPalette(
    isDark: true,
    scaffoldBg: Color(0xFF000000),
    stageHaloTop: Color(0xFF4C010F),
    stageHaloMid: Color(0xFF1A0308),
    surface: Color(0xFF120608),
    surfaceElevated: Color(0xFF1D0A0E),
    surfacePressed: Color(0xFF280E14),
    goldBright: Color(0xFFFEF0B8),
    goldMid: Color(0xFFE4A84B),
    goldDeep: Color(0xFFB87324),
    crimsonAccent: Color(0xFF5A0615),
    goldHairline: Color(0x24F5CF7B),
    goldHairlineStrong: Color(0x5CF5CF7B),
    recordCrimson: Color(0xFFD93848),
    safeEmerald: Color(0xFF34D399),
    textPrimary: Color(0xFFFAF6F0),
    textSecondary: Color(0xFFBBA5A9),
    textMuted: Color(0xFF7D666B),
    onGoldInk: Color(0xFF1A0408),
  );

  static const AtelierPalette light = AtelierPalette(
    isDark: false,
    scaffoldBg: Color(0xFFFFFFFF),
    stageHaloTop: Color(0xFFF6E9EC),
    stageHaloMid: Color(0xFFFCF7F8),
    surface: Color(0xFFFAF6F5),
    surfaceElevated: Color(0xFFF3ECEA),
    surfacePressed: Color(0xFFEAE0DF),
    goldBright: Color(0xFFDDA144),
    goldMid: Color(0xFFB57824),
    goldDeep: Color(0xFF845112),
    crimsonAccent: Color(0xFF6E1423),
    goldHairline: Color(0x2EB57824),
    goldHairlineStrong: Color(0x66B57824),
    recordCrimson: Color(0xFFB91C2C),
    safeEmerald: Color(0xFF059669),
    textPrimary: Color(0xFF14090B),
    textSecondary: Color(0xFF5D4449),
    textMuted: Color(0xFF8E747A),
    onGoldInk: Color(0xFFFFFFFF),
  );

  final bool isDark;
  final Color scaffoldBg;
  final Color stageHaloTop;
  final Color stageHaloMid;
  final Color surface;
  final Color surfaceElevated;
  final Color surfacePressed;
  final Color goldBright;
  final Color goldMid;
  final Color goldDeep;
  final Color crimsonAccent;
  final Color goldHairline;
  final Color goldHairlineStrong;
  final Color recordCrimson;
  final Color safeEmerald;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color onGoldInk;

  LinearGradient get liquidGoldGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[goldBright, goldMid, goldDeep],
      );

  LinearGradient get stageVerticalGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const <double>[0.0, 0.55, 1.0],
        colors: <Color>[stageHaloTop, stageHaloMid, scaffoldBg],
      );

  LinearGradient get velvetCardGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: <Color>[surfaceElevated, surface],
      );

  @override
  AtelierPalette copyWith({
    bool? isDark,
    Color? scaffoldBg,
    Color? stageHaloTop,
    Color? stageHaloMid,
    Color? surface,
    Color? surfaceElevated,
    Color? surfacePressed,
    Color? goldBright,
    Color? goldMid,
    Color? goldDeep,
    Color? crimsonAccent,
    Color? goldHairline,
    Color? goldHairlineStrong,
    Color? recordCrimson,
    Color? safeEmerald,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? onGoldInk,
  }) {
    return AtelierPalette(
      isDark: isDark ?? this.isDark,
      scaffoldBg: scaffoldBg ?? this.scaffoldBg,
      stageHaloTop: stageHaloTop ?? this.stageHaloTop,
      stageHaloMid: stageHaloMid ?? this.stageHaloMid,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfacePressed: surfacePressed ?? this.surfacePressed,
      goldBright: goldBright ?? this.goldBright,
      goldMid: goldMid ?? this.goldMid,
      goldDeep: goldDeep ?? this.goldDeep,
      crimsonAccent: crimsonAccent ?? this.crimsonAccent,
      goldHairline: goldHairline ?? this.goldHairline,
      goldHairlineStrong: goldHairlineStrong ?? this.goldHairlineStrong,
      recordCrimson: recordCrimson ?? this.recordCrimson,
      safeEmerald: safeEmerald ?? this.safeEmerald,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      onGoldInk: onGoldInk ?? this.onGoldInk,
    );
  }

  @override
  AtelierPalette lerp(ThemeExtension<AtelierPalette>? other, double t) {
    if (other is! AtelierPalette) {
      return this;
    }
    return AtelierPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      scaffoldBg: Color.lerp(scaffoldBg, other.scaffoldBg, t)!,
      stageHaloTop: Color.lerp(stageHaloTop, other.stageHaloTop, t)!,
      stageHaloMid: Color.lerp(stageHaloMid, other.stageHaloMid, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfacePressed: Color.lerp(surfacePressed, other.surfacePressed, t)!,
      goldBright: Color.lerp(goldBright, other.goldBright, t)!,
      goldMid: Color.lerp(goldMid, other.goldMid, t)!,
      goldDeep: Color.lerp(goldDeep, other.goldDeep, t)!,
      crimsonAccent: Color.lerp(crimsonAccent, other.crimsonAccent, t)!,
      goldHairline: Color.lerp(goldHairline, other.goldHairline, t)!,
      goldHairlineStrong:
          Color.lerp(goldHairlineStrong, other.goldHairlineStrong, t)!,
      recordCrimson: Color.lerp(recordCrimson, other.recordCrimson, t)!,
      safeEmerald: Color.lerp(safeEmerald, other.safeEmerald, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      onGoldInk: Color.lerp(onGoldInk, other.onGoldInk, t)!,
    );
  }
}

/// Studio typography helpers enforcing tabular figures on live acoustic meters.
abstract final class AtelierTypography {
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle wordmark(AtelierPalette p) => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w800,
        letterSpacing: 2.2,
        color: p.textPrimary,
      );

  static TextStyle sectionKicker(AtelierPalette p) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.4,
        color: p.goldMid,
      );

  static TextStyle cardTitle(AtelierPalette p) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
        color: p.textPrimary,
      );

  static TextStyle meterValue(AtelierPalette p, {double size = 12.5}) =>
      TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w700,
        fontFeatures: tabular,
        color: p.textPrimary,
      );

  static TextStyle timecode(AtelierPalette p, {double size = 11.5}) =>
      TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w600,
        fontFeatures: tabular,
        color: p.textSecondary,
      );
}

/// Complete Material 3 theme factory for Atelier Voice.
abstract final class AtelierTheme {
  static ThemeData dark() => _build(AtelierPalette.dark, Brightness.dark);

  static ThemeData light() => _build(AtelierPalette.light, Brightness.light);

  static ThemeData _build(AtelierPalette p, Brightness brightness) {
    final ColorScheme scheme = brightness == Brightness.dark
        ? ColorScheme.dark(
            primary: p.goldMid,
            onPrimary: p.onGoldInk,
            secondary: p.safeEmerald,
            onSecondary: const Color(0xFF00140D),
            tertiary: p.crimsonAccent,
            surface: p.surface,
            onSurface: p.textPrimary,
            outline: p.goldHairline,
            error: p.recordCrimson,
            onError: const Color(0xFFFFFFFF),
          )
        : ColorScheme.light(
            primary: p.goldMid,
            onPrimary: p.onGoldInk,
            secondary: p.safeEmerald,
            onSecondary: const Color(0xFFFFFFFF),
            tertiary: p.crimsonAccent,
            surface: p.surface,
            onSurface: p.textPrimary,
            outline: p.goldHairline,
            error: p.recordCrimson,
            onError: const Color(0xFFFFFFFF),
          );

    return ThemeData(
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.scaffoldBg,
      canvasColor: p.scaffoldBg,
      dividerColor: p.goldHairline,
      extensions: <ThemeExtension<dynamic>>[p],
      appBarTheme: AppBarTheme(
        backgroundColor: p.scaffoldBg,
        foregroundColor: p.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.scaffoldBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: p.goldMid.withValues(alpha: p.isDark ? 0.18 : 0.15),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>(
          (Set<WidgetState> states) => TextStyle(
            fontSize: 11.5,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? p.goldMid
                : p.textSecondary,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>(
          (Set<WidgetState> states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? p.goldBright
                : p.textSecondary,
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.goldMid,
        inactiveTrackColor: p.goldHairline,
        thumbColor: p.goldBright,
        overlayColor: p.goldMid.withValues(alpha: 0.22),
        trackHeight: 4.0,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surfaceElevated,
        selectedColor: p.crimsonAccent,
        side: BorderSide(color: p.goldHairline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: p.textPrimary,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: p.isDark ? p.goldBright : const Color(0xFFFFFFFF),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? p.goldBright
              : p.textMuted,
        ),
        trackColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? p.crimsonAccent
              : p.surfacePressed,
        ),
        trackOutlineColor: WidgetStateProperty.all<Color>(p.goldHairlineStrong),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.goldMid,
          foregroundColor: p.onGoldInk,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.3,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          side: BorderSide(color: p.goldHairlineStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceElevated,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.goldHairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.goldHairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.goldMid, width: 1.4),
        ),
        labelStyle: TextStyle(color: p.textSecondary, fontSize: 12.5),
        hintStyle: TextStyle(color: p.textMuted, fontSize: 12.5),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );
  }
}

/// Ergonomic palette lookup: `context.atelier.goldMid`.
extension AtelierThemeContext on BuildContext {
  AtelierPalette get atelier =>
      Theme.of(this).extension<AtelierPalette>() ?? AtelierPalette.dark;
}
