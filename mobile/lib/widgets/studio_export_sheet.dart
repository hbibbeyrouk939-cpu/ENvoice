import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../core/video_remux_bridge.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import 'gold_chrome.dart';

/// Opens the Velvet Crimson & Liquid Gold Master Export sheet for WAV & Lossless MP4.
Future<void> showStudioExportSheet(
  BuildContext context, {
  required StudioAudioController controller,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) {
      return StudioExportSheet(controller: controller);
    },
  );
}

enum _ExportTarget { wav, mp4 }

class StudioExportSheet extends StatefulWidget {
  const StudioExportSheet({
    required this.controller,
    super.key,
  });

  final StudioAudioController controller;

  @override
  State<StudioExportSheet> createState() => _StudioExportSheetState();
}

class _StudioExportSheetState extends State<StudioExportSheet> {
  _ExportTarget _target = _ExportTarget.wav;
  AtelierWavFormat _wavFormat = AtelierWavFormat.pcm24;
  int _mp4BitrateKbps = 256;
  bool _includeTail = false;
  bool _forceStereo = false;
  bool _copiedPath = false;

  @override
  void initState() {
    super.initState();
    final bool hasSpace = widget.controller.params.hasSpatialTail;
    _includeTail = hasSpace;
    _forceStereo = hasSpace;
    if (widget.controller.hasSourceVideo) {
      _target = _ExportTarget.mp4;
    }
  }

  Future<void> _runExport() async {
    setState(() {
      _copiedPath = false;
    });
    if (_target == _ExportTarget.mp4 && widget.controller.hasSourceVideo) {
      await widget.controller.exportLosslessMp4(
        audioBitrateKbps: _mp4BitrateKbps,
      );
    } else {
      await widget.controller.exportMasteredWav(
        format: _wavFormat,
        forceStereo: _forceStereo,
        extraTailMs: _includeTail ? 1500 : 0,
      );
    }
    if (mounted) {
      await HapticFeedback.heavyImpact();
    }
  }

