import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import 'gold_chrome.dart';
import 'golden_mic_button.dart';
import 'reflective_waveform.dart';

/// Upper Velvet Crimson & Liquid Gold Acoustic Stage for Atelier Voice.
///
/// Combines:
///   - `VelvetStageBackdrop` with real-time reactive glow.
///   - Active take / recording header + instant `DRY (A) / WET (B)` bypass switch.
///   - Hero `GoldenMicButton` with breathing halo ring & logo-inspired side bars
///     when idle or recording, seamlessly morphing into the full
///     `ReflectiveWaveform` scrubbing stage + 5-control transport dock once loaded.
///   - Live tabular-figure meter pills (`LUFS`, `PEAK`, `GR` / `IN`, `RMS`, `GUARD`).
class AcousticStagePanel extends StatelessWidget {
  const AcousticStagePanel({
    required this.controller,
    super.key,
  });

  final StudioAudioController controller;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final AtelierRecordStatusSnapshot rs = controller.recordStatus;
    final AtelierPlaybackStatusSnapshot ps = controller.playbackStatus;
    final AtelierDspParameters params = controller.params;

    final double liveInputNorm = _dbfsToNorm(rs.inputPeakDbfs);
    final double livePlayNorm = _dbfsToNorm(ps.meters.outputPeakDbfs);
    final double stageGlow = controller.isRecording
        ? liveInputNorm
        : (controller.isPlaying ? livePlayNorm * 0.75 : 0.0);

