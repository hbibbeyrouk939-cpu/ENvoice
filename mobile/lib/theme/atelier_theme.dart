import 'package:flutter/material.dart';

/// Architectural shape radii for VELVET EDITORIAL & VELVET NOIR.
///
/// Intentionally restrained and hierarchical — avoiding repetitive `24px`
/// cards and pill-everywhere chrome.
abstract final class AtelierRadius {
  static const double stage = 16.0;
  static const double card = 12.0;
  static const double control = 10.0;
  static const double chip = 6.0;
  static const double sheet = 20.0;
}

/// Consistent 4pt editorial spacing scale.
abstract final class AtelierSpacing {
  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 24.0;
}

/// Centralized design tokens for ENvoice's dual-theme identity:
///
/// 1. **LIGHT MODE — VELVET EDITORIAL**
///    - Warm ivory canvas (`#F1EBDD`)
///    - Soft warm-neutral paper surfaces (`#FAF6EE`, `#EBE3D2`)
///    - Deep oxblood burgundy (`#56152B`) for primary actions & active states
///    - Muted champagne gold (`#C5A66D`) as a selective precision accent
///    - Ink charcoal typography (`#292824`)
///
/// 2. **DARK MODE — VELVET NOIR**
///    - Deep warm charcoal canvas (`#171514`, never stark `#000000` everywhere)
///    - Elevated charcoal surfaces (`#25201F`, `#302A28`)
///    - Deep oxblood burgundy (`#56152B`) used strategically, never on every card
///    - Muted champagne gold (`#C5A66D`) as a selective accent, never shiny borders
///    - Warm ivory typography (`#F1EBDD`)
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
    required this.burgundyDeep,
    required this.burgundySoft,
    required this.onBurgundy,
    required this.goldBright,
    required this.goldMid,
    required this.goldDeep,
    required this.crimsonAccent,
    required this.goldHairline,
    required this.goldHairlineStrong,
    required this.recordCrimson,
    required this.dangerSoft,
    required this.safeEmerald,
    required this.successSoft,
    required this.warningAmber,
    required this.warningSoft,
    required this.disabledBg,
    required this.disabledFg,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.onGoldInk,
  });

  /// **DARK MODE — VELVET NOIR**
  static const AtelierPalette dark = AtelierPalette(
    isDark: true,
    scaffoldBg: Color(0xFF171514),
    stageHaloTop: Color(0xFF211A1B),
    stageHaloMid: Color(0xFF1B1716),
    surface: Color(0xFF25201F),
    surfaceElevated: Color(0xFF2F2927),
    surfacePressed: Color(0xFF1E1A19),
    crimsonAccent: Color(0xFF56152B),
    burgundyDeep: Color(0xFF72203C),
    burgundySoft: Color(0xFF331922),
    onBurgundy: Color(0xFFF1EBDD),
    goldBright: Color(0xFFDFC99B),
    goldMid: Color(0xFFC5A66D),
    goldDeep: Color(0xFFD1B681),
    goldHairline: Color(0xFF3A3230),
    goldHairlineStrong: Color(0xFF554A46),
    recordCrimson: Color(0xFFDF4D5E),
    dangerSoft: Color(0xFF3B1B20),
    safeEmerald: Color(0xFF4BB880),
    successSoft: Color(0xFF1B3327),
    warningAmber: Color(0xFFDDA24A),
    warningSoft: Color(0xFF362817),
    disabledBg: Color(0xFF201C1B),
    disabledFg: Color(0xFF5F5852),
    textPrimary: Color(0xFFF1EBDD),
    textSecondary: Color(0xFFBEB5A6),
    textMuted: Color(0xFF8A8175),
    onGoldInk: Color(0xFFF1EBDD),
  );

  /// **LIGHT MODE — VELVET EDITORIAL**
  static const AtelierPalette light = AtelierPalette(
    isDark: false,
    scaffoldBg: Color(0xFFF1EBDD),
    stageHaloTop: Color(0xFFE9E0CD),
    stageHaloMid: Color(0xFFEEE7D8),
    surface: Color(0xFFFAF6EE),
    surfaceElevated: Color(0xFFEBE3D2),
    surfacePressed: Color(0xFFDFD5C0),
    crimsonAccent: Color(0xFF56152B),
    burgundyDeep: Color(0xFF3E0E1E),
    burgundySoft: Color(0xFFE9D8D8),
    onBurgundy: Color(0xFFF6F0E4),
    goldBright: Color(0xFFD8BE89),
    goldMid: Color(0xFFC5A66D),
    goldDeep: Color(0xFF8A6A31),
    goldHairline: Color(0xFFD5C9B4),
    goldHairlineStrong: Color(0xFFB6A68B),
    recordCrimson: Color(0xFFA92434),
    dangerSoft: Color(0xFFF1D9DD),
    safeEmerald: Color(0xFF216B48),
    successSoft: Color(0xFFDAEBE2),
    warningAmber: Color(0xFF9B5E12),
    warningSoft: Color(0xFFF1E3C9),
    disabledBg: Color(0xFFE5DCC8),
    disabledFg: Color(0xFF9B9385),
    textPrimary: Color(0xFF292824),
    textSecondary: Color(0xFF58534A),
    textMuted: Color(0xFF7B7468),
    onGoldInk: Color(0xFFF6F0E4),
  );

  final bool isDark;

  /// Primary screen canvas (`#F1EBDD` light, `#171514` dark).
  final Color scaffoldBg;

  /// Architectural acoustic stage surface tints (restrained, zero neon halo).
  final Color stageHaloTop;
  final Color stageHaloMid;

  /// Card & container surface (`#FAF6EE` light, `#25201F` dark).
  final Color surface;

  /// Secondary interactive control surface (`#EBE3D2` light, `#2F2927` dark).
  final Color surfaceElevated;

  /// Recessed track & pressed well surface.
  final Color surfacePressed;

  /// Signature brand deep oxblood burgundy (`#56152B`).
  final Color crimsonAccent;

  /// Deeper/accent oxblood for hover, focus, or active trim.
  final Color burgundyDeep;

  /// Subtle oxblood wash for selected states and active cards.
  final Color burgundySoft;

  /// High-contrast ivory foreground on oxblood surfaces.
  final Color onBurgundy;

  /// Selective muted champagne gold accents (`#C5A66D` base).
  final Color goldBright;
  final Color goldMid;

  /// Accessible champagne bronze for small labels on the active canvas.
  final Color goldDeep;

  /// Crisp neutral architectural hairlines (never shiny metallic outlines).
  final Color goldHairline;
  final Color goldHairlineStrong;

  /// Semantic status colors — clearly distinguishable across both themes.
  final Color recordCrimson;
  final Color dangerSoft;
  final Color safeEmerald;
  final Color successSoft;
  final Color warningAmber;
  final Color warningSoft;
  final Color disabledBg;
  final Color disabledFg;

  /// Editorial typography ink scale (`#292824` light, `#F1EBDD` dark).
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  /// Foreground ink on primary brand action buttons.
  final Color onGoldInk;

  // Semantic aliases for clean editorial code readability.
  Color get canvas => scaffoldBg;
  Color get borderSubtle => goldHairline;
  Color get borderStrong => goldHairlineStrong;
  Color get burgundy => crimsonAccent;
  Color get gold => goldMid;
  Color get goldText => goldDeep;
  Color get success => safeEmerald;
  Color get warning => warningAmber;
  Color get danger => recordCrimson;

  /// Restrained matte oxblood surface gradient (replaces legacy shiny gold gradient).
  LinearGradient get liquidGoldGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[crimsonAccent, isDark ? const Color(0xFF471022) : burgundyDeep],
      );

  /// Subtle architectural stage backdrop transition without glowing spotlight halos.
  LinearGradient get stageVerticalGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const <double>[0.0, 0.42, 1.0],
        colors: <Color>[stageHaloTop, stageHaloMid, scaffoldBg],
      );

  /// Flat matte editorial card fill (no artificial sheen gradients).
  LinearGradient get velvetCardGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[surface, surface],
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
    Color? burgundyDeep,
    Color? burgundySoft,
    Color? onBurgundy,
    Color? goldBright,
    Color? goldMid,
    Color? goldDeep,
    Color? crimsonAccent,
    Color? goldHairline,
    Color? goldHairlineStrong,
    Color? recordCrimson,
    Color? dangerSoft,
    Color? safeEmerald,
    Color? successSoft,
    Color? warningAmber,
    Color? warningSoft,
    Color? disabledBg,
    Color? disabledFg,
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
      burgundyDeep: burgundyDeep ?? this.burgundyDeep,
      burgundySoft: burgundySoft ?? this.burgundySoft,
      onBurgundy: onBurgundy ?? this.onBurgundy,
      goldBright: goldBright ?? this.goldBright,
      goldMid: goldMid ?? this.goldMid,
      goldDeep: goldDeep ?? this.goldDeep,
      crimsonAccent: crimsonAccent ?? this.crimsonAccent,
      goldHairline: goldHairline ?? this.goldHairline,
      goldHairlineStrong: goldHairlineStrong ?? this.goldHairlineStrong,
      recordCrimson: recordCrimson ?? this.recordCrimson,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      safeEmerald: safeEmerald ?? this.safeEmerald,
      successSoft: successSoft ?? this.successSoft,
      warningAmber: warningAmber ?? this.warningAmber,
      warningSoft: warningSoft ?? this.warningSoft,
      disabledBg: disabledBg ?? this.disabledBg,
      disabledFg: disabledFg ?? this.disabledFg,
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
      burgundyDeep: Color.lerp(burgundyDeep, other.burgundyDeep, t)!,
      burgundySoft: Color.lerp(burgundySoft, other.burgundySoft, t)!,
      onBurgundy: Color.lerp(onBurgundy, other.onBurgundy, t)!,
      goldBright: Color.lerp(goldBright, other.goldBright, t)!,
      goldMid: Color.lerp(goldMid, other.goldMid, t)!,
      goldDeep: Color.lerp(goldDeep, other.goldDeep, t)!,
      crimsonAccent: Color.lerp(crimsonAccent, other.crimsonAccent, t)!,
      goldHairline: Color.lerp(goldHairline, other.goldHairline, t)!,
      goldHairlineStrong:
          Color.lerp(goldHairlineStrong, other.goldHairlineStrong, t)!,
      recordCrimson: Color.lerp(recordCrimson, other.recordCrimson, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      safeEmerald: Color.lerp(safeEmerald, other.safeEmerald, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      warningAmber: Color.lerp(warningAmber, other.warningAmber, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      disabledBg: Color.lerp(disabledBg, other.disabledBg, t)!,
      disabledFg: Color.lerp(disabledFg, other.disabledFg, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      onGoldInk: Color.lerp(onGoldInk, other.onGoldInk, t)!,
    );
  }
}

/// Editorial typography system pairing a classic serif display voice (`Georgia`)
/// for brand wordmarks and section headlines with crisp geometric UI controls
/// and strict `FontFeature.tabularFigures()` for live acoustic meters.
abstract final class AtelierTypography {
  static const String editorialSerif = 'Georgia';
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle wordmark(AtelierPalette p) => TextStyle(
        fontFamily: editorialSerif,
        fontSize: 19,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
        height: 1.1,
        color: p.textPrimary,
      );

  static TextStyle editorialHeadline(AtelierPalette p, {double size = 18}) =>
      TextStyle(
        fontFamily: editorialSerif,
        fontSize: size,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        height: 1.2,
        color: p.textPrimary,
      );

  static TextStyle sectionKicker(AtelierPalette p) => TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.35,
        color: p.goldText,
      );

  static TextStyle cardTitle(AtelierPalette p) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.05,
        color: p.textPrimary,
      );

  static TextStyle bodyMuted(AtelierPalette p, {double size = 12}) => TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: p.textSecondary,
      );

  static TextStyle meterValue(AtelierPalette p, {double size = 12.0}) =>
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