  Future<void> _copySavedPath(String path) async {
    await Clipboard.setData(ClipboardData(text: path));
    await HapticFeedback.selectionClick();
    if (!mounted) {
      return;
    }
    setState(() {
      _copiedPath = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (BuildContext context, _) {
        final StudioAudioController ctrl = widget.controller;
        final bool busy = ctrl.isBusy;
        final AtelierExportReport? wavRep = ctrl.lastWavExport;
        final VideoRemuxReport? vidRep = ctrl.lastVideoExport;

        final String? savedPath = _target == _ExportTarget.mp4
            ? vidRep?.outputMp4Path
            : wavRep?.outputPath;

        return Container(
          decoration: BoxDecoration(
            color: pal.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
            border: Border(
              top: BorderSide(color: pal.goldHairlineStrong, width: 1.2),
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: pal.goldHairlineStrong,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _buildHeader(pal, busy),
                const SizedBox(height: 14),
                if (ctrl.hasSourceVideo) ...<Widget>[
                  _buildTargetToggle(pal, busy),
                  const SizedBox(height: 12),
                ],
                if (_target == _ExportTarget.mp4 && ctrl.hasSourceVideo)
                  _buildMp4OptionsCard(pal, busy)
                else
                  _buildWavOptionsCard(pal, busy),
                if (busy) ...<Widget>[
                  const SizedBox(height: 14),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      minHeight: 5,
                      backgroundColor: pal.goldHairline,
                      valueColor: AlwaysStoppedAnimation<Color>(pal.goldBright),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ctrl.busyMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: pal.goldBright,
                    ),
                  ),
                ],
                if (savedPath != null && !busy) ...<Widget>[
                  const SizedBox(height: 14),
                  _buildSuccessCard(
                    pal,
                    savedPath: savedPath,
                    wavRep: _target == _ExportTarget.wav ? wavRep : null,
                    vidRep: _target == _ExportTarget.mp4 ? vidRep : null,
                  ),
                ],
                const SizedBox(height: 16),
                LiquidGoldButton(
                  label: _target == _ExportTarget.mp4 && ctrl.hasSourceVideo
                      ? 'Export Lossless MP4 (${_mp4BitrateKbps}k AAC)'
                      : 'Bounce ${_wavFormat.displayName} WAV',
                  icon: _target == _ExportTarget.mp4 && ctrl.hasSourceVideo
                      ? Icons.movie_creation_outlined
                      : Icons.download_rounded,
                  onPressed: busy || !ctrl.isLoaded || ctrl.isRecording
                      ? null
                      : () {
                          unawaited(_runExport());
                        },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(AtelierPalette pal, bool busy) {
    return Row(
      children: <Widget>[
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: pal.liquidGoldGradient,
          ),
          child: Icon(
            Icons.ios_share_rounded,
            size: 20,
            color: pal.onGoldInk,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '100% LIVE DSP PARITY • >50× BOUNCE',
                style: AtelierTypography.sectionKicker(pal),
              ),
              const SizedBox(height: 2),
              Text(
                'Export ENvoice Master',
                style: AtelierTypography.cardTitle(pal),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          icon: Icon(Icons.close_rounded, color: pal.textSecondary),
        ),
      ],
    );
  }

  Widget _buildTargetToggle(AtelierPalette pal, bool busy) {
    return Row(
      children: <Widget>[
        Expanded(
          child: GoldPillChip(
            label: 'Lossless MP4 Video',
            icon: Icons.movie_creation_outlined,
            selected: _target == _ExportTarget.mp4,
            onTap: () {
              if (!busy) {
                setState(() => _target = _ExportTarget.mp4);
              }
            },
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: GoldPillChip(
            label: '48 kHz Audio WAV',
            icon: Icons.graphic_eq_rounded,
            selected: _target == _ExportTarget.wav,
            onTap: () {
              if (!busy) {
                setState(() => _target = _ExportTarget.wav);
              }
            },
          ),
        ),
      ],
    );
  }

  Widget _buildWavOptionsCard(AtelierPalette pal, bool busy) {
    return VelvetCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'WAV Bit Depth (48 kHz)',
            style: AtelierTypography.cardTitle(pal),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final AtelierWavFormat fmt in <AtelierWavFormat>[
                AtelierWavFormat.pcm24,
                AtelierWavFormat.float32,
                AtelierWavFormat.pcm16,
              ])
                GoldPillChip(
                  label: fmt.displayName,
                  selected: _wavFormat == fmt,
                  onTap: () {
                    if (!busy) {
                      setState(() => _wavFormat = fmt);
                    }
                  },
                ),
            ],
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: pal.goldHairline),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Stereo Spatial Master',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: pal.textPrimary,
              ),
            ),
            subtitle: Text(
              'Recommended when Dattorro Reverb or Ping-Pong Echo is active',
              style: TextStyle(fontSize: 10.5, color: pal.textMuted),
            ),
            value: _forceStereo,
            onChanged: busy
                ? null
                : (bool v) {
                    unawaited(HapticFeedback.selectionClick());
                    setState(() => _forceStereo = v);
                  },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              'Reverb & Echo Tail Ring-Out (+1.5 s)',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: pal.textPrimary,
              ),
            ),
            subtitle: Text(
              'Lets reverb and ducking echo decay cleanly after final word',
              style: TextStyle(fontSize: 10.5, color: pal.textMuted),
            ),
            value: _includeTail,
            onChanged: busy
                ? null
                : (bool v) {
                    unawaited(HapticFeedback.selectionClick());
                    setState(() => _includeTail = v);
                  },
          ),
        ],
      ),
    );
  }

  Widget _buildMp4OptionsCard(AtelierPalette pal, bool busy) {
    final MediaProbeInfo? info = widget.controller.sourceMediaInfo;
    final String videoDesc = info != null
        ? '${info.width}×${info.height} • ${info.videoMime ?? 'video'} • '
            '${info.isHdr ? 'HDR Preserved' : '0% Re-Encode'}'
        : 'Original H.264/HEVC/AV1 video copied byte-for-byte';

    return VelvetCard(
      padding: const EdgeInsets.all(14),
      highlighted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Lossless Video Stream-Copy',
            style: AtelierTypography.cardTitle(pal),
          ),
          const SizedBox(height: 4),
          Text(
            videoDesc,
            style: TextStyle(fontSize: 11.5, color: pal.goldBright),
          ),
          const SizedBox(height: 12),
          Text(
            'Mastered Audio Track (48 kHz AAC-LC)',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: pal.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final int kbps in const <int>[192, 256, 320])
                GoldPillChip(
                  label: '$kbps kbps',
                  selected: _mp4BitrateKbps == kbps,
                  onTap: () {
                    if (!busy) {
                      setState(() => _mp4BitrateKbps = kbps);
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessCard(
    AtelierPalette pal, {
    required String savedPath,
    AtelierExportReport? wavRep,
    VideoRemuxReport? vidRep,
  }) {
    final String stats = wavRep != null
        ? '${wavRep.realtimeSpeedX.toStringAsFixed(1)}× speed • '
            'Peak ${wavRep.outputPeakDbfs.toStringAsFixed(2)} dBFS • '
            'LUFS ${wavRep.momentaryLufs.toStringAsFixed(1)}'
        : (vidRep != null
            ? '${vidRep.videoMime} stream-copied • '
                '${vidRep.audioCodec} ${vidRep.audioBitrateKbps} kbps • '
                '${vidRep.elapsedMs.toStringAsFixed(0)} ms'
            : 'Saved cleanly');

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: pal.safeEmerald.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: pal.safeEmerald.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.verified_rounded, color: pal.safeEmerald, size: 18),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  stats,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: pal.safeEmerald,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: () {
                  unawaited(_copySavedPath(savedPath));
                },
                style: TextButton.styleFrom(
                  foregroundColor: pal.goldBright,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(
                  _copiedPath ? Icons.check_rounded : Icons.copy_rounded,
                  size: 14,
                ),
                label: Text(
                  _copiedPath ? 'Copied' : 'Copy Path',
                  style: const TextStyle(fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            savedPath,
            style: TextStyle(
              fontSize: 11,
              color: pal.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
