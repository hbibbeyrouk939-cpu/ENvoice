import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import '../theme/editorial_assets.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';
import 'golden_mic_button.dart';
import 'reflective_waveform.dart';

/// Primary Vocal Recording & Auditioning Stage (Screen 1).
///
/// Designed in the VELVET EDITORIAL / VELVET NOIR language:
///   - Atmospheric studio condenser header card framing the recording stage.
///   - Distinctive matte oxblood & champagne brass microphone centerpiece.
///   - Strict 30 Hz telemetry isolation (`RepaintBoundary` + `ValueListenableBuilder`)
///     and fixed-height meter bar so scrolling never jitters during playback.
class AcousticStagePanel extends StatelessWidget {
  const AcousticStagePanel({
    required this.controller,
    super.key,
  });

  final StudioAudioController controller;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final AtelierDspParameters params = controller.params;
    final bool isRecording = controller.isRecording;
    final bool isLoaded = controller.isLoaded;
    final bool showHeroMic = isRecording || !isLoaded;

    return RepaintBoundary(
      child: Container(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(AtelierRadius.stage),
          border: Border.all(
            color: isRecording
                ? p.recordCrimson.withValues(alpha: 0.80)
                : p.borderStrong,
            width: isRecording ? 1.4 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _buildStagePhotoHeader(p, params, isRecording, isLoaded),
            VelvetStageBackdrop(
              glowIntensity:
                  isRecording ? 0.60 : (controller.isPlaying ? 0.35 : 0.0),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (showHeroMic)
                      _buildCaptureHero(p)
                    else
                      _buildLoadedPlaybackStage(p),
                    if (controller.isBusy) ...<Widget>[
                      const SizedBox(height: 12),
                      _buildBusyStrip(p),
                    ],
                    const SizedBox(height: 14),
                    _buildFixedHeightMeterStrip(p),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Compact editorial photographic header showing the vocal condenser booth
  /// alongside live status, track title, and instant DRY / WET A/B switch.
  Widget _buildStagePhotoHeader(
    AtelierPalette p,
    AtelierDspParameters params,
    bool isRecording,
    bool isLoaded,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: p.isDark ? const Color(0xFF1F1A1A) : p.surfaceElevated,
        border: Border(
          bottom: BorderSide(color: p.borderSubtle),
        ),
      ),
      child: Row(
        children: <Widget>[
          EditorialFeatureThumbnail(
            asset: EditorialAsset.stageCondenser,
            width: 54,
            height: 44,
            radius: 8,
            active: isRecording || controller.isPlaying,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _buildHeaderMeta(p, isRecording, isLoaded),
          ),
          if (isLoaded && !isRecording) ...<Widget>[
            const SizedBox(width: 8),
            _AbBypassToggle(
              bypassed: params.bypassAll,
              onToggle: controller.toggleBypassAB,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHeaderMeta(
    AtelierPalette p,
    bool isRecording,
    bool isLoaded,
  ) {
    if (isRecording) {
      return ValueListenableBuilder<AtelierRecordStatusSnapshot>(
        valueListenable: controller.liveRecordNotifier,
        builder: (
          BuildContext _,
          AtelierRecordStatusSnapshot rs,
          Widget? _,
        ) {
          return SizedBox(
            height: 44,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: p.recordCrimson,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        'Recording · ${rs.presetLabel.toLowerCase()}',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: p.recordCrimson,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  _fmtPreciseTime(rs.durationSec),
                  maxLines: 1,
                  softWrap: false,
                  style: AtelierTypography.meterValue(p, size: 18),
                ),
              ],
            ),
          );
        },
      );
    }

    final String statusLabel = isLoaded
        ? (controller.hasSourceVideo
            ? 'MP4 lossless linked'
            : '48 kHz studio track')
        : '48 kHz Float32 capture';
    final String title = controller.activeLabel ?? 'Vocal Recording Stage';
    final Color dotColor = controller.isPlaying
        ? p.safeEmerald
        : (isLoaded ? p.goldMid : p.textMuted);

    return SizedBox(
      height: 44,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 6.5,
                height: 6.5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: dotColor,
                ),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  statusLabel,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: p.goldText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            title,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: isLoaded
                ? AtelierTypography.cardTitle(p)
                : AtelierTypography.editorialHeadline(p, size: 15.5),
          ),
        ],
      ),
    );
  }

  Widget _buildCaptureHero(AtelierPalette p) {
    if (controller.isRecording) {
      return RepaintBoundary(
        child: ValueListenableBuilder<AtelierRecordStatusSnapshot>(
          valueListenable: controller.liveRecordNotifier,
          builder: (
            BuildContext _,
            AtelierRecordStatusSnapshot rs,
            Widget? _,
          ) {
            final double liveInputNorm = _dbfsToNorm(rs.inputPeakDbfs);
            return Column(
              children: <Widget>[
                const SizedBox(height: 2),
                GoldenMicButton(
                  isRecording: true,
                  liveLevel: liveInputNorm,
                  onPressed: controller.isBusy
                      ? null
                      : () {
                          unawaited(controller.stopRecording());
                        },
                ),
                const SizedBox(height: 12),
                ReflectiveWaveform(
                  peaks: controller.waveformPeaks,
                  progress: 1.0,
                  isRecording: true,
                  isLoaded: false,
                  liveLevel: liveInputNorm,
                  height: 76,
                ),
              ],
            );
          },
        ),
      );
    }

    return Column(
      children: <Widget>[
        const SizedBox(height: 4),
        GoldenMicButton(
          isRecording: false,
          liveLevel: 0.0,
          onPressed: controller.isBusy
              ? null
              : () {
                  unawaited(controller.startRecording());
                },
        ),
        const SizedBox(height: 10),
        Text(
          'Tap to capture uncompressed 48 kHz Float32 audio',
          textAlign: TextAlign.center,
          style: AtelierTypography.bodyMuted(p, size: 12),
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
            color: p.crimsonAccent,
          ),
          label: const Text('Import Audio or MP4 Video'),
        ),
      ],
    );
  }

