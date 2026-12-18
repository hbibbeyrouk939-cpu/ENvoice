import 'package:flutter/material.dart';

import '../theme/atelier_theme.dart';
import '../theme/editorial_assets.dart';

/// Semantic state tone for badges and technical diagnostic pills.
enum EditorialBadgeTone {
  neutral,
  active,
  success,
  warning,
  error,
  disabled,
}

/// Crisp technical status pill (`RAW`, `MASTER`, `48 kHz · 32-bit`, `T4 ONLINE`).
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
          p.cyanSoft,
          p.cyan,
          p.cyan.withValues(alpha: 0.55),
        ),
      EditorialBadgeTone.success => (
          p.successSoft,
          p.safeEmerald,
          p.safeEmerald.withValues(alpha: 0.45),
        ),
      EditorialBadgeTone.warning => (
          p.warningSoft,
          p.warningAmber,
          p.warningAmber.withValues(alpha: 0.45),
        ),
      EditorialBadgeTone.error => (
          p.dangerSoft,
          p.recordRed,
          p.recordRed.withValues(alpha: 0.55),
        ),
      EditorialBadgeTone.disabled => (
          p.disabledBg,
          p.disabledFg,
          p.hairline,
        ),
      EditorialBadgeTone.neutral => (
          p.tactile,
          p.textSecondary,
          p.hairline,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AtelierRadius.pill),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 11.5, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.0,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.45,
              fontFeatures: AtelierTypography.tabular,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Minimal technical section header (zero decorative photographs).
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
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: activeAccent ? p.cyanSoft : p.tactile,
              borderRadius: BorderRadius.circular(AtelierRadius.pill),
              border: Border.all(
                color: activeAccent ? p.cyan.withValues(alpha: 0.6) : p.hairline,
              ),
            ),
            child: Icon(
              asset!.fallbackIcon,
              size: 15,
              color: activeAccent ? p.cyan : p.textSecondary,
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: AtelierTypography.cardTitle(p),
              ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 1.5),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AtelierTypography.bodyMuted(p, size: 11.0),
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
