import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Displays the official Atelier Voice logo (`assets/branding/atelier_logo.png`)
/// inside a liquid-gold rimmed squircle, with a clean fallback if the PNG has
/// not yet been placed in `mobile/assets/branding/`.
class AtelierBrandMark extends StatelessWidget {
  const AtelierBrandMark({
    this.size = 38,
    this.radius = 11,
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
      padding: const EdgeInsets.all(1.4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: p.liquidGoldGradient,
        boxShadow: p.isDark
            ? <BoxShadow>[
                BoxShadow(
                  color: p.goldMid.withValues(alpha: 0.25),
                  blurRadius: 12,
                  spreadRadius: 0.5,
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1.2),
        child: ColoredBox(
          color: p.stageHaloTop,
          child: Image.asset(
            logoAssetPath,
            width: size,
            height: size,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (BuildContext _, Object _, StackTrace? _) {
              return DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: <Color>[p.stageHaloTop, p.stageHaloMid],
                  ),
                ),
                child: Icon(
                  Icons.mic_none_rounded,
                  size: size * 0.58,
                  color: p.goldBright,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Velvet Crimson studio backdrop with a subtle golden acoustic ribbon sweep
/// derived directly from the Atelier Voice emblem.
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
        painter: _VelvetRibbonPainter(
          palette: p,
          glowIntensity: glowIntensity.clamp(0.0, 1.0),
        ),
        child: child,
      ),
    );
  }
}

class _VelvetRibbonPainter extends CustomPainter {
  const _VelvetRibbonPainter({
    required this.palette,
    required this.glowIntensity,
  });

  final AtelierPalette palette;
  final double glowIntensity;

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Subtle radial velvet glow behind the upper-center vocal stage
    final Offset center = Offset(size.width * 0.5, size.height * 0.34);
    final double radius = math.max(size.width * 0.62, 160.0);
    final Paint haloPaint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          palette.goldMid.withValues(
            alpha: (palette.isDark ? 0.10 : 0.06) + 0.12 * glowIntensity,
          ),
          palette.stageHaloTop.withValues(alpha: palette.isDark ? 0.45 : 0.18),
          Colors.transparent,
        ],
        stops: const <double>[0.0, 0.45, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, haloPaint);

    // 2. Delicate sweeping golden acoustic wave lines inspired by the logo ribbons
    final Path waveA = Path()
      ..moveTo(-10, size.height * 0.72)
      ..cubicTo(
        size.width * 0.28,
        size.height * 0.90,
        size.width * 0.65,
        size.height * 0.18,
        size.width + 10,
        size.height * 0.36,
      );

    final Path waveB = Path()
      ..moveTo(-10, size.height * 0.78)
      ..cubicTo(
        size.width * 0.34,
        size.height * 0.54,
        size.width * 0.72,
        size.height * 0.86,
        size.width + 10,
        size.height * 0.46,
      );

    final Paint ribbonPaintA = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = LinearGradient(
        colors: <Color>[
          palette.goldDeep.withValues(alpha: 0.05),
          palette.goldBright.withValues(
            alpha: (palette.isDark ? 0.24 : 0.16) + 0.14 * glowIntensity,
          ),
          palette.goldMid.withValues(alpha: 0.06),
        ],
      ).createShader(Offset.zero & size);

    final Paint ribbonPaintB = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.85
      ..color = palette.goldMid.withValues(
        alpha: (palette.isDark ? 0.13 : 0.09) + 0.08 * glowIntensity,
      );

    canvas.drawPath(waveA, ribbonPaintA);
    canvas.drawPath(waveB, ribbonPaintB);
  }

  @override
  bool shouldRepaint(covariant _VelvetRibbonPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        (oldDelegate.glowIntensity - glowIntensity).abs() > 0.01;
  }
}

/// Velvet charcoal container with subtle translucent gold border and optional glow.
class VelvetCard extends StatelessWidget {
  const VelvetCard({
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.borderRadius = 20,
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
        ? p.recordCrimson.withValues(alpha: 0.75)
        : (highlighted ? p.goldHairlineStrong : p.goldHairline);

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: p.velvetCardGradient,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor),
        boxShadow: highlighted && p.isDark
            ? <BoxShadow>[
                BoxShadow(
                  color: p.goldMid.withValues(alpha: 0.12),
                  blurRadius: 18,
                  spreadRadius: -4,
                ),
              ]
            : null,
      ),
      child: child,
    );
  }
}

/// Signature tactile Liquid Gold primary action button.
class LiquidGoldButton extends StatelessWidget {
  const LiquidGoldButton({
    required this.label,
    required this.onPressed,
    this.icon,
    this.height = 48,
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

    final Gradient bgGradient = danger
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[
              p.recordCrimson,
              const Color(0xFF8C1422),
            ],
          )
        : p.liquidGoldGradient;

    final Color fgColor = danger ? const Color(0xFFFFFFFF) : p.onGoldInk;

    return Opacity(
      opacity: enabled ? 1.0 : 0.42,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: bgGradient,
          borderRadius: BorderRadius.circular(15),
          boxShadow: enabled && p.isDark
              ? <BoxShadow>[
                  BoxShadow(
                    color: (danger ? p.recordCrimson : p.goldMid)
                        .withValues(alpha: 0.28),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(15),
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
                      Icon(icon, size: 19, color: fgColor),
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.3,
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
      ),
    );
  }
}

/// Selectable velvet/gold pill chip for style presets, reverb spaces, and A/B toggle.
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
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[p.crimsonAccent, p.stageHaloTop],
                  )
                : null,
            color: selected ? null : p.surfaceElevated,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? p.goldMid : p.goldHairline,
              width: selected ? 1.2 : 1.0,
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
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected
                      ? (p.isDark ? p.goldBright : const Color(0xFFFFFFFF))
                      : p.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Compact tabular-figure meter pill (`LUFS`, `PEAK`, `GR`) for the acoustic stage.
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: p.surfaceElevated.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: p.goldHairline),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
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
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: p.textMuted,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            value,
            style: AtelierTypography.meterValue(p, size: 11.5),
          ),
        ],
      ),
    );
  }
}
