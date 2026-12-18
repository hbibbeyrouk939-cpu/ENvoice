import 'package:flutter/material.dart';

/// Precision squircle and panel radii for the Dark Engineering Studio aesthetic.
abstract final class AtelierRadius {
  static const double stage = 16.0;
  static const double card = 14.0;
  static const double control = 14.0;
  static const double chip = 10.0;
  static const double pill = 8.0;
  static const double sheet = 20.0;
}

/// Consistent 4pt engineering studio spacing scale.
abstract final class AtelierSpacing {
  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 24.0;
}

/// Dark-First Precision Design Tokens for ENvoice Dark Engineering Studio:
///   - Canvas:            #0B0C0E
///   - Elevated Panels:   #131519
///   - Tactile Controls:  #1A1D23
///   - 1px Hairlines:     #262A33
///   - Primary Text:      #F4F5F7
///   - Secondary Text:    #8B92A1
///   - Precision Cyan:    #38BDF8
///   - Record / Clip Red: #E5484D
@immutable
final class AtelierPalette extends ThemeExtension<AtelierPalette> {
  const AtelierPalette({
    required this.isDark,
    required this.canvas,
    required this.panel,
    required this.tactile,
    required this.recessed,
    required this.hairline,
    required this.hairlineStrong,
    required this.topEdgeHighlight,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.cyan,
    required this.cyanBright,
    required this.cyanSoft,
    required this.onCyan,
    required this.recordRed,
    required this.dangerSoft,
    required this.safeEmerald,
    required this.successSoft,
    required this.warningAmber,
    required this.warningSoft,
    required this.disabledBg,
    required this.disabledFg,
  });

  /// Primary Dark Engineering Studio token set.
  static const AtelierPalette dark = AtelierPalette(
    isDark: true,
    canvas: Color(0xFF0B0C0E),
    panel: Color(0xFF131519),
    tactile: Color(0xFF1A1D23),
    recessed: Color(0xFF0E1014),
    hairline: Color(0xFF262A33),
    hairlineStrong: Color(0xFF333946),
    topEdgeHighlight: Color(0xFF2E3442),
    textPrimary: Color(0xFFF4F5F7),
    textSecondary: Color(0xFF8B92A1),
    textMuted: Color(0xFF5D6472),
    cyan: Color(0xFF38BDF8),
    cyanBright: Color(0xFF7DD3FC),
    cyanSoft: Color(0xFF0F2433),
    onCyan: Color(0xFF04131D),
    recordRed: Color(0xFFE5484D),
    dangerSoft: Color(0xFF2A1317),
    safeEmerald: Color(0xFF22C55E),
    successSoft: Color(0xFF0F261A),
    warningAmber: Color(0xFFF59E0B),
    warningSoft: Color(0xFF291F0E),
    disabledBg: Color(0xFF14161B),
    disabledFg: Color(0xFF4B515E),
  );

  /// Dark-first precision fallback so system light mode still renders the
  /// exact Dark Engineering Studio surface hierarchy cleanly.
  static const AtelierPalette light = dark;

  final bool isDark;
  final Color canvas;
  final Color panel;
  final Color tactile;
  final Color recessed;
  final Color hairline;
  final Color hairlineStrong;
  final Color topEdgeHighlight;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color cyan;
  final Color cyanBright;
  final Color cyanSoft;
  final Color onCyan;
  final Color recordRed;
  final Color dangerSoft;
  final Color safeEmerald;
  final Color successSoft;
  final Color warningAmber;
  final Color warningSoft;
  final Color disabledBg;
  final Color disabledFg;

  // Compatibility semantic aliases across studio widgets
  Color get scaffoldBg => canvas;
  Color get surface => panel;
  Color get surfaceElevated => tactile;
  Color get surfacePressed => recessed;
  Color get borderSubtle => hairline;
  Color get borderStrong => hairlineStrong;
  Color get crimsonAccent => cyan;
  Color get onBurgundy => onCyan;
  Color get burgundySoft => cyanSoft;
  Color get goldMid => cyan;
  Color get goldBright => cyanBright;
  Color get goldText => cyan;
  Color get recordCrimson => recordRed;

