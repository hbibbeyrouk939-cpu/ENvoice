import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Precision tactile audio fader for VELVET EDITORIAL & VELVET NOIR.
///
/// Features:
///   - Supports both unipolar (`0..max`) and bipolar (`-6..+6 dB`) tracks with
///     a crisp calibrated zero-center tick and magnetic detent on crossing 0.
///   - Double-tap anywhere on the fader row to reset immediately to [defaultValue].
///   - Tabular-figure live readout badge in burgundy/gold highlight when modified.
///   - Zero neon blur glows or glossy gradients; comfortable 34dp touch target.
class StudioGoldSlider extends StatefulWidget {
  const StudioGoldSlider({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.defaultValue,
    required this.onChanged,
    this.subtitle,
    this.bipolar = false,
    this.enabled = true,
    super.key,
  });

  final String label;
  final String? subtitle;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final double defaultValue;
  final ValueChanged<double> onChanged;
  final bool bipolar;
  final bool enabled;

  @override
  State<StudioGoldSlider> createState() => _StudioGoldSliderState();
}

class _StudioGoldSliderState extends State<StudioGoldSlider> {
  double? _lastValue;

  bool get _isModified => (widget.value - widget.defaultValue).abs() > 0.015;

  void _handleValueChanged(double next) {
    final double clamped = next.clamp(widget.min, widget.max);
    if (widget.bipolar && _lastValue != null) {
      final bool crossedZero =
          (_lastValue! < 0 && clamped >= 0) || (_lastValue! > 0 && clamped <= 0);
      if (crossedZero) {
        unawaited(HapticFeedback.selectionClick());
      }
    }
    _lastValue = clamped;
    widget.onChanged(clamped);
  }

