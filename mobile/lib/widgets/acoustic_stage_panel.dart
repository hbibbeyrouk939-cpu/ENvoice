import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';
import 'golden_mic_button.dart';
import 'reflective_waveform.dart';

/// Tab 1 — CAPTURE (Dark Engineering Studio):
///   - 70% upper canvas dedicated to large tabular timer, crisp real-time 48 kHz
///     oscilloscope waveform, and isolated 30Hz dBFS/RMS/Headroom meter bar.
///   - 30% clean bottom dock with Import (Audio/Video), central morphing Record
///     trigger, and `48 kHz · 32-bit` capture badge.
class AcousticStagePanel extends StatelessWidget {
  const AcousticStagePanel({
    required this.controller,
    this.onNavigateToStudio,
    this.onOpenDiagnostics,
    super.key,
  });

  final StudioAudioController controller;
  final VoidCallback? onNavigateToStudio;
  final VoidCallback? onOpenDiagnostics;

  Future<void> _handleImport() async {
    await HapticFeedback.lightImpact();
    final bool ok = await controller.pickAndImportMedia();
    if (ok) {
      onNavigateToStudio?.call();
    }
  }

  Future<void> _handleRecordToggle() async {
    if (controller.isRecording) {
      await controller.stopRecording();
      if (controller.isLoaded) {
        onNavigateToStudio?.call();
      }
    } else {
      await controller.startRecording();
    }
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool isRecording = controller.isRecording;
    final bool isLoaded = controller.isLoaded;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (controller.lastError != null) ...<Widget>[
            _CaptureErrorStrip(
              message: controller.lastError!,
              onDismiss: controller.clearError,
            ),
            const SizedBox(height: 10),
          ],
          // 70% Upper Acoustic Telemetry & Real-Time Waveform Canvas
          Expanded(
            flex: 7,
            child: RepaintBoundary(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                decoration: BoxDecoration(
                  color: p.panel,
                  borderRadius: BorderRadius.circular(AtelierRadius.stage),
                  border: Border.all(
                    color: isRecording
                        ? p.recordRed.withValues(alpha: 0.75)
                        : p.hairline,
                    width: 1.0,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _buildTopTelemetryBar(p, isRecording, isLoaded),
                    const SizedBox(height: 12),
                    _buildLargeTabularTimer(p, isRecording),
                    const SizedBox(height: 12),
                    Expanded(
                      child: _buildLiveWaveformCanvas(p, isRecording),
                    ),
                    const SizedBox(height: 12),
                    _buildLiveLevelMeterSection(p, isRecording),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // 30% Clean Tactile Capture Bottom Dock
          Expanded(
            flex: 3,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: p.panel,
                borderRadius: BorderRadius.circular(AtelierRadius.stage),
                border: Border.all(color: p.hairline),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  if (controller.isBusy) ...<Widget>[
                    SizedBox(
                      height: 18,
                      child: Text(
                        controller.busyMessage,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.0,
                          fontWeight: FontWeight.w600,
                          color: p.cyan,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    children: <Widget>[
                      // Left: Import Audio / Video squircle button
                      Expanded(
                        child: _DockActionSquircle(
                          icon: Icons.folder_open_rounded,
                          title: 'Import',
                          subtitle: 'Audio / Video',
                          enabled: !controller.isBusy && !isRecording,
                          onTap: () {
                            unawaited(_handleImport());
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Center: Morphing Precision Record Button
                      RepaintBoundary(
                        child: ValueListenableBuilder<
                            AtelierRecordStatusSnapshot>(
                          valueListenable: controller.liveRecordNotifier,
                          builder: (
                            BuildContext _,
                            AtelierRecordStatusSnapshot rs,
                            Widget? _,
                          ) {
                            return GoldenMicButton(
                              size: 74,
                              isRecording: rs.isRecording,
                              liveLevel: _dbfsToNorm(rs.inputPeakDbfs),
                              onPressed: controller.isBusy
                                  ? null
                                  : () {
                                      unawaited(_handleRecordToggle());
                                    },
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Right: 48 kHz · 32-bit hardware badge
                      Expanded(
                        child: _DockSpecBadge(
                          onTap: onOpenDiagnostics,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopTelemetryBar(
    AtelierPalette p,
    bool isRecording,
    bool isLoaded,
  ) {
    return SizedBox(
      height: 28,
      child: Row(
        children: <Widget>[
          ValueListenableBuilder<AtelierRecordStatusSnapshot>(
            valueListenable: controller.liveRecordNotifier,
            builder: (
              BuildContext _,
              AtelierRecordStatusSnapshot rs,
              Widget? _,
            ) {
              final bool rec = rs.isRecording;
              return EditorialStateBadge(
                label: rec ? 'REC · ${rs.presetLabel}' : 'READY · OBOE 48K',
                tone: rec
                    ? EditorialBadgeTone.error
                    : EditorialBadgeTone.active,
                icon: rec
                    ? Icons.fiber_manual_record_rounded
                    : Icons.sensors_rounded,
              );
            },
          ),
          const Spacer(),
          if (isLoaded && !isRecording && onNavigateToStudio != null)
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(AtelierRadius.pill),
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  onNavigateToStudio?.call();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: p.tactile,
                    borderRadius: BorderRadius.circular(AtelierRadius.pill),
                    border: Border.all(color: p.hairlineStrong),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'Open Studio',
                        style: TextStyle(
                          fontSize: 11.0,
                          fontWeight: FontWeight.w700,
                          color: p.cyan,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 13,
                        color: p.cyan,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLargeTabularTimer(AtelierPalette p, bool isRecording) {
    return RepaintBoundary(
      child: SizedBox(
        height: 52,
        child: ValueListenableBuilder<AtelierRecordStatusSnapshot>(
          valueListenable: controller.liveRecordNotifier,
          builder: (
            BuildContext _,
            AtelierRecordStatusSnapshot rs,
            Widget? _,
          ) {
            final double sec = rs.isRecording ? rs.durationSec : 0.0;
            return Center(
              child: Text(
                _fmtPreciseTimer(sec),
                maxLines: 1,
                softWrap: false,
                style: AtelierTypography.heroTimer(
                  p,
                  size: 42,
                  color: rs.isRecording ? p.textPrimary : p.textSecondary,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildLiveWaveformCanvas(AtelierPalette p, bool isRecording) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: p.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: p.hairline),
      ),
      child: ValueListenableBuilder<AtelierRecordStatusSnapshot>(
        valueListenable: controller.liveRecordNotifier,
        builder: (
          BuildContext _,
          AtelierRecordStatusSnapshot rs,
          Widget? _,
        ) {
          return LayoutBuilder(
            builder: (BuildContext _, BoxConstraints constraints) {
              return ReflectiveWaveform(
                peaks: controller.waveformPeaks,
                progress: 1.0,
                isRecording: rs.isRecording,
                isLoaded: false,
                liveLevel: _dbfsToNorm(rs.inputPeakDbfs),
                height: constraints.maxHeight,
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildLiveLevelMeterSection(AtelierPalette p, bool isRecording) {
    return RepaintBoundary(
      child: ValueListenableBuilder<AtelierRecordStatusSnapshot>(
        valueListenable: controller.liveRecordNotifier,
        builder: (
          BuildContext _,
          AtelierRecordStatusSnapshot rs,
          Widget? _,
        ) {
          final bool active = rs.isRecording;
          final double peakDb = active ? rs.inputPeakDbfs : -120.0;
          final double rmsDb = active ? rs.inputRmsDbfs : -120.0;
          final bool clipWarn = active && peakDb > -1.0;
          final double barFill = _dbfsToNorm(peakDb);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Live precision horizontal dBFS bar
              Container(
                height: 8,
                decoration: BoxDecoration(
                  color: p.recessed,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: p.hairline),
                ),
                clipBehavior: Clip.antiAlias,
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: barFill,
                  child: ColoredBox(
                    color: clipWarn ? p.recordRed : p.cyan,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              // Fixed-height 32dp tabular telemetry row (zero scroll/layout jitter)
              SizedBox(
                height: 32,
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: StudioMeterPill(
                        label: 'PEAK',
                        value: peakDb <= -100.0
                            ? '--.- dB'
                            : '${peakDb.toStringAsFixed(1)} dB',
                        dotColor: clipWarn
                            ? p.recordRed
                            : (active ? p.cyan : p.textMuted),
                        alert: clipWarn,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: StudioMeterPill(
                        label: 'RMS',
                        value: rmsDb <= -100.0
                            ? '--.- dB'
                            : '${rmsDb.toStringAsFixed(1)} dB',
                        dotColor: active ? p.safeEmerald : p.textMuted,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: StudioMeterPill(
                        label: 'GUARD',
                        value: rs.fallbackCount == 0
                            ? 'NO-SCO'
                            : 'FB×${rs.fallbackCount}',
                        dotColor: rs.fallbackCount == 0
                            ? p.safeEmerald
                            : p.warningAmber,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  static double _dbfsToNorm(double dbfs) {
    if (!dbfs.isFinite || dbfs <= -60.0) {
      return 0.0;
    }
    return ((dbfs + 60.0) / 60.0).clamp(0.0, 1.0);
  }

  static String _fmtPreciseTimer(double sec) {
    final double safe = sec.isFinite && sec > 0 ? sec : 0.0;
    final int totalSec = safe.floor();
    final int mins = totalSec ~/ 60;
    final int secs = totalSec % 60;
    final int tenths = ((safe - totalSec) * 10.0).floor().clamp(0, 9);
    return '${mins.toString().padLeft(2, '0')}:'
        '${secs.toString().padLeft(2, '0')}.$tenths';
  }
}

class _DockActionSquircle extends StatelessWidget {
  const _DockActionSquircle({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Opacity(
      opacity: enabled ? 1.0 : 0.42,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.tactile,
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          border: Border.all(color: p.hairlineStrong),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(AtelierRadius.control),
            onTap: enabled ? onTap : null,
            child: SizedBox(
              height: 62,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(icon, size: 16, color: p.cyan),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.0,
                        fontWeight: FontWeight.w500,
                        color: p.textSecondary,
                      ),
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

class _DockSpecBadge extends StatelessWidget {
  const _DockSpecBadge({this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: p.hairline),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AtelierRadius.control),
          onTap: onTap == null
              ? null
              : () {
                  unawaited(HapticFeedback.selectionClick());
                  onTap?.call();
                },
          child: SizedBox(
            height: 62,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Text(
                    '48 kHz',
                    maxLines: 1,
                    style: AtelierTypography.meterValue(
                      p,
                      size: 13.0,
                      color: p.cyan,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '32-BIT FLOAT',
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      fontFeatures: AtelierTypography.tabular,
                      color: p.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptureErrorStrip extends StatelessWidget {
  const _CaptureErrorStrip({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: p.dangerSoft,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: p.recordRed.withValues(alpha: 0.6)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 16, color: p.recordRed),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 11.5, color: p.textPrimary),
            ),
          ),
          IconButton(
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 16, color: p.textSecondary),
          ),
        ],
      ),
    );
  }
}