    final bool showHeroMic = controller.isRecording || !controller.isLoaded;

    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: controller.isRecording
                ? p.recordCrimson.withValues(alpha: 0.78)
                : p.goldHairlineStrong,
          ),
        ),
        child: VelvetStageBackdrop(
          glowIntensity: stageGlow,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _buildTopBar(p, rs, params),
                const SizedBox(height: 14),
                if (showHeroMic)
                  _buildCaptureHero(p, rs, liveInputNorm)
                else
                  _buildLoadedPlaybackStage(p, ps),
                if (controller.isBusy) ...<Widget>[
                  const SizedBox(height: 12),
                  _buildBusyStrip(p),
                ],
                const SizedBox(height: 14),
                _buildMeterStrip(p, rs, ps),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(
    AtelierPalette p,
    AtelierRecordStatusSnapshot rs,
    AtelierDspParameters params,
  ) {
    final String kicker = controller.isRecording
        ? 'LIVE CAPTURE • ${rs.presetLabel}'
        : (controller.isLoaded
            ? (controller.hasSourceVideo
                ? 'MP4 LOSSLESS LINKED'
                : '48 kHz STUDIO MASTER')
            : '48 kHz FLOAT32 • ZERO SCO');

    final String title = controller.isRecording
        ? _fmtPreciseTime(rs.durationSec)
        : (controller.activeLabel ?? 'Velvet Acoustic Stage');

    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: controller.isRecording
                          ? p.recordCrimson
                          : (controller.isPlaying
                              ? p.safeEmerald
                              : p.goldMid),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      kicker,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AtelierTypography.sectionKicker(p),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: controller.isRecording
                    ? AtelierTypography.meterValue(p, size: 19)
                    : AtelierTypography.cardTitle(p),
              ),
            ],
          ),
        ),
        if (controller.isLoaded && !controller.isRecording)
          _AbBypassToggle(
            bypassed: params.bypassAll,
            onToggle: controller.toggleBypassAB,
          ),
      ],
    );
  }

  Widget _buildCaptureHero(
    AtelierPalette p,
    AtelierRecordStatusSnapshot rs,
    double liveInputNorm,
  ) {
    return Column(
      children: <Widget>[
        const SizedBox(height: 4),
        GoldenMicButton(
          isRecording: controller.isRecording,
          liveLevel: liveInputNorm,
          onPressed: controller.isBusy
              ? null
              : () {
                  if (controller.isRecording) {
                    unawaited(controller.stopRecording());
                  } else {
                    unawaited(controller.startRecording());
                  }
                },
        ),
        const SizedBox(height: 12),
        if (controller.isRecording)
          ReflectiveWaveform(
            peaks: controller.waveformPeaks,
            progress: 1.0,
            isRecording: true,
            isLoaded: false,
            liveLevel: liveInputNorm,
            height: 78,
          )
        else ...<Widget>[
          Text(
            'Tap the golden mic for raw 48 kHz studio capture',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: p.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: controller.isBusy
                ? null
                : () {
                    unawaited(HapticFeedback.lightImpact());
                    unawaited(controller.pickAndImportMedia());
                  },
            icon: Icon(
              Icons.folder_open_rounded,
              size: 17,
              color: p.goldBright,
            ),
            label: const Text('Import Audio or MP4 Video'),
          ),
        ],
      ],
    );
  }

  Widget _buildLoadedPlaybackStage(
    AtelierPalette p,
    AtelierPlaybackStatusSnapshot ps,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ReflectiveWaveform(
          peaks: controller.waveformPeaks,
          progress: ps.progress,
          isRecording: false,
          isLoaded: true,
          liveLevel: 0.0,
          onSeekRatio: controller.seekToRatio,
          height: 108,
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            Text(
              _fmtTime(ps.positionSec),
              style: AtelierTypography.timecode(p),
            ),
            Text(
              '${ps.sampleRate ~/ 1000} kHz • '
              '${controller.params.bypassAll ? 'DRY SIGNAL' : controller.params.stylePreset.displayName.toUpperCase()}',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: controller.params.bypassAll ? p.textMuted : p.goldMid,
              ),
            ),
            Text(
              _fmtTime(ps.durationSec),
              style: AtelierTypography.timecode(p),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: <Widget>[
            _TransportIconButton(
              tooltip: 'New 48 kHz Recording',
              icon: Icons.mic_rounded,
              accent: p.recordCrimson,
              onPressed: controller.isBusy
                  ? null
                  : () {
                      unawaited(controller.startRecording());
                    },
            ),
            _TransportIconButton(
              tooltip: 'Import Audio / MP4',
              icon: Icons.folder_open_rounded,
              onPressed: controller.isBusy
                  ? null
                  : () {
                      unawaited(controller.pickAndImportMedia());
                    },
            ),
            _PlayPauseGoldOrb(
              isPlaying: controller.isPlaying,
              onPressed: controller.isBusy
                  ? null
                  : () {
                      unawaited(controller.togglePlayPause());
                    },
            ),
            _TransportIconButton(
              tooltip: ps.isLooping ? 'Loop On' : 'Loop Off',
              icon: Icons.repeat_rounded,
              selected: ps.isLooping,
              onPressed: controller.isBusy
                  ? null
                  : () => controller.setLooping(!ps.isLooping),
            ),
            _TransportIconButton(
              tooltip: 'Stop & Rewind',
              icon: Icons.replay_rounded,
              onPressed: controller.isBusy
                  ? null
                  : () {
                      unawaited(controller.stopPlayback());
                    },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBusyStrip(AtelierPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            minHeight: 4,
            backgroundColor: p.goldHairline,
            valueColor: AlwaysStoppedAnimation<Color>(p.goldBright),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          controller.busyMessage,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: p.goldBright,
          ),
        ),
      ],
    );
  }

  Widget _buildMeterStrip(
    AtelierPalette p,
    AtelierRecordStatusSnapshot rs,
    AtelierPlaybackStatusSnapshot ps,
  ) {
    if (controller.isRecording) {
      final Color peakDot = rs.inputPeakDbfs > -3.0
          ? p.recordCrimson
          : (rs.inputPeakDbfs > -36.0 ? p.safeEmerald : p.goldMid);
      return Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.center,
        children: <Widget>[
          StudioMeterPill(
            label: 'IN PEAK',
            value: '${rs.inputPeakDbfs.toStringAsFixed(1)} dB',
            dotColor: peakDot,
          ),
          StudioMeterPill(
            label: 'RMS',
            value: '${rs.inputRmsDbfs.toStringAsFixed(1)} dB',
            dotColor: p.goldMid,
          ),
          StudioMeterPill(
            label: 'GUARD',
            value: rs.fallbackCount == 0 ? 'OK' : 'FB×${rs.fallbackCount}',
            dotColor: rs.fallbackCount == 0 ? p.safeEmerald : p.goldBright,
          ),
        ],
      );
    }

    if (!controller.isLoaded) {
      return Wrap(
        spacing: 8,
        runSpacing: 6,
        alignment: WrapAlignment.center,
        children: <Widget>[
          StudioMeterPill(
            label: 'ENGINE',
            value: 'C++20 8-STAGE',
            dotColor: p.safeEmerald,
          ),
          StudioMeterPill(
            label: 'CEILING',
            value: '-1.0 dBTP',
            dotColor: p.goldMid,
          ),
        ],
      );
    }

    final AtelierDspMeterSnapshot m = ps.meters;
    final bool lufsBroadcastOk =
        m.momentaryLufs >= -19.0 && m.momentaryLufs <= -12.0;
    final Color peakDot = m.outputPeakDbfs > -1.05
        ? p.recordCrimson
        : p.safeEmerald;

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      children: <Widget>[
        StudioMeterPill(
          label: 'LUFS',
          value: m.momentaryLufs <= -100.0
              ? '--.-'
              : m.momentaryLufs.toStringAsFixed(1),
          dotColor: lufsBroadcastOk ? p.safeEmerald : p.goldMid,
        ),
        StudioMeterPill(
          label: 'PEAK',
          value: m.outputPeakDbfs <= -100.0
              ? '--.-'
              : '${m.outputPeakDbfs.toStringAsFixed(1)} dB',
          dotColor: peakDot,
        ),
        StudioMeterPill(
          label: 'GR',
          value: '${m.gainReductionDb.toStringAsFixed(1)} dB',
          dotColor: m.gainReductionDb < -0.5 ? p.goldBright : p.textMuted,
        ),
      ],
    );
  }

  static double _dbfsToNorm(double dbfs) {
    if (!dbfs.isFinite || dbfs <= -60.0) {
      return 0.0;
    }
    return ((dbfs + 60.0) / 60.0).clamp(0.0, 1.0);
  }

  static String _fmtTime(double sec) {
    final int total = sec.isFinite && sec > 0 ? sec.floor() : 0;
    final int m = total ~/ 60;
    final int s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static String _fmtPreciseTime(double sec) {
    final double safe = sec.isFinite && sec > 0 ? sec : 0.0;
    final int totalSec = safe.floor();
    final int m = totalSec ~/ 60;
    final int s = totalSec % 60;
    final int tenths = ((safe - totalSec) * 10.0).floor().clamp(0, 9);
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}.$tenths';
  }
}

