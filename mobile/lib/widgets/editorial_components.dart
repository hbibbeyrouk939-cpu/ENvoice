import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';
import '../theme/editorial_assets.dart';

/// Semantic state tone for badges and diagnostic readouts.
enum EditorialBadgeTone {
  neutral,
  active,
  success,
  warning,
  error,
  disabled,
}

/// Restrained editorial status badge with accessible contrast in both
/// Velvet Editorial (Light) and Velvet Noir (Dark) themes.
class EditorialStateBadge extends StatelessWidget {
  const EditorialStateBadge({
    required this.label,
    this.tone = EditorialBadgeTone.neutral,
    this.icon,
    super.key,
  });

  final String label;
  final EditorialBadgeTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;

    final (Color bg, Color fg, Color border) = switch (tone) {
      EditorialBadgeTone.active => (
          p.crimsonAccent,
          p.onBurgundy,
          p.crimsonAccent,
        ),
      EditorialBadgeTone.success => (
          p.successSoft,
          p.safeEmerald,
          p.safeEmerald.withValues(alpha: 0.35),
        ),
      EditorialBadgeTone.warning => (
          p.warningSoft,
          p.warningAmber,
          p.warningAmber.withValues(alpha: 0.38),
        ),
      EditorialBadgeTone.error => (
          p.dangerSoft,
          p.recordCrimson,
          p.recordCrimson.withValues(alpha: 0.42),
        ),
      EditorialBadgeTone.disabled => (
          p.disabledBg,
          p.disabledFg,
          p.borderSubtle,
        ),
      EditorialBadgeTone.neutral => (
          p.surfaceElevated,
          p.textSecondary,
          p.borderSubtle,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AtelierRadius.chip),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              fontFeatures: AtelierTypography.tabular,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact photographic editorial thumbnail framing ENvoice's studio features
/// (condenser booth, mastering EQ console, optical tubes, acoustic chamber,
/// and broadcast mastering desk) with hairline borders and warm tonal integration.
class EditorialFeatureThumbnail extends StatelessWidget {
  const EditorialFeatureThumbnail({
    required this.asset,
    this.width = 72,
    this.height = 54,
    this.radius = AtelierRadius.control,
    this.active = false,
    super.key,
  });

  final EditorialAsset asset;
  final double width;
  final double height;
  final double radius;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: active ? p.goldMid : p.borderSubtle,
          width: active ? 1.2 : 1.0,
        ),
        color: p.surfacePressed,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Image.asset(
            asset.assetPath,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (BuildContext _, Object _, StackTrace? _) {
              return ColoredBox(
                color: p.surfaceElevated,
                child: Center(
                  child: Icon(
                    asset.fallbackIcon,
                    size: 20,
                    color: p.goldText,
                  ),
                ),
              );
            },
          ),
          // Subtle matte tonal glaze so photographs sit harmoniously on ivory or charcoal
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  Colors.transparent,
                  const Color(0xFF171514).withValues(alpha: p.isDark ? 0.22 : 0.14),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Editorial section header with optional studio thumbnail, serif headline,
/// concise technical subtitle, and optional trailing action.
class EditorialSectionHeader extends StatelessWidget {
  const EditorialSectionHeader({
    required this.title,
    this.subtitle,
    this.asset,
    this.trailing,
    this.activeAccent = false,
    super.key,
  });

  final String title;
  final String? subtitle;
  final EditorialAsset? asset;
  final Widget? trailing;
  final bool activeAccent;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        if (asset != null) ...<Widget>[
          EditorialFeatureThumbnail(
            asset: asset!,
            width: 58,
            height: 44,
            radius: 8,
            active: activeAccent,
          ),
          const SizedBox(width: 12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: AtelierTypography.editorialHeadline(p, size: 15.5),
              ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AtelierTypography.bodyMuted(p, size: 11.5),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...<Widget>[
          const SizedBox(width: 8),
          trailing!,
        ],
      ],
    );
  }
}

/// Persistent Light / Dark / System theme selector styled in the
/// VELVET EDITORIAL & VELVET NOIR design language.
class EditorialThemeSelector extends StatelessWidget {
  const EditorialThemeSelector({
    required this.currentMode,
    required this.onChanged,
    super.key,
  });

  final ThemeMode currentMode;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    const List<(ThemeMode, String, IconData)> options =
        <(ThemeMode, String, IconData)>[
      (ThemeMode.light, 'Light', Icons.light_mode_outlined),
      (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
      (ThemeMode.system, 'System', Icons.brightness_auto_outlined),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        children: options.map(((ThemeMode, String, IconData) item) {
          final bool selected = currentMode == item.$1;
          return Expanded(
            child: Semantics(
              button: true,
              selected: selected,
              label: '${item.$2} appearance mode',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AtelierRadius.chip),
                  onTap: () {
                    unawaited(HapticFeedback.selectionClick());
                    onChanged(item.$1);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    height: 38,
                    decoration: BoxDecoration(
                      color: selected ? p.crimsonAccent : Colors.transparent,
                      borderRadius: BorderRadius.circular(AtelierRadius.chip),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(
                          item.$3,
                          size: 15,
                          color: selected ? p.onBurgundy : p.textSecondary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          item.$2,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w600,
                            color: selected ? p.onBurgundy : p.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(growable: false),
      ),
    );
  }
}
