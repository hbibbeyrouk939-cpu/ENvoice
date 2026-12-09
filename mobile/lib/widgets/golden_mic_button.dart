import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Signature studio microphone trigger for VELVET EDITORIAL & VELVET NOIR.
///
/// Architectural matte oxblood (`#56152B`) medallion framed by a calibrated
/// champagne brass (`#C5A66D`) measurement ring and flanking acoustic bars.
/// Reacts directly to live Oboe 48 kHz input levels without neon glow halos
/// or glossy metallic gradients.
class GoldenMicButton extends StatefulWidget {
  const GoldenMicButton({
    required this.isRecording,
    required this.onPressed,
    this.liveLevel = 0.0,
    this.size = 96,
    this.showSymmetricalBars = true,
    super.key,
  });

  final bool isRecording;
  final VoidCallback? onPressed;
  final double liveLevel;
  final double size;
  final bool showSymmetricalBars;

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
      duration: const Duration(milliseconds: 2200),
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

    return AnimatedBuilder(
      animation: _pulseController,
      builder: (BuildContext _, Widget? child) {
        final double breath = widget.isRecording
            ? Curves.easeInOut.transform(_pulseController.value)
            : 0.0;
        final double ringDiameter = widget.size * 1.32;

        final Widget medallionStack = SizedBox(
          width: ringDiameter,
          height: ringDiameter,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              CustomPaint(
                size: Size.square(ringDiameter),
                painter: _CalibratedMicRingPainter(
                  palette: p,
                  breath: breath,
                  isRecording: widget.isRecording,
                  liveLevel: clampedLevel,
                ),
              ),
              child!,
            ],
          ),
        );

        if (!widget.showSymmetricalBars) {
          return medallionStack;
        }

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _CalibratedLevelBars(
              palette: p,
              mirrored: true,
              breath: breath,
              isRecording: widget.isRecording,
              liveLevel: clampedLevel,
              maxHeight: widget.size * 0.48,
            ),
            const SizedBox(width: 10),
            medallionStack,
            const SizedBox(width: 10),
            _CalibratedLevelBars(
              palette: p,
              mirrored: false,
              breath: breath,
              isRecording: widget.isRecording,
              liveLevel: clampedLevel,
              maxHeight: widget.size * 0.48,
            ),
          ],
        );
      },
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Semantics(
          button: true,
          label: widget.isRecording ? 'Stop recording' : 'Start 48 kHz recording',
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: enabled
                  ? () {
                      unawaited(HapticFeedback.mediumImpact());
                      widget.onPressed?.call();
                    }
                  : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: widget.isRecording ? p.recordCrimson : p.crimsonAccent,
                  border: Border.all(
                    color: widget.isRecording
                        ? p.onBurgundy.withValues(alpha: 0.72)
                        : p.goldMid,
                    width: 1.6,
                  ),
                ),
                child: Center(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    child: widget.isRecording
                        ? Container(
                            key: const ValueKey<String>('stop_square'),
                            width: widget.size * 0.27,
                            height: widget.size * 0.27,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFFFF),
                              borderRadius: BorderRadius.circular(5),
                            ),
                          )
                        : Icon(
                            Icons.mic_none_rounded,
                            key: const ValueKey<String>('mic_icon'),
                            size: widget.size * 0.42,
                            color: p.onBurgundy,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CalibratedMicRingPainter extends CustomPainter {
  const _CalibratedMicRingPainter({
    required this.palette,
    required this.breath,
    required this.isRecording,
    required this.liveLevel,
  });

  final AtelierPalette palette;
  final double breath;
  final bool isRecording;
  final double liveLevel;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double baseRadius = size.width * 0.42;

    // Precision outer hairline ring
    final Paint ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = isRecording
          ? palette.recordCrimson.withValues(alpha: 0.55)
          : palette.goldMid.withValues(alpha: palette.isDark ? 0.42 : 0.65);
    canvas.drawCircle(center, baseRadius, ringPaint);

    // 4 cardinal studio calibration ticks (north, east, south, west)
    final Paint tickPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round
      ..color = isRecording ? palette.recordCrimson : palette.goldMid;
    for (int i = 0; i < 4; i++) {
      final double angle = i * (math.pi * 0.5);
      final Offset p0 = Offset(
        center.dx + math.cos(angle) * (baseRadius - 3.5),
        center.dy + math.sin(angle) * (baseRadius - 3.5),
      );
      final Offset p1 = Offset(
        center.dx + math.cos(angle) * (baseRadius + 3.5),
        center.dy + math.sin(angle) * (baseRadius + 3.5),
      );
      canvas.drawLine(p0, p1, tickPaint);
    }

    // Live input excursion ring strictly while recording
    if (isRecording) {
      final double dynamicRadius =
          baseRadius + size.width * (0.025 + 0.055 * liveLevel + 0.015 * breath);
      final Paint levelRing = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = palette.recordCrimson.withValues(
          alpha: (0.28 + 0.52 * liveLevel).clamp(0.0, 0.85),
        );
      canvas.drawCircle(center, dynamicRadius, levelRing);
    }
  }

  @override
  bool shouldRepaint(covariant _CalibratedMicRingPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.isRecording != isRecording ||
        (oldDelegate.breath - breath).abs() > 0.01 ||
        (oldDelegate.liveLevel - liveLevel).abs() > 0.01;
  }
}

/// Five restrained matte brass level bars flanking the mic medallion.
class _CalibratedLevelBars extends StatelessWidget {
  const _CalibratedLevelBars({
    required this.palette,
    required this.mirrored,
    required this.breath,
    required this.isRecording,
    required this.liveLevel,
    required this.maxHeight,
  });

  static const List<double> _baseProfile = <double>[
    0.26,
    0.50,
    0.92,
    0.64,
    0.34,
  ];

  final AtelierPalette palette;
  final bool mirrored;
  final double breath;
  final bool isRecording;
  final double liveLevel;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final List<double> profile = mirrored
        ? _baseProfile
        : _baseProfile.reversed.toList(growable: false);

    return SizedBox(
      height: maxHeight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < profile.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2.5),
              child: _buildBar(i, profile[i]),
            ),
        ],
      ),
    );
  }

  Widget _buildBar(int index, double weight) {
    final double phase = math.sin((breath * math.pi) + index * 0.65).abs();
    final double factor = isRecording
        ? (0.24 + 0.76 * (liveLevel * 0.85 + phase * 0.15))
        : 0.42;
    final double barHeight =
        (maxHeight * weight * factor).clamp(6.0, maxHeight);

    return Container(
      width: 3.0,
      height: barHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(2),
        color: isRecording
            ? palette.recordCrimson.withValues(alpha: 0.82)
            : palette.goldMid.withValues(alpha: palette.isDark ? 0.65 : 0.78),
      ),
    );
  }
}