/// Tactile segmented A/B toggle for instant DRY vs WET studio auditioning.
class _AbBypassToggle extends StatelessWidget {
  const _AbBypassToggle({
    required this.bypassed,
    required this.onToggle,
  });

  final bool bypassed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onToggle();
        },
        child: Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: p.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: p.goldHairlineStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _segment(p, label: 'DRY', active: bypassed, isWet: false),
              _segment(p, label: 'WET', active: !bypassed, isWet: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _segment(
    AtelierPalette p, {
    required String label,
    required bool active,
    required bool isWet,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        gradient: active && isWet ? p.liquidGoldGradient : null,
        color: active && !isWet ? p.surfacePressed : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
          color: active
              ? (isWet ? p.onGoldInk : p.textPrimary)
              : p.textMuted,
        ),
      ),
    );
  }
}

class _PlayPauseGoldOrb extends StatelessWidget {
  const _PlayPauseGoldOrb({
    required this.isPlaying,
    required this.onPressed,
  });

  final bool isPlaying;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool enabled = onPressed != null;

    return Opacity(
      opacity: enabled ? 1.0 : 0.42,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: p.liquidGoldGradient,
          boxShadow: enabled && p.isDark
              ? <BoxShadow>[
                  BoxShadow(
                    color: p.goldMid.withValues(alpha: 0.35),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: enabled
                ? () {
                    unawaited(HapticFeedback.lightImpact());
                    onPressed?.call();
                  }
                : null,
            child: SizedBox(
              width: 58,
              height: 58,
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 32,
                color: p.onGoldInk,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportIconButton extends StatelessWidget {
  const _TransportIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.selected = false,
    this.accent,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final Color iconColor = accent ??
        (selected ? p.goldBright : p.textPrimary);

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed == null
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  onPressed?.call();
                },
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? p.crimsonAccent : p.surfaceElevated,
              border: Border.all(
                color: selected
                    ? p.goldMid
                    : (accent?.withValues(alpha: 0.45) ?? p.goldHairline),
              ),
            ),
            child: Icon(
              icon,
              size: 20,
              color: onPressed == null
                  ? p.textMuted.withValues(alpha: 0.5)
                  : iconColor,
            ),
          ),
        ),
      ),
    );
  }
}
