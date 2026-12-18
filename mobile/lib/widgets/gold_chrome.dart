import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Compact ENvoice engineering emblem inside a `#131519` squircle with `1px #262A33` border.
class AtelierBrandMark extends StatelessWidget {
  const AtelierBrandMark({
    this.size = 32,
    this.radius = 10,
    super.key,
  });

  static const String logoAssetPath = 'assets/branding/atelier_logo.png';

  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: p.tactile,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: p.hairlineStrong),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        logoAssetPath,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        errorBuilder: (BuildContext _, Object _, StackTrace? _) {
          return Center(
            child: Icon(
              Icons.graphic_eq_rounded,
              size: size * 0.56,
              color: p.cyan,
            ),
          );
        },
      ),
    );
  }
}

/// Elevated `#131519` engineering panel with crisp `1px #262A33` hairline and `14px` squircle.
class VelvetCard extends StatelessWidget {
  const VelvetCard({
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = AtelierRadius.card,
    this.highlighted = false,
    this.dangerBorder = false,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final bool highlighted;
  final bool dangerBorder;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final Color borderColor = dangerBorder
        ? p.recordRed.withValues(alpha: 0.65)
        : (highlighted ? p.cyan.withValues(alpha: 0.55) : p.hairline);

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.panel,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor, width: 1.0),
      ),
      child: child,
    );
  }
}

/// Precision squircle action button (`BorderRadius.circular(14)`) with subtle 1px
/// top-edge highlight, soft active glow, and crisp `HapticFeedback`.
class LiquidGoldButton extends StatelessWidget {
  const LiquidGoldButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 46,
    this.danger = false,
    this.secondary = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final bool danger;
  final bool secondary;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool enabled = onPressed != null;

    final Color baseBg = !enabled
        ? p.disabledBg
        : (danger ? p.recordRed : (secondary ? p.tactile : p.cyan));
    final Color topHighlight = !enabled
        ? p.disabledBg
        : (danger
            ? const Color(0xFFF06A6E)
            : (secondary ? p.topEdgeHighlight : p.cyanBright));
    final Color fgColor = !enabled
        ? p.disabledFg
        : (danger
            ? const Color(0xFFFFFFFF)
            : (secondary ? p.textPrimary : p.onCyan));
    final Color borderColor = !enabled
        ? p.hairline
        : (danger
            ? p.recordRed
            : (secondary ? p.hairlineStrong : p.cyanBright.withValues(alpha: 0.7)));

    return DecoratedBox(
      decoration: BoxDecoration(
        color: baseBg,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: borderColor, width: 1.0),
        boxShadow: enabled && !secondary
            ? <BoxShadow>[
                BoxShadow(
                  color: (danger ? p.recordRed : p.cyan).withValues(alpha: 0.16),
                  blurRadius: 12,
                  offset: const Offset(0, 2),
                ),
              ]
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          onTap: enabled
              ? () {
                  unawaited(HapticFeedback.lightImpact());
                  onPressed?.call();
                }
              : null,
          child: SizedBox(
            height: height,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                // Subtle 1px top-edge tactile highlight
                Positioned(
                  top: 0,
                  left: 12,
                  right: 12,
                  child: SizedBox(
                    height: 1,
                    child: ColoredBox(
                      color: topHighlight.withValues(alpha: secondary ? 0.55 : 0.45),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (icon != null) ...<Widget>[
                        Icon(icon, size: 17, color: fgColor),
                        const SizedBox(width: 8),
                      ],
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.0,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.1,
                            color: fgColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Tactile squircle chip (`#1A1D23` idle / `#0F2433` + `#38BDF8` active).
class GoldPillChip extends StatelessWidget {
  const GoldPillChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AtelierRadius.chip),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? p.cyanSoft : p.tactile,
            borderRadius: BorderRadius.circular(AtelierRadius.chip),
            border: Border.all(
              color: selected ? p.cyan : p.hairline,
              width: 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(
                  icon,
                  size: 13.5,
                  color: selected ? p.cyan : p.textSecondary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  fontFeatures: AtelierTypography.tabular,
                  color: selected ? p.cyan : p.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Sleek sliding 2-option segmented pill (`RAW | MASTER` or `AI MASTER | MANUAL RACK`).
class SlidingSegmentedPill extends StatelessWidget {
  const SlidingSegmentedPill({
    required this.leftLabel,
    required this.rightLabel,
    required this.isRightSelected,
    required this.onChanged,
    this.height = 34,
    this.enabled = true,
    super.key,
  });

  final String leftLabel;
  final String rightLabel;
  final bool isRightSelected;
  final ValueChanged<bool> onChanged;
  final double height;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Container(
        height: height,
        padding: const EdgeInsets.all(2.5),
        decoration: BoxDecoration(
          color: p.recessed,
          borderRadius: BorderRadius.circular(AtelierRadius.chip),
          border: Border.all(color: p.hairline),
        ),
        child: LayoutBuilder(
          builder: (BuildContext _, BoxConstraints constraints) {
            final double halfW = constraints.maxWidth * 0.5;
            return Stack(
              children: <Widget>[
                AnimatedAlign(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  alignment: isRightSelected
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: halfW,
                    height: double.infinity,
                    decoration: BoxDecoration(
                      color: isRightSelected ? p.cyanSoft : p.tactile,
                      borderRadius: BorderRadius.circular(AtelierRadius.pill),
                      border: Border.all(
                        color: isRightSelected
                            ? p.cyan.withValues(alpha: 0.75)
                            : p.topEdgeHighlight,
                      ),
                    ),
                  ),
                ),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: enabled
                            ? () {
                                if (isRightSelected) {
                                  unawaited(HapticFeedback.selectionClick());
                                  onChanged(false);
                                }
                              }
                            : null,
                        child: Center(
                          child: Text(
                            leftLabel,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11.0,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: !isRightSelected
                                  ? p.textPrimary
                                  : p.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: enabled
                            ? () {
                                if (!isRightSelected) {
                                  unawaited(HapticFeedback.selectionClick());
                                  onChanged(true);
                                }
                              }
                            : null,
                        child: Center(
                          child: Text(
                            rightLabel,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 11.0,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                              color: isRightSelected ? p.cyan : p.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Fixed-height (32 dp) tabular-figure acoustic readout cell (`LUFS`, `PEAK`, `GR`, `RMS`).
class StudioMeterPill extends StatelessWidget {
  const StudioMeterPill({
    required this.label,
    required this.value,
    this.dotColor,
    this.alert = false,
    super.key,
  });

  final String label;
  final String value;
  final Color? dotColor;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: alert ? p.dangerSoft : p.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.pill),
        border: Border.all(
          color: alert ? p.recordRed.withValues(alpha: 0.7) : p.hairline,
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (dotColor != null) ...<Widget>[
                Container(
                  width: 5.5,
                  height: 5.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor,
                  ),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.55,
                  color: alert ? p.recordRed : p.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: AtelierTypography.meterValue(
                p,
                size: 11.0,
                color: alert ? p.recordRed : p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
