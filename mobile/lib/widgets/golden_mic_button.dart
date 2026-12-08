import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/atelier_theme.dart';

/// Hero circular studio microphone trigger inspired directly by the
/// Atelier Voice branding emblem:
///   - Thin luminous Liquid Gold breathing halo ring.
///   - Optional symmetrical golden equalizer bars flanking the mic orb.
///   - Real-time acoustic expansion driven by live Oboe 48 kHz `liveLevel` (0..1).
///   - Smooth morph between Liquid Gold Mic (idle) and Crimson Stop (recording).
class GoldenMicButton extends StatefulWidget {
  const GoldenMicButton({
    required this.isRecording,
    required this.onPressed,
    this.liveLevel = 0.0,
    this.size = 104,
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
  late final AnimationController _breathController;

  @override
  void initState() {
    super.initState();
    _breathController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    unawaited(_breathController.repeat(reverse: true));
  }

  @override
  void dispose() {
    _breathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool enabled = widget.onPressed != null;
    final double clampedLevel = widget.liveLevel.clamp(0.0, 1.0);

    return AnimatedBuilder(
      animation: _breathController,
      builder: (BuildContext _, Widget? child) {
        final double breath = Curves.easeInOut.transform(_breathController.value);
        final double ringDiameter = widget.size * 1.38;

        final Widget orbStack = SizedBox(
          width: ringDiameter,
          height: ringDiameter,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              CustomPaint(
                size: Size.square(ringDiameter),
                painter: _GoldenHaloRingPainter(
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
          return orbStack;
        }

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _SymmetricalLogoBars(
              palette: p,
              mirrored: true,
              breath: breath,
              isRecording: widget.isRecording,
              liveLevel: clampedLevel,
              maxHeight: widget.size * 0.56,
            ),
            const SizedBox(width: 8),
            orbStack,
            const SizedBox(width: 8),
            _SymmetricalLogoBars(
              palette: p,
              mirrored: false,
              breath: breath,
              isRecording: widget.isRecording,
              liveLevel: clampedLevel,
              maxHeight: widget.size * 0.56,
            ),
          ],
        );
      },
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: GestureDetector(
          onTap: enabled
              ? () {
                  unawaited(HapticFeedback.mediumImpact());
                  widget.onPressed?.call();
                }
              : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: widget.size,
            height: widget.size,
            padding: const EdgeInsets.all(2.2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: widget.isRecording
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[
                        p.goldBright,
                        p.recordCrimson,
                        p.crimsonAccent,
                      ],
                    )
                  : p.liquidGoldGradient,
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: (widget.isRecording ? p.recordCrimson : p.goldMid)
                      .withValues(
                    alpha: p.isDark
                        ? (widget.isRecording ? 0.46 : 0.28)
                        : (widget.isRecording ? 0.30 : 0.20),
                  ),
                  blurRadius: widget.isRecording ? 24 : 16,
                  spreadRadius: widget.isRecording ? 2 : 0,
                ),
              ],
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: const Alignment(-0.25, -0.30),
                  radius: 0.95,
                  colors: widget.isRecording
                      ? <Color>[p.recordCrimson, const Color(0xFF7D0D1B)]
                      : (p.isDark
                          ? <Color>[p.stageHaloTop, p.surface]
                          : <Color>[p.crimsonAccent, const Color(0xFF450812)]),
                ),
              ),
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: widget.isRecording
                      ? Container(
                          key: const ValueKey<String>('stop_square'),
                          width: widget.size * 0.28,
                          height: widget.size * 0.28,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFFFF),
                            borderRadius: BorderRadius.circular(
                              widget.size * 0.07,
                            ),
                            boxShadow: const <BoxShadow>[
                              BoxShadow(
                                color: Color(0x55FFFFFF),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        )
                      : ShaderMask(
                          key: const ValueKey<String>('mic_icon'),
                          shaderCallback: (Rect bounds) =>
                              p.liquidGoldGradient.createShader(bounds),
                          blendMode: BlendMode.srcIn,
                          child: Icon(
                            Icons.mic_rounded,
                            size: widget.size * 0.44,
                            color: const Color(0xFFFFFFFF),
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

class _GoldenHaloRingPainter extends CustomPainter {
  const _GoldenHaloRingPainter({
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
    final double baseRadius = size.width * 0.41;

    // Outer reactive acoustic wave ring when recording
    if (isRecording) {
      final double pulseRadius =
          baseRadius + size.width * (0.04 + 0.08 * liveLevel + 0.02 * breath);
      final Paint ripplePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = palette.recordCrimson.withValues(
          alpha: (0.28 + 0.45 * liveLevel).clamp(0.0, 0.8),
        );
      canvas.drawCircle(center, pulseRadius, ripplePaint);
    }

    // Signature thin luminous Liquid Gold ring (mirrors the logo's halo)
    final double ringRadius =
        baseRadius + size.width * (0.018 * breath + (isRecording ? 0.03 * liveLevel : 0.0));
    final Rect ringRect = Rect.fromCircle(center: center, radius: ringRadius);
    final Paint ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isRecording ? 1.8 : 1.35
      ..shader = SweepGradient(
        startAngle: -math.pi * 0.75,
        endAngle: math.pi * 1.25,
        colors: <Color>[
          palette.goldDeep.withValues(alpha: 0.16),
          palette.goldBright.withValues(
            alpha: isRecording ? 0.92 : (0.58 + 0.25 * breath),
          ),
          palette.goldMid.withValues(alpha: 0.48),
          palette.goldDeep.withValues(alpha: 0.16),
        ],
        stops: const <double>[0.0, 0.32, 0.68, 1.0],
      ).createShader(ringRect);

    canvas.drawCircle(center, ringRadius, ringPaint);
  }

  @override
  bool shouldRepaint(covariant _GoldenHaloRingPainter oldDelegate) {
    return oldDelegate.palette != palette ||
        oldDelegate.isRecording != isRecording ||
        (oldDelegate.breath - breath).abs() > 0.005 ||
        (oldDelegate.liveLevel - liveLevel).abs() > 0.005;
  }
}

/// Five symmetrical rounded Liquid Gold equalizer bars echoing the emblem's
/// left and right acoustic wings.
class _SymmetricalLogoBars extends StatelessWidget {
  const _SymmetricalLogoBars({
    required this.palette,
    required this.mirrored,
    required this.breath,
    required this.isRecording,
    required this.liveLevel,
    required this.maxHeight,
  });

  static const List<double> _baseProfile = <double>[
    0.26,
    0.48,
    0.96,
    0.66,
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
              padding: const EdgeInsets.symmetric(horizontal: 2.6),
              child: _buildBar(i, profile[i]),
            ),
        ],
      ),
    );
  }

  Widget _buildBar(int index, double weight) {
    final double phase = math.sin((breath * math.pi) + index * 0.7).abs();
    final double factor = isRecording
        ? (0.28 + 0.72 * (liveLevel * 0.82 + phase * 0.18))
        : (0.44 + 0.14 * phase);
    final double barHeight =
        (maxHeight * weight * factor).clamp(8.0, maxHeight);

    return Container(
      width: 4.2,
      height: barHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            palette.goldBright,
            palette.goldMid,
            palette.goldDeep,
          ],
        ),
      ),
    );
  }
}
