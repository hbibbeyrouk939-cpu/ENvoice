import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../core/studio_storage_bridge.dart';
import '../core/video_remux_bridge.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';

/// Opens Screen 9 — ENvoice Master Export sheet for 48 kHz WAV & Lossless MP4
/// with custom SAF folder selection, public MediaStore saving, and native Share.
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
  int _mp4BitrateKbps = 320;
  bool _includeTail = false;
  bool _forceStereo = false;
  bool _copiedPath = false;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    final bool hasSpace = widget.controller.params.hasSpatialTail;
    _includeTail = hasSpace;
    _forceStereo = hasSpace;
    if (widget.controller.hasSourceVideo) {
      _target = _ExportTarget.mp4;
    }
    unawaited(widget.controller.refreshExportDestination());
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

  Future<void> _chooseFolder() async {
    await HapticFeedback.selectionClick();
    await widget.controller.pickCustomExportFolder();
  }

  Future<void> _resetFolder() async {
    await HapticFeedback.selectionClick();
    await widget.controller.resetExportFolderToDefault();
  }

  Future<void> _shareExported(String localPath) async {
    if (_sharing) {
      return;
    }
    setState(() {
      _sharing = true;
    });
    await HapticFeedback.lightImpact();
    await widget.controller.shareFile(
      localPath: localPath,
      chooserTitle: _target == _ExportTarget.mp4
          ? 'Share ENvoice Master Video'
          : 'Share ENvoice Master Audio',
    );
    if (mounted) {
      setState(() {
        _sharing = false;
      });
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
        final SavedPublicFileReport? publicSave = _target == _ExportTarget.mp4
            ? ctrl.lastPublicVideoSave
            : ctrl.lastPublicWavSave;

        final String? localSavedPath = _target == _ExportTarget.mp4
            ? vidRep?.outputMp4Path
            : wavRep?.outputPath;

        return Container(
          decoration: BoxDecoration(
            color: pal.scaffoldBg,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AtelierRadius.sheet),
            ),
            border: Border(
              top: BorderSide(color: pal.borderStrong, width: 1.0),
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: pal.borderStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _buildHeader(pal, busy),
                const SizedBox(height: 14),
                _buildDestinationCard(pal, ctrl.exportDestination, busy),
                const SizedBox(height: 12),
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
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      backgroundColor: pal.surfacePressed,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        pal.crimsonAccent,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ctrl.busyMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: pal.goldText,
                    ),
                  ),
                ],
                if (localSavedPath != null && !busy) ...<Widget>[
                  const SizedBox(height: 14),
                  _buildSuccessCard(
                    pal,
                    localPath: localSavedPath,
                    publicSave: publicSave,
                    wavRep: _target == _ExportTarget.wav ? wavRep : null,
                    vidRep: _target == _ExportTarget.mp4 ? vidRep : null,
                  ),
                ],
                const SizedBox(height: 16),
                LiquidGoldButton(
                  label: _target == _ExportTarget.mp4 && ctrl.hasSourceVideo
                      ? 'Export & Save MP4 (${_mp4BitrateKbps}k AAC)'
                      : 'Bounce & Save ${_wavFormat.displayName} WAV',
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
            color: pal.crimsonAccent,
            borderRadius: BorderRadius.circular(AtelierRadius.control),
            border: Border.all(
              color: pal.goldMid.withValues(alpha: pal.isDark ? 0.55 : 0.35),
            ),
          ),
          child: Icon(
            Icons.ios_share_rounded,
            size: 19,
            color: pal.onBurgundy,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Master Export',
                style: AtelierTypography.editorialHeadline(pal, size: 18),
              ),
              const SizedBox(height: 2),
              Text(
                'Bit-exact 48 kHz DSP parity · saves to device files',
                style: AtelierTypography.bodyMuted(pal, size: 11.5),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Close',
          onPressed: busy ? null : () => Navigator.of(context).pop(),
          icon: Icon(Icons.close_rounded, color: pal.textSecondary),
        ),
      ],
    );
  }

  Widget _buildDestinationCard(
    AtelierPalette pal,
    ExportDestinationInfo dest,
    bool busy,
  ) {
    return VelvetCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      highlighted: dest.isCustomFolder,
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: pal.surfaceElevated,
              borderRadius: BorderRadius.circular(AtelierRadius.chip),
              border: Border.all(color: pal.borderSubtle),
            ),
            child: Icon(
              dest.isCustomFolder
                  ? Icons.folder_special_outlined
                  : Icons.folder_outlined,
              size: 19,
              color: pal.goldText,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  dest.isCustomFolder
                      ? 'Custom save folder'
                      : 'Public save folder',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: pal.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  dest.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          if (dest.isCustomFolder)
            IconButton(
              tooltip: 'Reset to Download/ENvoice',
              onPressed: busy
                  ? null
                  : () {
                      unawaited(_resetFolder());
                    },
              icon: Icon(
                Icons.restart_alt_rounded,
                size: 19,
                color: pal.textSecondary,
              ),
            ),
          OutlinedButton(
            onPressed: busy
                ? null
                : () {
                    unawaited(_chooseFolder());
                  },
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              minimumSize: const Size(0, 36),
            ),
            child: const Text(
              'Choose Folder',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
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
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'WAV Bit Depth (48 kHz)',
                style: AtelierTypography.cardTitle(pal),
              ),
              const EditorialStateBadge(
                label: 'TPDF Dither',
                tone: EditorialBadgeTone.neutral,
              ),
            ],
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
          Divider(height: 1, color: pal.borderSubtle),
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
              style: TextStyle(fontSize: 11, color: pal.textSecondary),
            ),
            value: _forceStereo,
            onChanged: busy
                ? null
                : (bool v) {
                    unawaited(HapticFeedback.selectionClick());
                    setState(() => _forceStereo = v);
                  },
          ),
          Divider(height: 1, color: pal.borderSubtle),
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
              style: TextStyle(fontSize: 11, color: pal.textSecondary),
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
        ? '${info.width}×${info.height} · ${info.videoMime ?? 'video'} · '
            '${info.isHdr ? 'HDR preserved' : '0% re-encode'}'
        : 'Original H.264/HEVC/AV1 video copied byte-for-byte';

    return VelvetCard(
      padding: const EdgeInsets.all(14),
      highlighted: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Lossless Video Stream-Copy',
                  style: AtelierTypography.cardTitle(pal),
                ),
              ),
              const EditorialStateBadge(
                label: 'Passthrough',
                tone: EditorialBadgeTone.success,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            videoDesc,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: pal.goldText,
            ),
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: pal.borderSubtle),
          const SizedBox(height: 12),
          Text(
            'Mastered Audio Track (48 kHz AAC-LC)',
            style: TextStyle(
              fontSize: 12.5,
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
    required String localPath,
    required SavedPublicFileReport? publicSave,
    AtelierExportReport? wavRep,
    VideoRemuxReport? vidRep,
  }) {
    final String stats = wavRep != null
        ? '${wavRep.realtimeSpeedX.toStringAsFixed(1)}× speed · '
            'Peak ${wavRep.outputPeakDbfs.toStringAsFixed(2)} dBFS · '
            'Int. ${wavRep.momentaryLufs.toStringAsFixed(1)} LUFS'
        : (vidRep != null
            ? '${vidRep.videoMime} stream-copied · '
                '${vidRep.audioCodec} ${vidRep.audioBitrateKbps} kbps · '
                '${vidRep.elapsedMs.toStringAsFixed(0)} ms'
            : 'Saved cleanly');

    final String visibleLocation = publicSave != null
        ? 'Saved to device: ${publicSave.displayLocation}'
        : localPath;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: pal.successSoft,
        borderRadius: BorderRadius.circular(AtelierRadius.card),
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
                    fontFeatures: AtelierTypography.tabular,
                    color: pal.safeEmerald,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            visibleLocation,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: pal.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  onPressed: _sharing
                      ? null
                      : () {
                          unawaited(_shareExported(localPath));
                        },
                  icon: const Icon(Icons.share_rounded, size: 16),
                  label: Text(_sharing ? 'Opening...' : 'Share to Apps'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () {
                  unawaited(
                    _copySavedPath(publicSave?.displayLocation ?? localPath),
                  );
                },
                icon: Icon(
                  _copiedPath ? Icons.check_rounded : Icons.copy_rounded,
                  size: 15,
                ),
                label: Text(_copiedPath ? 'Copied' : 'Copy'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