  @override
  AtelierPalette copyWith({
    bool? isDark,
    Color? canvas,
    Color? panel,
    Color? tactile,
    Color? recessed,
    Color? hairline,
    Color? hairlineStrong,
    Color? topEdgeHighlight,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? cyan,
    Color? cyanBright,
    Color? cyanSoft,
    Color? onCyan,
    Color? recordRed,
    Color? dangerSoft,
    Color? safeEmerald,
    Color? successSoft,
    Color? warningAmber,
    Color? warningSoft,
    Color? disabledBg,
    Color? disabledFg,
  }) {
    return AtelierPalette(
      isDark: isDark ?? this.isDark,
      canvas: canvas ?? this.canvas,
      panel: panel ?? this.panel,
      tactile: tactile ?? this.tactile,
      recessed: recessed ?? this.recessed,
      hairline: hairline ?? this.hairline,
      hairlineStrong: hairlineStrong ?? this.hairlineStrong,
      topEdgeHighlight: topEdgeHighlight ?? this.topEdgeHighlight,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      cyan: cyan ?? this.cyan,
      cyanBright: cyanBright ?? this.cyanBright,
      cyanSoft: cyanSoft ?? this.cyanSoft,
      onCyan: onCyan ?? this.onCyan,
      recordRed: recordRed ?? this.recordRed,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      safeEmerald: safeEmerald ?? this.safeEmerald,
      successSoft: successSoft ?? this.successSoft,
      warningAmber: warningAmber ?? this.warningAmber,
      warningSoft: warningSoft ?? this.warningSoft,
      disabledBg: disabledBg ?? this.disabledBg,
      disabledFg: disabledFg ?? this.disabledFg,
    );
  }

  @override
  AtelierPalette lerp(ThemeExtension<AtelierPalette>? other, double t) {
    if (other is! AtelierPalette) {
      return this;
    }
    return AtelierPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      panel: Color.lerp(panel, other.panel, t)!,
      tactile: Color.lerp(tactile, other.tactile, t)!,
      recessed: Color.lerp(recessed, other.recessed, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      hairlineStrong: Color.lerp(hairlineStrong, other.hairlineStrong, t)!,
      topEdgeHighlight:
          Color.lerp(topEdgeHighlight, other.topEdgeHighlight, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      cyan: Color.lerp(cyan, other.cyan, t)!,
      cyanBright: Color.lerp(cyanBright, other.cyanBright, t)!,
      cyanSoft: Color.lerp(cyanSoft, other.cyanSoft, t)!,
      onCyan: Color.lerp(onCyan, other.onCyan, t)!,
      recordRed: Color.lerp(recordRed, other.recordRed, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      safeEmerald: Color.lerp(safeEmerald, other.safeEmerald, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      warningAmber: Color.lerp(warningAmber, other.warningAmber, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      disabledBg: Color.lerp(disabledBg, other.disabledBg, t)!,
      disabledFg: Color.lerp(disabledFg, other.disabledFg, t)!,
    );
  }
}

/// Clean geometric sans + strict monospace tabular figures (`FontFeature.tabularFigures()`)
/// for all timers, dBFS, LUFS, dBTP, and Hz readouts.
abstract final class AtelierTypography {
  static const String monoFamily = 'monospace';
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle wordmark(AtelierPalette p) => TextStyle(
        fontSize: 16.5,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        height: 1.1,
        color: p.textPrimary,
      );

  static TextStyle editorialHeadline(AtelierPalette p, {double size = 16}) =>
      TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.25,
        height: 1.2,
        color: p.textPrimary,
      );

  static TextStyle sectionKicker(AtelierPalette p) => TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.85,
        color: p.textSecondary,
      );

  static TextStyle cardTitle(AtelierPalette p) => TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: p.textPrimary,
      );

  static TextStyle bodyMuted(AtelierPalette p, {double size = 12}) => TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w400,
        height: 1.38,
        color: p.textSecondary,
      );

  static TextStyle meterValue(
    AtelierPalette p, {
    double size = 12.0,
    Color? color,
  }) =>
      TextStyle(
        fontFamily: monoFamily,
        fontSize: size,
        fontWeight: FontWeight.w700,
        fontFeatures: tabular,
        letterSpacing: -0.2,
        color: color ?? p.textPrimary,
      );