/// Complete Material 3 theme factory for ENvoice (VELVET EDITORIAL & VELVET NOIR).
abstract final class AtelierTheme {
  static ThemeData dark() => _build(AtelierPalette.dark, Brightness.dark);

  static ThemeData light() => _build(AtelierPalette.light, Brightness.light);

  static ThemeData _build(AtelierPalette p, Brightness brightness) {
    final ColorScheme scheme = brightness == Brightness.dark
        ? ColorScheme.dark(
            primary: p.crimsonAccent,
            onPrimary: p.onBurgundy,
            secondary: p.goldMid,
            onSecondary: const Color(0xFF171514),
            tertiary: p.safeEmerald,
            surface: p.surface,
            onSurface: p.textPrimary,
            surfaceContainerHighest: p.surfaceElevated,
            outline: p.borderSubtle,
            outlineVariant: p.borderStrong,
            error: p.recordCrimson,
            onError: const Color(0xFFFFFFFF),
          )
        : ColorScheme.light(
            primary: p.crimsonAccent,
            onPrimary: p.onBurgundy,
            secondary: p.goldMid,
            onSecondary: const Color(0xFF292824),
            tertiary: p.safeEmerald,
            surface: p.surface,
            onSurface: p.textPrimary,
            surfaceContainerHighest: p.surfaceElevated,
            outline: p.borderSubtle,
            outlineVariant: p.borderStrong,
            error: p.recordCrimson,
            onError: const Color(0xFFFFFFFF),
          );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.scaffoldBg,
      canvasColor: p.scaffoldBg,
      dividerColor: p.borderSubtle,
      extensions: <ThemeExtension<dynamic>>[p],
      appBarTheme: AppBarTheme(
        backgroundColor: p.scaffoldBg,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        shape: Border(
          bottom: BorderSide(color: p.borderSubtle, width: 1.0),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 66,
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: p.isDark ? p.crimsonAccent : p.burgundySoft,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>(
          (Set<WidgetState> states) => TextStyle(
            fontSize: 11.5,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? (p.isDark ? p.textPrimary : p.crimsonAccent)
                : p.textSecondary,
          ),
        ),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>(
          (Set<WidgetState> states) => IconThemeData(
            size: 22,
            color: states.contains(WidgetState.selected)
                ? (p.isDark ? p.onBurgundy : p.crimsonAccent)
                : p.textSecondary,
          ),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.goldMid,
        inactiveTrackColor: p.surfacePressed,
        thumbColor: p.crimsonAccent,
        overlayColor: p.crimsonAccent.withValues(alpha: 0.14),
        trackHeight: 4.0,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.surfaceElevated,
        selectedColor: p.crimsonAccent,
        disabledColor: p.disabledBg,
        side: BorderSide(color: p.borderSubtle),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.chip),
        ),
        labelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: p.textPrimary,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: p.onBurgundy,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) {
            if (states.contains(WidgetState.disabled)) {
              return p.disabledFg;
            }
            return states.contains(WidgetState.selected)
                ? p.onBurgundy
                : p.textMuted;
          },
        ),
        trackColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) {
            if (states.contains(WidgetState.disabled)) {
              return p.disabledBg;
            }
            return states.contains(WidgetState.selected)
                ? p.crimsonAccent
                : p.surfacePressed;
          },
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith<Color>(
          (Set<WidgetState> states) => states.contains(WidgetState.selected)
              ? p.crimsonAccent
              : p.borderStrong,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.crimsonAccent,
          foregroundColor: p.onBurgundy,
          disabledBackgroundColor: p.disabledBg,
          disabledForegroundColor: p.disabledFg,
          elevation: 0,
          minimumSize: const Size(48, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.control),
          ),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.15,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          disabledForegroundColor: p.disabledFg,
          minimumSize: const Size(48, 44),
          side: BorderSide(color: p.borderStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.control),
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
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          borderSide: BorderSide(color: p.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          borderSide: BorderSide(color: p.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          borderSide: BorderSide(color: p.crimsonAccent, width: 1.5),
        ),
        labelStyle: TextStyle(color: p.textSecondary, fontSize: 12.5),
        hintStyle: TextStyle(color: p.textMuted, fontSize: 12.5),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AtelierRadius.sheet),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.isDark ? p.surfaceElevated : p.textPrimary,
        contentTextStyle: TextStyle(
          color: p.isDark ? p.textPrimary : p.scaffoldBg,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
        ),
      ),
    );
  }
}

/// Ergonomic palette lookup: `context.atelier.burgundy`.
extension AtelierThemeContext on BuildContext {
  AtelierPalette get atelier =>
      Theme.of(this).extension<AtelierPalette>() ?? AtelierPalette.dark;
}
