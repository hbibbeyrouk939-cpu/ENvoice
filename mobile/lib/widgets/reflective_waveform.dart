import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Precision editorial audio waveform for VELVET EDITORIAL & VELVET NOIR.
///
/// Renders crisp studio amplitude bars with an understated floor mirror and
/// calibrated vertical playhead cursor — zero neon blur or shiny gradients.
class ReflectiveWaveform extends StatefulWidget {
  const ReflectiveWaveform({
    required this.peaks,
    required this.progress,
    required this.isRecording,
    required this.isLoaded,
    required this.liveLevel,
    this.onSeekRatio,
    this.height = 100,
    super.key,
  });

  final Float32List peaks;
  final double progress;
  final bool isRecording;
  final bool isLoaded;
  final double liveLevel;
  final ValueChanged<double>? onSeekRatio;
  final double height;

  @override
  State<ReflectiveWaveform> createState() => _ReflectiveWaveformState();
}

class _ReflectiveWaveformState extends State<ReflectiveWaveform> {
  static const int _liveBarCount = 64;
  final List<double> _liveHistory = List<double>.filled(_liveBarCount, 0.06);

  @override
  void didUpdateWidget(covariant ReflectiveWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRecording && !oldWidget.isRecording) {
      for (int i = 0; i < _liveBarCount; i++) {
        _liveHistory[i] = 0.06;
      }
    }
    if (widget.isRecording) {
      _liveHistory
        ..removeAt(0)
        ..add(widget.liveLevel.clamp(0.06, 1.0));
    }
  }

  void _handleScrub(double localX, double maxWidth, {bool haptic = false}) {
    final ValueChanged<double>? cb = widget.onSeekRatio;
    if (!widget.isLoaded || widget.isRecording || cb == null || maxWidth <= 0) {
      return;
    }
    if (haptic) {
      unawaited(HapticFeedback.selectionClick());
    }
    cb((localX / maxWidth).clamp(0.0, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return SizedBox(
      height: widget.height,
      child: LayoutBuilder(
        builder: (BuildContext _, BoxConstraints constraints) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (TapDownDetails d) => _handleScrub(
              d.localPosition.dx,
              constraints.maxWidth,
              haptic: true,
            ),
            onHorizontalDragUpdate: (DragUpdateDetails d) => _handleScrub(
              d.localPosition.dx,
              constraints.maxWidth,
            ),
            child: CustomPaint(
              painter: _EditorialWaveformPainter(
                palette: p,
                peaks: widget.peaks,
                liveHistory: List<double>.unmodifiable(_liveHistory),
                progress: widget.progress.clamp(0.0, 1.0),
                isRecording: widget.isRecording,
                isLoaded: widget.isLoaded,
              ),
              child: const SizedBox.expand(),
            ),
          );
        },
      ),
    );
  }
}

class _EditorialWaveformPainter extends CustomPainter {
  const _EditorialWaveformPainter({
    required this.palette,
    required this.peaks,
    required this.liveHistory,
    required this.progress,
    required this.isRecording,
    required this.isLoaded,
  });

