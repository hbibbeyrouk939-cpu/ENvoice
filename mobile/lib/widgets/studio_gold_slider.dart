import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Precision Dark Engineering Studio Fader:
///   - Calibrated tick marks along the scale rail + magnetic zero-center detent
///   - Precision Cyan (`#38BDF8`) active rail & machined `#1A1D23` thumb cap
///   - Live tabular numeric pill readout highlighted on active drag
///   - Double-tap anywhere on the fader row to snap back to [defaultValue].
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
  bool _dragging = false;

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
    final bool highlightPill = _dragging || _isModified;

    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.42,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onDoubleTap: _handleDoubleTapReset,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(
                height: 24,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Row(
                        children: <Widget>[
                          Text(
                            widget.label,
                            style: TextStyle(
                              fontSize: 12.5,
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
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                  color: p.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: _dragging
                            ? p.cyan
                            : (highlightPill ? p.cyanSoft : p.recessed),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: highlightPill ? p.cyan : p.hairline,
                        ),
                      ),
                      child: Text(
                        widget.valueText,
                        style: AtelierTypography.meterValue(
                          p,
                          size: 11.0,
                          color: _dragging
                              ? p.onCyan
                              : (highlightPill ? p.cyan : p.textSecondary),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 32,
                child: LayoutBuilder(
                  builder: (BuildContext _, BoxConstraints constraints) {
                    final double width = constraints.maxWidth;
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onHorizontalDragStart: widget.enabled
                          ? (DragStartDetails d) {
                              setState(() => _dragging = true);
                              _updateFromDx(d.localPosition.dx, width);
                            }
                          : null,
                      onHorizontalDragUpdate: widget.enabled
                          ? (DragUpdateDetails d) => _updateFromDx(
                                d.localPosition.dx,
                                width,
                              )
                          : null,
                      onHorizontalDragEnd: widget.enabled
                          ? (DragEndDetails _) {
                              if (_dragging) {
                                setState(() => _dragging = false);
                              }
                            }
                          : null,
                      onHorizontalDragCancel: widget.enabled
                          ? () {
                              if (_dragging) {
                                setState(() => _dragging = false);
                              }
                            }
                          : null,
                      onTapDown: widget.enabled
                          ? (TapDownDetails d) {
                              unawaited(HapticFeedback.selectionClick());
                              _updateFromDx(d.localPosition.dx, width);
                            }
                          : null,
                      child: CustomPaint(
                        painter: _PrecisionFaderTrackPainter(
                          palette: p,
                          normalized: normalized,
                          bipolar: widget.bipolar,
                          zeroNorm: zeroNorm,
                          active: highlightPill,
                          dragging: _dragging,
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
    if (widget.bipolar && raw.abs() < (widget.max - widget.min) * 0.018) {
      _handleValueChanged(0.0);
      return;
    }
    _handleValueChanged(raw);
  }
}

class _PrecisionFaderTrackPainter extends CustomPainter {
  const _PrecisionFaderTrackPainter({
    required this.palette,
    required this.normalized,
    required this.bipolar,
    required this.zeroNorm,
    required this.active,
    required this.dragging,
  });

  final AtelierPalette palette;
  final double normalized;
  final bool bipolar;
  final double zeroNorm;
  final bool active;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    const double pad = 10.0;
    const double trackHeight = 3.5;
    final double midY = size.height * 0.5;
    final double left = pad;
    final double right = size.width - pad;
    final double usable = (right - left).clamp(1.0, size.width);

    // 1. Calibrated engineering tick marks (11 graduations along track)
    final Paint tickPaint = Paint()
      ..color = palette.hairlineStrong.withValues(alpha: 0.7)
      ..strokeWidth = 1.0;
    for (int i = 0; i <= 10; i++) {
      final double tx = left + (usable * i / 10.0);
      final double tickLen = (i == 0 || i == 5 || i == 10) ? 4.5 : 2.5;
      canvas.drawLine(
        Offset(tx, midY - 5.5 - tickLen),
        Offset(tx, midY - 5.5),
        tickPaint,
      );
    }

    // 2. Recessed console rail (#0E1014 + 1px #262A33 border)
    final RRect baseRail = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, midY - trackHeight * 0.5, usable, trackHeight),
      const Radius.circular(2),
    );
    canvas.drawRRect(baseRail, Paint()..color = palette.recessed);
    canvas.drawRRect(
      baseRail,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = palette.hairline,
    );

    // 3. Prominent zero-center detent tick on bipolar faders
    if (bipolar) {
      final double zeroX = left + usable * zeroNorm;
      canvas.drawLine(
        Offset(zeroX, midY - 8.0),
        Offset(zeroX, midY + 8.0),
        Paint()
          ..color = palette.hairlineStrong
          ..strokeWidth = 1.4,
      );
    }

    // 4. Precision Cyan (#38BDF8) active signal fill
    final double thumbX = left + usable * normalized;
    final double fillStart = bipolar ? (left + usable * zeroNorm) : left;
    final double fillLeft = fillStart < thumbX ? fillStart : thumbX;
    final double fillRight = fillStart > thumbX ? fillStart : thumbX;
    final double fillWidth = (fillRight - fillLeft).clamp(0.0, usable);

    if (fillWidth > 0.5) {
      final RRect activeRail = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          fillLeft,
          midY - trackHeight * 0.5,
          fillWidth,
          trackHeight,
        ),
        const Radius.circular(2),
      );
      canvas.drawRRect(activeRail, Paint()..color = palette.cyan);
    }

    // 5. Machined tactile fader cap (#1A1D23 + cyan hairline indicator)
    final Rect capRect = Rect.fromCenter(
      center: Offset(thumbX, midY),
      width: dragging ? 16 : 14,
      height: dragging ? 20 : 18,
    );
    final RRect capRRect = RRect.fromRectAndRadius(
      capRect,
      const Radius.circular(4.5),
    );
    canvas.drawRRect(capRRect, Paint()..color = palette.tactile);
    canvas.drawRRect(
      capRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = dragging ? 1.5 : 1.2
        ..color = active ? palette.cyan : palette.topEdgeHighlight,
    );

    canvas.drawLine(
      Offset(thumbX, midY - 4.5),
      Offset(thumbX, midY + 4.5),
      Paint()
        ..color = active ? palette.cyanBright : palette.textSecondary
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _PrecisionFaderTrackPainter oldDelegate) {
    return oldDelegate.bipolar != bipolar ||
        oldDelegate.active != active ||
        oldDelegate.dragging != dragging ||
        (oldDelegate.normalized - normalized).abs() > 0.0008;
  }
}