  void _handleDoubleTapReset() {
    if (!widget.enabled) {
      return;
    }
    unawaited(HapticFeedback.lightImpact());
    _lastValue = widget.defaultValue;
    widget.onChanged(widget.defaultValue);
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final double clamped = widget.value.clamp(widget.min, widget.max);
    final double span = (widget.max - widget.min).abs();
    final double normalized = span > 0 ? ((clamped - widget.min) / span) : 0.0;
    final double zeroNorm = widget.bipolar && span > 0
        ? ((0.0 - widget.min) / span).clamp(0.0, 1.0)
        : 0.0;

    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.45,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: _handleDoubleTapReset,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Row(
                      children: <Widget>[
                        Text(
                          widget.label,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.textPrimary,
                          ),
                        ),
                        if (widget.subtitle != null) ...<Widget>[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              widget.subtitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: p.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: _isModified ? p.burgundySoft : p.surfaceElevated,
                      borderRadius: BorderRadius.circular(AtelierRadius.chip),
                      border: Border.all(
                        color: _isModified
                            ? (p.isDark ? p.goldMid : p.crimsonAccent)
                            : p.borderSubtle,
                      ),
                    ),
                    child: Text(
                      widget.valueText,
                      style: AtelierTypography.meterValue(p, size: 11).copyWith(
                        color: _isModified
                            ? (p.isDark ? p.goldBright : p.crimsonAccent)
                            : p.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 34,
                child: LayoutBuilder(
                  builder: (BuildContext _, BoxConstraints constraints) {
                    final double width = constraints.maxWidth;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: widget.enabled
                          ? (DragStartDetails d) => _updateFromDx(
                                d.localPosition.dx,
                                width,
                              )
                          : null,
                      onHorizontalDragUpdate: widget.enabled
                          ? (DragUpdateDetails d) => _updateFromDx(
                                d.localPosition.dx,
                                width,
                              )
                          : null,
                      onTapDown: widget.enabled
                          ? (TapDownDetails d) {
                              unawaited(HapticFeedback.selectionClick());
                              _updateFromDx(d.localPosition.dx, width);
                            }
                          : null,
                      child: CustomPaint(
                        painter: _EditorialFaderTrackPainter(
                          palette: p,
                          normalized: normalized,
                          bipolar: widget.bipolar,
                          zeroNorm: zeroNorm,
                          modified: _isModified,
                        ),
                        child: const SizedBox.expand(),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _updateFromDx(double dx, double width) {
    if (width <= 0) {
      return;
    }
    const double pad = 10.0;
    final double usable = (width - pad * 2).clamp(1.0, width);
    final double t = ((dx - pad) / usable).clamp(0.0, 1.0);
    final double raw = widget.min + t * (widget.max - widget.min);
    if (widget.bipolar && raw.abs() < (widget.max - widget.min) * 0.015) {
      _handleValueChanged(0.0);
      return;
    }
    _handleValueChanged(raw);
  }
}

class _EditorialFaderTrackPainter extends CustomPainter {
  const _EditorialFaderTrackPainter({
    required this.palette,
    required this.normalized,
    required this.bipolar,
    required this.zeroNorm,
    required this.modified,
  });

  final AtelierPalette palette;
  final double normalized;
  final bool bipolar;
  final double zeroNorm;
  final bool modified;

  @override
  void paint(Canvas canvas, Size size) {
    const double pad = 10.0;
    const double trackHeight = 4.5;
    final double midY = size.height * 0.5;
    final double left = pad;
    final double right = size.width - pad;
    final double usable = (right - left).clamp(1.0, size.width);

    // 1. Matte recessed console rail
    final RRect baseRail = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, midY - trackHeight * 0.5, usable, trackHeight),
      const Radius.circular(3),
    );
    final Paint basePaint = Paint()..color = palette.surfacePressed;
    canvas.drawRRect(baseRail, basePaint);

    // 2. Calibrated center zero tick on bipolar EQ faders
    if (bipolar) {
      final double zeroX = left + usable * zeroNorm;
      final Paint tickPaint = Paint()
        ..color = palette.borderStrong
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(zeroX, midY - 7.5),
        Offset(zeroX, midY + 7.5),
        tickPaint,
      );
    }

    // 3. Restrained muted champagne gold active bar (flat, zero neon gradient)
    final double thumbX = left + usable * normalized;
    final double fillStart = bipolar ? (left + usable * zeroNorm) : left;
    final double fillLeft = fillStart < thumbX ? fillStart : thumbX;
    final double fillRight = fillStart > thumbX ? fillStart : thumbX;
    final double fillWidth = (fillRight - fillLeft).clamp(0.0, usable);

    if (fillWidth > 0.5) {
      final RRect activeRail = RRect.fromRectAndRadius(
        Rect.fromLTWH(fillLeft, midY - trackHeight * 0.5, fillWidth, trackHeight),
        const Radius.circular(3),
      );
      final Paint activePaint = Paint()
        ..color = palette.isDark ? palette.goldMid : palette.crimsonAccent;
      canvas.drawRRect(activeRail, activePaint);
    }

    // 4. Precision tactile studio knob/cap (solid matte oxblood + champagne pin)
    final Rect capRect = Rect.fromCenter(
      center: Offset(thumbX, midY),
      width: 14,
      height: 18,
    );
    final RRect capRRect = RRect.fromRectAndRadius(
      capRect,
      const Radius.circular(4),
    );
    final Paint capFill = Paint()
      ..color = modified ? palette.crimsonAccent : palette.surface;
    final Paint capBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = modified ? palette.goldMid : palette.borderStrong;

    canvas.drawRRect(capRRect, capFill);
    canvas.drawRRect(capRRect, capBorder);

    // Calibrated center hairline indicator on the fader cap
    final Paint pinPaint = Paint()
      ..color = modified ? palette.onBurgundy : palette.textSecondary
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(thumbX, midY - 4.5),
      Offset(thumbX, midY + 4.5),
      pinPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _EditorialFaderTrackPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.bipolar != bipolar ||
        oldDelegate.modified != modified ||
        (oldDelegate.normalized - normalized).abs() > 0.001;
  }
}
