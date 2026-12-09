import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Displays the official ENvoice emblem (`assets/branding/atelier_logo.png`)
/// inside a crisp matte architectural frame with a fine champagne hairline —
/// free of neon glow shadows or metallic gradients.
class AtelierBrandMark extends StatelessWidget {
  const AtelierBrandMark({
    this.size = 36,
    this.radius = 9,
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
      padding: const EdgeInsets.all(1.0),
      decoration: BoxDecoration(
        color: p.crimsonAccent,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: p.goldMid.withValues(alpha: p.isDark ? 0.55 : 0.72),
          width: 1.0,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1.2),
        child: ColoredBox(
          color: p.crimsonAccent,
          child: Image.asset(
            logoAssetPath,
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (BuildContext _, Object _, StackTrace? _) {
              return Center(
                child: Icon(
                  Icons.mic_none_rounded,
                  size: size * 0.54,
                  color: p.onBurgundy,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Restrained editorial stage surface with subtle acoustic rule lines —
/// replacing legacy radial spotlight halos and glossy ribbon flourishes.
class VelvetStageBackdrop extends StatelessWidget {
  const VelvetStageBackdrop({
    required this.child,
    this.glowIntensity = 0.0,
    super.key,
  });

  final Widget child;
  final double glowIntensity;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: p.stageVerticalGradient,
      ),
      child: CustomPaint(
        painter: _EditorialStageRulePainter(
          palette: p,
          activity: glowIntensity.clamp(0.0, 1.0),
        ),
        child: child,
      ),
    );
  }
}

class _EditorialStageRulePainter extends CustomPainter {
  const _EditorialStageRulePainter({
    required this.palette,
    required this.activity,
  });

  final AtelierPalette palette;
  final double activity;

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle calibrated horizontal reference hairline behind the stage deck
    final double ruleY = size.height * 0.42;
    final Paint rulePaint = Paint()
      ..color = palette.borderSubtle.withValues(
        alpha: (palette.isDark ? 0.48 : 0.65),
      )
      ..strokeWidth = 0.8;
    canvas.drawLine(Offset(16, ruleY), Offset(size.width - 16, ruleY), rulePaint);

    // Restrained champagne brass accent line when actively recording or playing
    if (activity > 0.02) {
      final Paint accentPaint = Paint()
        ..color = palette.goldMid.withValues(alpha: 0.18 + 0.34 * activity)
        ..strokeWidth = 1.2;
      final double span = size.width * (0.28 + 0.44 * activity);
      final double startX = (size.width - span) * 0.5;
      canvas.drawLine(
        Offset(startX, ruleY),
        Offset(startX + span, ruleY),
        accentPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EditorialStageRulePainter oldDelegate) {
    return oldDelegate.palette != palette ||
        (oldDelegate.activity - activity).abs() > 0.02;
  }
}

/// Editorial matte card surface (`#FAF6EE` light / `#25201F` dark) with crisp
/// 1px hairline border and deliberate `12px` architectural corner radius.
class VelvetCard extends StatelessWidget {
  const VelvetCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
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
        ? p.recordCrimson.withValues(alpha: 0.72)
        : (highlighted
            ? p.goldMid.withValues(alpha: p.isDark ? 0.68 : 0.85)
            : p.borderSubtle);

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: borderColor,
          width: (highlighted || dangerBorder) ? 1.15 : 1.0,
        ),
      ),
      child: child,
    );
  }
}

/// Signature matte Deep Oxblood (`#56152B`) primary action button with warm
/// ivory ink (`#F1EBDD`) and zero metallic gradients or outer drop shadows.
class LiquidGoldButton extends StatelessWidget {
  const LiquidGoldButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 46,
    this.danger = false,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final double height;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool enabled = onPressed != null;

    final Color bgColor = !enabled
        ? p.disabledBg
        : (danger ? p.recordCrimson : p.crimsonAccent);
    final Color fgColor = !enabled
        ? p.disabledFg
        : (danger ? const Color(0xFFFFFFFF) : p.onBurgundy);
    final Color borderColor = !enabled
        ? p.borderSubtle
        : (danger
            ? p.recordCrimson
            : p.goldMid.withValues(alpha: p.isDark ? 0.40 : 0.28));

    return DecoratedBox(
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: borderColor),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          onTap: enabled
              ? () {
                  unawaited(HapticFeedback.mediumImpact());
                  onPressed?.call();
                }
              : null,
          child: SizedBox(
            height: height,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (icon != null) ...<Widget>[
                    Icon(icon, size: 18, color: fgColor),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.15,
                        color: fgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Architectural 6px-radius selector chip (oxblood active state + neutral
/// hairline idle state) — breaking repetitive pill-shaped AI dashboards.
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
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? p.crimsonAccent : p.surfaceElevated,
            borderRadius: BorderRadius.circular(AtelierRadius.chip),
            border: Border.all(
              color: selected
                  ? (p.isDark ? p.goldMid.withValues(alpha: 0.6) : p.crimsonAccent)
                  : p.borderSubtle,
              width: 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(
                  icon,
                  size: 14,
                  color: selected ? p.goldBright : p.textSecondary,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? p.onBurgundy : p.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Fixed-height tabular-figure acoustic readout cell (`LUFS`, `PEAK`, `GR`)
/// with crisp `6px` technical framing (zero jitter during 30 Hz playback updates).
class StudioMeterPill extends StatelessWidget {
  const StudioMeterPill({
    required this.label,
    required this.value,
    this.dotColor,
    super.key,
  });

  final String label;
  final String value;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: p.surfaceElevated,
        borderRadius: BorderRadius.circular(AtelierRadius.chip),
        border: Border.all(color: p.borderSubtle),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          if (dotColor != null) ...<Widget>[
            Container(
              width: 6,
              height: 6,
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
              letterSpacing: 0.4,
              color: p.textMuted,
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: AtelierTypography.meterValue(p, size: 11),
            ),
          ),
        ],
      ),
    );
  }
}
