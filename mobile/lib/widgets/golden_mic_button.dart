import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Precision Dark Engineering Studio Record Trigger:
///   - Thin metallic outer ring (`#2E3442` hairline + 12 calibrated degree ticks)
///   - Deep red (`#E5484D`) center that morphs smoothly from a circle into a
///     rounded stop square (`BorderRadius.circular(12)`) with live-level pulse.
class GoldenMicButton extends StatefulWidget {
  const GoldenMicButton({
    required this.isRecording,
    required this.onPressed,
    this.liveLevel = 0.0,
    this.size = 76,
    super.key,
  });

  final bool isRecording;
  final VoidCallback? onPressed;
  final double liveLevel;
  final double size;

  @override
  State<GoldenMicButton> createState() => _GoldenMicButtonState();
}

class _GoldenMicButtonState extends State<GoldenMicButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    if (widget.isRecording) {
      unawaited(_pulseController.repeat(reverse: true));
    }
  }

  @override
  void didUpdateWidget(covariant GoldenMicButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRecording && !oldWidget.isRecording) {
      unawaited(_pulseController.repeat(reverse: true));
    } else if (!widget.isRecording && oldWidget.isRecording) {
      _pulseController.stop();
      _pulseController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool enabled = widget.onPressed != null;
    final double clampedLevel = widget.liveLevel.clamp(0.0, 1.0);
    final double outerSize = widget.size;
    final double innerSize =
        widget.isRecording ? outerSize * 0.40 : outerSize * 0.68;
    final double innerRadius = widget.isRecording ? 10.0 : (innerSize * 0.5);

    return Opacity(
      opacity: enabled ? 1.0 : 0.42,
      child: Semantics(
        button: true,
        label: widget.isRecording ? 'Stop recording' : 'Start 48 kHz recording',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: enabled
              ? () {
                  unawaited(HapticFeedback.mediumImpact());
                  widget.onPressed?.call();
                }
              : null,
          child: SizedBox(
            width: outerSize * 1.24,
            height: outerSize * 1.24,
            child: AnimatedBuilder(
              animation: _pulseController,
              builder: (BuildContext _, Widget? coreMorph) {
                final double breath = widget.isRecording
                    ? Curves.easeInOut.transform(_pulseController.value)
                    : 0.0;
                return CustomPaint(
                  painter: _PrecisionRecordRingPainter(
                    palette: p,
                    isRecording: widget.isRecording,
                    liveLevel: clampedLevel,
                    breath: breath,
                  ),
                  child: Center(child: coreMorph),
                );
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 210),
                curve: Curves.easeOutCubic,
                width: innerSize,
                height: innerSize,
                decoration: BoxDecoration(
                  color: p.recordRed,
                  borderRadius: BorderRadius.circular(innerRadius),
                  border: Border.all(
                    color: const Color(0xFFF37B7F).withValues(alpha: 0.65),
                    width: 1.0,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: p.recordRed.withValues(
                        alpha: widget.isRecording ? 0.34 : 0.20,
                      ),
                      blurRadius: widget.isRecording ? 16 : 10,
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

class _PrecisionRecordRingPainter extends CustomPainter {
  const _PrecisionRecordRingPainter({
    required this.palette,
    required this.isRecording,
    required this.liveLevel,
    required this.breath,
  });

  final AtelierPalette palette;
  final bool isRecording;
  final double liveLevel;
  final double breath;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double baseRadius = size.width * 0.40;

    // Recessed dark bezel well
    final Paint wellFill = Paint()..color = palette.panel;
    canvas.drawCircle(center, baseRadius, wellFill);

    // Thin metallic outer ring (#2E3442 idle, #E5484D active tint)
    final Paint bezelStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = isRecording
          ? palette.recordRed.withValues(alpha: 0.72)
          : palette.topEdgeHighlight;
    canvas.drawCircle(center, baseRadius, bezelStroke);

    // 12 precision studio dial ticks
    final Paint tickPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round
      ..color = isRecording
          ? palette.recordRed.withValues(alpha: 0.55)
          : palette.hairlineStrong;
    for (int i = 0; i < 12; i++) {
      final double angle = i * (math.pi / 6.0);
      final double inner = (i % 3 == 0) ? (baseRadius + 3.0) : (baseRadius + 3.8);
      final double outer = (i % 3 == 0) ? (baseRadius + 6.4) : (baseRadius + 5.6);
      canvas.drawLine(
        Offset(
          center.dx + math.cos(angle) * inner,
          center.dy + math.sin(angle) * inner,
        ),
        Offset(
          center.dx + math.cos(angle) * outer,
          center.dy + math.sin(angle) * outer,
        ),
        tickPaint,
      );
    }

    // Subtle live-level excursion pulse ring while actively capturing
    if (isRecording) {
      final double pulseRadius =
          baseRadius + 3.0 + (size.width * 0.065 * liveLevel) + (2.0 * breath);
      final Paint pulsePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = palette.recordRed.withValues(
          alpha: (0.20 + 0.52 * liveLevel + 0.12 * breath).clamp(0.15, 0.85),
        );
      canvas.drawCircle(center, pulseRadius, pulsePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PrecisionRecordRingPainter oldDelegate) {
    return oldDelegate.isRecording != isRecording ||
        (oldDelegate.liveLevel - liveLevel).abs() > 0.01 ||
        (oldDelegate.breath - breath).abs() > 0.015;
  }
}