  final AtelierPalette palette;
  final Float32List peaks;
  final List<double> liveHistory;
  final double progress;
  final bool isRecording;
  final bool isLoaded;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 4 || size.height <= 8) {
      return;
    }

    final double horizonY = size.height * 0.70;
    final double maxUpperHeight = horizonY - 8.0;
    final double maxReflectHeight = (size.height - horizonY) - 4.0;

    // 1. Crisp studio horizon baseline
    final Paint horizonPaint = Paint()
      ..strokeWidth = 0.9
      ..color = palette.borderStrong.withValues(alpha: 0.75);
    canvas.drawLine(
      Offset(0, horizonY),
      Offset(size.width, horizonY),
      horizonPaint,
    );

    // 2. Bar data series
    final List<double> bars = _resolveBars();
    final int count = bars.length;
    final double stepX = size.width / count;
    final double barWidth = (stepX * 0.54).clamp(1.8, 3.8);
    const Radius barRadius = Radius.circular(1.5);

    final Color activeColor = isRecording
        ? palette.recordCrimson
        : (palette.isDark ? palette.goldMid : palette.crimsonAccent);
    final Color inactiveColor = palette.isDark
        ? palette.borderStrong.withValues(alpha: 0.85)
        : palette.borderStrong.withValues(alpha: 0.90);

    final Paint activeUpperPaint = Paint()..color = activeColor;
    final Paint inactiveUpperPaint = Paint()..color = inactiveColor;
    final Paint activeReflectPaint = Paint()
      ..color = activeColor.withValues(alpha: palette.isDark ? 0.24 : 0.18);
    final Paint inactiveReflectPaint = Paint()
      ..color = inactiveColor.withValues(alpha: 0.22);

    final int playedCutoff = isRecording
        ? count
        : (isLoaded ? (progress * count).round() : -1);

    for (int i = 0; i < count; i++) {
      final double amp = bars[i].clamp(0.05, 1.0);
      final double upperH = math.max(3.5, amp * maxUpperHeight);
      final double reflH = math.max(2.0, amp * maxReflectHeight * 0.75);
      final double cx = (i + 0.5) * stepX;
      final bool isActive = i <= playedCutoff;

      final RRect upperRect = RRect.fromRectAndCorners(
        Rect.fromLTWH(
          cx - barWidth * 0.5,
          horizonY - upperH - 1.2,
          barWidth,
          upperH,
        ),
        topLeft: barRadius,
        topRight: barRadius,
      );
      canvas.drawRRect(
        upperRect,
        isActive ? activeUpperPaint : inactiveUpperPaint,
      );

      final RRect reflRect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barWidth * 0.5, horizonY + 1.8, barWidth, reflH),
        bottomLeft: barRadius,
        bottomRight: barRadius,
      );
      canvas.drawRRect(
        reflRect,
        isActive ? activeReflectPaint : inactiveReflectPaint,
      );
    }

    // 3. Sharp vertical playhead cursor (zero glow blur)
    if (isLoaded && !isRecording) {
      final double playheadX =
          (progress * size.width).clamp(1.5, size.width - 1.5);

      final Color cursorColor =
          palette.isDark ? palette.goldBright : palette.crimsonAccent;

      final Paint crispLine = Paint()
        ..color = cursorColor
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(playheadX, 5.0),
        Offset(playheadX, horizonY + maxReflectHeight * 0.55),
        crispLine,
      );

      final Rect headRect = Rect.fromCenter(
        center: Offset(playheadX, 5.0),
        width: 7.0,
        height: 4.5,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(headRect, const Radius.circular(1.5)),
        Paint()..color = palette.goldMid,
      );
    }
  }

  List<double> _resolveBars() {
    if (isRecording) {
      return liveHistory;
    }
    if (isLoaded && peaks.isNotEmpty) {
      double maxPeak = 0.0;
      for (final double v in peaks) {
        if (v > maxPeak) {
          maxPeak = v;
        }
      }
      final double gain = maxPeak > 0.05 ? math.min(2.2, 0.94 / maxPeak) : 1.0;
      return List<double>.generate(
        peaks.length,
        (int i) => (peaks[i] * gain).clamp(0.06, 1.0),
        growable: false,
      );
    }

    const int idleCount = 48;
    return List<double>.generate(idleCount, (int i) {
      final double norm = (i / (idleCount - 1)) * 2.0 - 1.0;
      final double bell = math.exp(-norm * norm * 3.8);
      final double ripple = 0.72 + 0.28 * math.cos(i * 1.15).abs();
      return (0.08 + 0.34 * bell * ripple).clamp(0.06, 0.45);
    }, growable: false);
  }

  @override
  bool shouldRepaint(covariant _EditorialWaveformPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.isRecording != isRecording ||
        oldDelegate.isLoaded != isLoaded ||
        oldDelegate.peaks != peaks ||
        (oldDelegate.progress - progress).abs() > 0.0005 ||
        isRecording;
  }
}