  static TextStyle heroTimer(
    AtelierPalette p, {
    double size = 40.0,
    Color? color,
  }) =>
      TextStyle(
        fontFamily: monoFamily,
        fontSize: size,
        fontWeight: FontWeight.w700,
        fontFeatures: tabular,
        letterSpacing: -1.0,
        height: 1.05,
        color: color ?? p.textPrimary,
      );

  static TextStyle timecode(AtelierPalette p, {double size = 11.5}) =>
      TextStyle(
        fontFamily: monoFamily,
        fontSize: size,
        fontWeight: FontWeight.w600,
        fontFeatures: tabular,
        color: p.textSecondary,
      );
}

/// Material 3 Dark Engineering Studio theme factory.
abstract final class AtelierTheme {
  static ThemeData dark() => _build(AtelierPalette.dark);

  static ThemeData light() => _build(AtelierPalette.dark);

  static ThemeData _build(AtelierPalette p) {
    final ColorScheme scheme = ColorScheme.dark(
      primary: p.cyan,
      onPrimary: p.onCyan,
      secondary: p.cyan,
      onSecondary: p.onCyan,
      tertiary: p.safeEmerald,
      surface: p.panel,
      onSurface: p.textPrimary,
      surfaceContainerHighest: p.tactile,
      outline: p.hairline,
      outlineVariant: p.hairlineStrong,
      error: p.recordRed,
      onError: const Color(0xFFFFFFFF),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.canvas,
      canvasColor: p.canvas,
      dividerColor: p.hairline,
      extensions: <ThemeExtension<dynamic>>[p],
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        toolbarHeight: 54,
        shape: Border(
          bottom: BorderSide(color: p.hairline, width: 1.0),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 62,
        backgroundColor: p.panel,
        surfaceTintColor: Colors.transparent,
        indicatorColor: p.cyanSoft,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          side: BorderSide(color: p.cyan.withValues(alpha: 0.45)),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>(
          (Set<WidgetState> states) => TextStyle(
            fontSize: 11.0,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            letterSpacing: 0.15,
            color: states.contains(WidgetState.selected)
                ? p.cyan
                : p.textSecondary,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>(
          (Set<WidgetState> states) => IconThemeData(
            size: 20,
            color: states.contains(WidgetState.selected)
                ? p.cyan
                : p.textSecondary,
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.cyan,
        inactiveTrackColor: p.recessed,
        thumbColor: p.tactile,
        overlayColor: p.cyan.withValues(alpha: 0.12),
        trackHeight: 4.0,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) {
            if (states.contains(WidgetState.disabled)) {
              return p.disabledFg;
            }
            return states.contains(WidgetState.selected)
                ? p.onCyan
                : p.textSecondary;
          },
        ),
        trackColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) {
            if (states.contains(WidgetState.disabled)) {
              return p.disabledBg;
            }
            return states.contains(WidgetState.selected) ? p.cyan : p.recessed;
          },
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) =>
              states.contains(WidgetState.selected) ? p.cyan : p.hairlineStrong,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.cyan,
          foregroundColor: p.onCyan,
          disabledBackgroundColor: p.disabledBg,
          disabledForegroundColor: p.disabledFg,
          elevation: 0,
          minimumSize: const Size(48, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.control),
          ),
          textStyle: const TextStyle(
            fontSize: 13.0,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: p.tactile,
          foregroundColor: p.textPrimary,
          disabledForegroundColor: p.disabledFg,
          minimumSize: const Size(44, 42),
          side: BorderSide(color: p.hairlineStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.control),
          ),
          textStyle: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.recessed,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.chip),
          borderSide: BorderSide(color: p.hairline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.chip),
          borderSide: BorderSide(color: p.hairline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.chip),
          borderSide: BorderSide(color: p.cyan, width: 1.3),
        ),
        labelStyle: TextStyle(color: p.textSecondary, fontSize: 12.0),
        hintStyle: TextStyle(color: p.textMuted, fontSize: 12.0),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.panel,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AtelierRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.tactile,
        contentTextStyle: TextStyle(
          color: p.textPrimary,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          side: BorderSide(color: p.hairlineStrong),
        ),
      ),
    );
  }
}

/// Ergonomic palette lookup: `context.atelier.cyan`.
extension AtelierThemeContext on BuildContext {
  AtelierPalette get atelier =>
      Theme.of(this).extension<AtelierPalette>() ?? AtelierPalette.dark;
}
