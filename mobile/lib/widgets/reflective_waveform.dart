import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Dual-layer Liquid Gold studio waveform with glossy horizon reflection,
/// derived from the Atelier Voice branding emblem:
///   - Live recording mode: maintains a smooth 64-bar scrolling amplitude trail.
///   - Loaded track mode: renders extracted Float32 peaks with Liquid Gold
///     played bars, glowing vertical playhead, lower reflection fade, and
///     tap + horizontal-drag scrubbing.
///   - Idle mode: subtle symmetrical studio bars resting on the gold horizon.
class ReflectiveWaveform extends StatefulWidget {
  const ReflectiveWaveform({
    required this.peaks,
    required this.progress,
    required this.isRecording,
    required this.isLoaded,
    required this.liveLevel,
    this.onSeekRatio,
    this.height = 104,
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
              painter: _ReflectiveWaveformPainter(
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

class _ReflectiveWaveformPainter extends CustomPainter {
  const _ReflectiveWaveformPainter({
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

    // Horizon separates upper primary bars (68%) from lower studio floor reflection (32%)
    final double horizonY = size.height * 0.68;
    final double maxUpperHeight = horizonY - 8.0;
    final double maxReflectHeight = (size.height - horizonY) - 4.0;

    // 1. Subtle golden studio horizon shimmer line
    final Paint horizonPaint = Paint()
      ..strokeWidth = 0.9
      ..shader = LinearGradient(
        colors: <Color>[
          Colors.transparent,
          palette.goldMid.withValues(alpha: palette.isDark ? 0.35 : 0.24),
          palette.goldBright.withValues(alpha: palette.isDark ? 0.52 : 0.34),
          palette.goldMid.withValues(alpha: palette.isDark ? 0.35 : 0.24),
          Colors.transparent,
        ],
      ).createShader(Rect.fromLTWH(0, horizonY - 1, size.width, 2));
    canvas.drawLine(
      Offset(0, horizonY),
      Offset(size.width, horizonY),
      horizonPaint,
    );

    // 2. Choose active bar series: Live Recording -> Loaded Peaks -> Idle Ambient
    final List<double> bars = _resolveBars();
    final int count = bars.length;
    final double stepX = size.width / count;
    final double barWidth = (stepX * 0.56).clamp(2.0, 4.4);
    final Radius barRadius = Radius.circular(barWidth * 0.5);

    final Shader activeUpperShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: isRecording
          ? <Color>[
              palette.goldBright,
              palette.goldMid,
              palette.recordCrimson,
            ]
          : <Color>[
              palette.goldBright,
              palette.goldMid,
              palette.goldDeep,
            ],
    ).createShader(Rect.fromLTWH(0, 6, size.width, maxUpperHeight));

    final Paint activeUpperPaint = Paint()..shader = activeUpperShader;
    final Paint inactiveUpperPaint = Paint()
      ..color = palette.goldMid.withValues(alpha: palette.isDark ? 0.23 : 0.20);

    final Shader activeReflectShader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: <Color>[
        (isRecording ? palette.recordCrimson : palette.goldMid)
            .withValues(alpha: palette.isDark ? 0.34 : 0.22),
        Colors.transparent,
      ],
    ).createShader(
      Rect.fromLTWH(0, horizonY + 1.5, size.width, maxReflectHeight),
    );
    final Paint activeReflectPaint = Paint()..shader = activeReflectShader;

    final Paint inactiveReflectPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          palette.goldDeep.withValues(alpha: palette.isDark ? 0.11 : 0.08),
          Colors.transparent,
        ],
      ).createShader(
        Rect.fromLTWH(0, horizonY + 1.5, size.width, maxReflectHeight),
      );

    final int playedCutoff = isRecording
        ? count
        : (isLoaded ? (progress * count).round() : -1);

    for (int i = 0; i < count; i++) {
      final double amp = bars[i].clamp(0.05, 1.0);
      final double upperH = math.max(4.0, amp * maxUpperHeight);
      final double reflH = math.max(2.5, amp * maxReflectHeight * 0.85);
      final double cx = (i + 0.5) * stepX;
      final bool isActive = i <= playedCutoff;

      // Primary upper studio bar rising from the golden horizon
      final RRect upperRect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barWidth * 0.5, horizonY - upperH - 1.5, barWidth, upperH),
        topLeft: barRadius,
        topRight: barRadius,
        bottomLeft: const Radius.circular(1.0),
        bottomRight: const Radius.circular(1.0),
      );
      canvas.drawRRect(
        upperRect,
        isActive ? activeUpperPaint : inactiveUpperPaint,
      );

      // Soft mirrored floor reflection below the horizon
      final RRect reflRect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barWidth * 0.5, horizonY + 2.0, barWidth, reflH),
        bottomLeft: barRadius,
        bottomRight: barRadius,
      );
      canvas.drawRRect(
        reflRect,
        isActive ? activeReflectPaint : inactiveReflectPaint,
      );
    }

    // 3. Glowing vertical golden playhead cursor when a track is loaded
    if (isLoaded && !isRecording) {
      final double playheadX = (progress * size.width).clamp(1.5, size.width - 1.5);

      final Paint glowLine = Paint()
        ..color = palette.goldMid.withValues(alpha: 0.28)
        ..strokeWidth = 6.0;
      canvas.drawLine(
        Offset(playheadX, 4.0),
        Offset(playheadX, horizonY + maxReflectHeight * 0.45),
        glowLine,
      );

      final Paint crispLine = Paint()
        ..color = palette.goldBright
        ..strokeWidth = 1.7
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(playheadX, 4.0),
        Offset(playheadX, horizonY + maxReflectHeight * 0.45),
        crispLine,
      );

      final Paint capPaint = Paint()..color = palette.goldBright;
      canvas.drawCircle(Offset(playheadX, 4.5), 3.0, capPaint);
    }
  }

  List<double> _resolveBars() {
    if (isRecording) {
      return liveHistory;
    }
    if (isLoaded && peaks.isNotEmpty) {
      // Visually normalize quiet takes slightly so waveform stays readable while preserving dynamics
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

    // Calm symmetrical resting silhouette echoing the branding bars
    const int idleCount = 48;
    return List<double>.generate(idleCount, (int i) {
      final double norm = (i / (idleCount - 1)) * 2.0 - 1.0;
      final double bell = math.exp(-norm * norm * 3.8);
      final double ripple = 0.72 + 0.28 * math.cos(i * 1.15).abs();
      return (0.08 + 0.34 * bell * ripple).clamp(0.06, 0.45);
    }, growable: false);
  }

  @override
  bool shouldRepaint(covariant _ReflectiveWaveformPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.isRecording != isRecording ||
        oldDelegate.isLoaded != isLoaded ||
        oldDelegate.peaks != peaks ||
        (oldDelegate.progress - progress).abs() > 0.0005 ||
        isRecording;
  }
}