  Widget _buildLoadedPlaybackStage(AtelierPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        RepaintBoundary(
          child: ValueListenableBuilder<AtelierPlaybackStatusSnapshot>(
            valueListenable: controller.livePlaybackNotifier,
            builder: (
              BuildContext _,
              AtelierPlaybackStatusSnapshot ps,
              Widget? _,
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
                    height: 102,
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 18,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(
                          _fmtTime(ps.positionSec),
                          maxLines: 1,
                          softWrap: false,
                          style: AtelierTypography.timecode(p),
                        ),
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              '${ps.sampleRate ~/ 1000} kHz · '
                              '${controller.params.bypassAll ? 'Dry reference' : controller.params.stylePreset.displayName}',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: controller.params.bypassAll
                                    ? p.textMuted
                                    : p.goldText,
                              ),
                            ),
                          ),
                        ),
                        Text(
                          _fmtTime(ps.durationSec),
                          maxLines: 1,
                          softWrap: false,
                          style: AtelierTypography.timecode(p),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: <Widget>[
            _TransportControlTile(
              tooltip: 'New 48 kHz Recording',
              icon: Icons.mic_none_rounded,
              accent: p.recordCrimson,
              onPressed: controller.isBusy
                  ? null
                  : () {
                      unawaited(controller.startRecording());
                    },
            ),
            _TransportControlTile(
              tooltip: 'Import Audio or MP4',
              icon: Icons.folder_open_rounded,
              onPressed: controller.isBusy
                  ? null
                  : () {
                      unawaited(controller.pickAndImportMedia());
                    },
            ),
            _PrimaryPlayButton(
              isPlaying: controller.isPlaying,
              onPressed: controller.isBusy
                  ? null
                  : () {
                      unawaited(controller.togglePlayPause());
                    },
            ),
            _TransportControlTile(
              tooltip:
                  controller.playbackStatus.isLooping ? 'Loop On' : 'Loop Off',
              icon: Icons.repeat_rounded,
              selected: controller.playbackStatus.isLooping,
              onPressed: controller.isBusy
                  ? null
                  : () => controller
                      .setLooping(!controller.playbackStatus.isLooping),
            ),
            _TransportControlTile(
              tooltip: 'Stop and Rewind',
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
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            minHeight: 3.5,
            backgroundColor: p.surfacePressed,
            valueColor: AlwaysStoppedAnimation<Color>(p.crimsonAccent),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          controller.busyMessage,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: p.goldText,
          ),
        ),
      ],
    );
  }

  /// Strictly fixed-height (34 dp) single-row meter strip — guarantees zero
  /// layout thrashing or scroll jitter during 30 Hz playback & recording.
  Widget _buildFixedHeightMeterStrip(AtelierPalette p) {
    if (controller.isRecording) {
      return RepaintBoundary(
        child: SizedBox(
          height: 34,
          child: ValueListenableBuilder<AtelierRecordStatusSnapshot>(
            valueListenable: controller.liveRecordNotifier,
            builder: (
              BuildContext _,
              AtelierRecordStatusSnapshot rs,
              Widget? _,
            ) {
              final Color peakDot = rs.inputPeakDbfs > -3.0
                  ? p.recordCrimson
                  : (rs.inputPeakDbfs > -36.0 ? p.safeEmerald : p.goldMid);
              return Row(
                children: <Widget>[
                  Expanded(
                    child: StudioMeterPill(
                      label: 'IN',
                      value: '${rs.inputPeakDbfs.toStringAsFixed(1)} dB',
                      dotColor: peakDot,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: StudioMeterPill(
                      label: 'RMS',
                      value: '${rs.inputRmsDbfs.toStringAsFixed(1)} dB',
                      dotColor: p.goldMid,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: StudioMeterPill(
                      label: 'GUARD',
                      value: rs.fallbackCount == 0
                          ? 'OK'
                          : 'FB×${rs.fallbackCount}',
                      dotColor: rs.fallbackCount == 0
                          ? p.safeEmerald
                          : p.warningAmber,
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      );
    }

    if (!controller.isLoaded) {
      return SizedBox(
        height: 34,
        child: Row(
          children: <Widget>[
            Expanded(
              child: StudioMeterPill(
                label: 'ENGINE',
                value: 'C++20 8-Stage',
                dotColor: p.safeEmerald,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: StudioMeterPill(
                label: 'CEILING',
                value: '-1.0 dBTP',
                dotColor: p.goldMid,
              ),
            ),
          ],
        ),
      );
    }

    return RepaintBoundary(
      child: SizedBox(
        height: 34,
        child: ValueListenableBuilder<AtelierPlaybackStatusSnapshot>(
          valueListenable: controller.livePlaybackNotifier,
          builder: (
            BuildContext _,
            AtelierPlaybackStatusSnapshot ps,
            Widget? _,
          ) {
            final AtelierDspMeterSnapshot m = ps.meters;
            final bool lufsBroadcastOk =
                m.momentaryLufs >= -19.0 && m.momentaryLufs <= -12.0;
            final Color peakDot =
                m.outputPeakDbfs > -1.05 ? p.recordCrimson : p.safeEmerald;
            return Row(
              children: <Widget>[
                Expanded(
                  child: StudioMeterPill(
                    label: 'LUFS',
                    value: m.momentaryLufs <= -100.0
                        ? '--.-'
                        : m.momentaryLufs.toStringAsFixed(1),
                    dotColor: lufsBroadcastOk ? p.safeEmerald : p.goldMid,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: StudioMeterPill(
                    label: 'PEAK',
                    value: m.outputPeakDbfs <= -100.0
                        ? '--.-'
                        : '${m.outputPeakDbfs.toStringAsFixed(1)} dB',
                    dotColor: peakDot,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: StudioMeterPill(
                    label: 'GR',
                    value: '${m.gainReductionDb.toStringAsFixed(1)} dB',
                    dotColor:
                        m.gainReductionDb < -0.5 ? p.goldMid : p.textMuted,
                  ),
                ),
              ],
            );
          },
        ),
      ),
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

/// Crisp segmented A/B toggle for instant Dry vs Wet auditioning.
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
        borderRadius: BorderRadius.circular(AtelierRadius.chip),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onToggle();
        },
        child: Container(
          padding: const EdgeInsets.all(2.5),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(AtelierRadius.chip),
            border: Border.all(color: p.borderStrong),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _segment(p, label: 'Dry', active: bypassed, isWet: false),
              _segment(p, label: 'Wet', active: !bypassed, isWet: true),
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
      duration: const Duration(milliseconds: 140),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: active
            ? (isWet ? p.crimsonAccent : p.surfacePressed)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: active
              ? (isWet ? p.onBurgundy : p.textPrimary)
              : p.textMuted,
        ),
      ),
    );
  }
}

/// Signature matte oxblood primary play/pause control.
class _PrimaryPlayButton extends StatelessWidget {
  const _PrimaryPlayButton({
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
          color: p.crimsonAccent,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: p.goldMid.withValues(alpha: p.isDark ? 0.65 : 0.45),
            width: 1.2,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: enabled
                ? () {
                    unawaited(HapticFeedback.lightImpact());
                    onPressed?.call();
                  }
                : null,
            child: SizedBox(
              width: 60,
              height: 48,
              child: Icon(
                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 30,
                color: p.onBurgundy,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportControlTile extends StatelessWidget {
  const _TransportControlTile({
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
    final Color iconColor = selected
        ? p.onBurgundy
        : (accent ?? p.textPrimary);

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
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
              borderRadius: BorderRadius.circular(AtelierRadius.control),
              color: selected ? p.crimsonAccent : p.surfaceElevated,
              border: Border.all(
                color: selected
                    ? p.crimsonAccent
                    : (accent?.withValues(alpha: 0.45) ?? p.borderSubtle),
              ),
            ),
            child: Icon(
              icon,
              size: 20,
              color: onPressed == null ? p.disabledFg : iconColor,
            ),
          ),
        ),
      ),
    );
  }
}
