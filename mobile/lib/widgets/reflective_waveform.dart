import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Precision Dark Engineering Studio Waveform:
///   - Symmetric bipolar studio bars in Precision Cyan (`#38BDF8`) or Record Red (`#E5484D`)
///   - Calibrated horizontal dB graticule hairlines (`#262A33`)
///   - Zero-blur sharp playhead cursor for 60Hz jitter-free rendering on Galaxy A13.
class ReflectiveWaveform extends StatefulWidget {
  const ReflectiveWaveform({
    required this.peaks,
    required this.progress,
    required this.isRecording,
    required this.isLoaded,
    required this.liveLevel,
    this.onSeekRatio,
    this.height = 110,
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
  static const int _liveBarCount = 72;
  final List<double> _liveHistory = List<double>.filled(_liveBarCount, 0.04);

  @override
  void didUpdateWidget(covariant ReflectiveWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isRecording && !oldWidget.isRecording) {
      for (int i = 0; i < _liveBarCount; i++) {
        _liveHistory[i] = 0.04;
      }
    }
    if (widget.isRecording) {
      _liveHistory
        ..removeAt(0)
        ..add(widget.liveLevel.clamp(0.04, 1.0));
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
              painter: _StudioOscilloscopePainter(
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

class _StudioOscilloscopePainter extends CustomPainter {
  const _StudioOscilloscopePainter({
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

    final double midY = size.height * 0.5;
    final double maxHalfH = (size.height * 0.5) - 6.0;

    // 1. Calibrated dB reference graticule lines (-6 dB & 0 center axis)
    final Paint gridPaint = Paint()
      ..strokeWidth = 0.8
      ..color = palette.hairline.withValues(alpha: 0.65);
    canvas.drawLine(Offset(0, midY), Offset(size.width, midY), gridPaint);
    final double db6Offset = maxHalfH * 0.5;
    final Paint subGridPaint = Paint()
      ..strokeWidth = 0.6
      ..color = palette.hairline.withValues(alpha: 0.35);
    canvas.drawLine(
      Offset(0, midY - db6Offset),
      Offset(size.width, midY - db6Offset),
      subGridPaint,
    );
    canvas.drawLine(
      Offset(0, midY + db6Offset),
      Offset(size.width, midY + db6Offset),
      subGridPaint,
    );

    // 2. Symmetric bipolar amplitude bars
    final List<double> bars = _resolveBars();
    final int count = bars.length;
    final double stepX = size.width / count;
    final double barWidth = (stepX * 0.52).clamp(1.6, 3.2);
    const Radius barRadius = Radius.circular(1.2);

    final Color activeColor = isRecording ? palette.recordRed : palette.cyan;
    final Color unplayedColor = palette.hairlineStrong.withValues(alpha: 0.78);
    final Color idleColor = palette.hairline;

    final Paint activePaint = Paint()..color = activeColor;
    final Paint clipPaint = Paint()..color = palette.recordRed;
    final Paint unplayedPaint = Paint()
      ..color = isLoaded ? unplayedColor : idleColor;

    final int playedCutoff = isRecording
        ? count
        : (isLoaded ? (progress * count).round() : -1);

    for (int i = 0; i < count; i++) {
      final double amp = bars[i].clamp(0.03, 1.0);
      final double halfH = math.max(2.0, amp * maxHalfH);
      final double cx = (i + 0.5) * stepX;
      final bool isPlayed = i <= playedCutoff;
      final bool isHot = amp > 0.92;

      final RRect barRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, midY),
          width: barWidth,
          height: halfH * 2.0,
        ),
        barRadius,
      );

      final Paint p = isPlayed
          ? (isHot ? clipPaint : activePaint)
          : unplayedPaint;
      canvas.drawRRect(barRect, p);
    }

    // 3. Sharp Precision Cyan playhead cursor
    if (isLoaded && !isRecording) {
      final double playheadX =
          (progress * size.width).clamp(1.5, size.width - 1.5);

      final Paint cursorPaint = Paint()
        ..color = palette.cyanBright
        ..strokeWidth = 1.5;
      canvas.drawLine(
        Offset(playheadX, 2.0),
        Offset(playheadX, size.height - 2.0),
        cursorPaint,
      );

      final RRect cap = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(playheadX, 3.5),
          width: 7.0,
          height: 4.0,
        ),
        const Radius.circular(1.5),
      );
      canvas.drawRRect(cap, Paint()..color = palette.cyan);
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
      final double gain = maxPeak > 0.05 ? math.min(2.0, 0.92 / maxPeak) : 1.0;
      return List<double>.generate(
        peaks.length,
        (int i) => (peaks[i] * gain).clamp(0.04, 1.0),
        growable: false,
      );
    }

    const int idleCount = 64;
    return List<double>.filled(idleCount, 0.045, growable: false);
  }

  @override
  bool shouldRepaint(covariant _StudioOscilloscopePainter oldDelegate) {
    return oldDelegate.isRecording != isRecording ||
        oldDelegate.isLoaded != isLoaded ||
        oldDelegate.peaks != peaks ||
        (oldDelegate.progress - progress).abs() > 0.0005 ||
        isRecording;
  }
}
