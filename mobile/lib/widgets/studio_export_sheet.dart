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

/// Opens the Dark Engineering Studio Master Export drawer (48 kHz TPDF WAV &
/// Lossless MP4 Video Remux wired to Kotlin `StudioStorageManager`).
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
            color: pal.panel,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AtelierRadius.sheet),
            ),
            border: Border(top: BorderSide(color: pal.hairlineStrong)),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: pal.hairlineStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Icon(Icons.download_rounded, size: 20, color: pal.cyan),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Export Broadcast Master',
                        style:
                            AtelierTypography.editorialHeadline(pal, size: 16),
                      ),
                    ),
                    IconButton(
                      onPressed: busy ? null : () => Navigator.of(context).pop(),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: pal.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _buildDestinationCard(pal, ctrl.exportDestination, busy),
                const SizedBox(height: 10),
                if (ctrl.hasSourceVideo) ...<Widget>[
                  SlidingSegmentedPill(
                    leftLabel: '48 kHz WAV',
                    rightLabel: 'LOSSLESS MP4',
                    isRightSelected: _target == _ExportTarget.mp4,
                    enabled: !busy,
                    onChanged: (bool mp4) {
                      setState(() {
                        _target = mp4 ? _ExportTarget.mp4 : _ExportTarget.wav;
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                if (_target == _ExportTarget.mp4 && ctrl.hasSourceVideo)
                  _buildMp4Options(pal, busy)
                else
                  _buildWavOptions(pal, busy),
                if (busy) ...<Widget>[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      backgroundColor: pal.recessed,
                      valueColor: AlwaysStoppedAnimation<Color>(pal.cyan),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    ctrl.busyMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11.5, color: pal.cyan),
                  ),
                ],
                if (localSavedPath != null && !busy) ...<Widget>[
                  const SizedBox(height: 12),
                  _buildSuccessCard(
                    pal,
                    localPath: localSavedPath,
                    publicSave: publicSave,
                    wavRep: _target == _ExportTarget.wav ? wavRep : null,
                    vidRep: _target == _ExportTarget.mp4 ? vidRep : null,
                  ),
                ],
                const SizedBox(height: 14),
                LiquidGoldButton(
                  label: _target == _ExportTarget.mp4 && ctrl.hasSourceVideo
                      ? 'Export Lossless MP4 (${_mp4BitrateKbps}k AAC)'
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

  Widget _buildDestinationCard(
    AtelierPalette pal,
    ExportDestinationInfo dest,
    bool busy,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: pal.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(
          color: dest.isCustomFolder ? pal.cyan.withValues(alpha: 0.5) : pal.hairline,
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            dest.isCustomFolder
                ? Icons.folder_special_outlined
                : Icons.folder_outlined,
            size: 18,
            color: pal.cyan,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  dest.isCustomFolder ? 'SAF Custom Folder' : 'Device Folder',
                  style: TextStyle(fontSize: 10.0, color: pal.textSecondary),
                ),
                Text(
                  dest.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.0,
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
                size: 18,
                color: pal.textSecondary,
              ),
            ),
          GoldPillChip(
            label: 'Choose Folder',
            selected: false,
            onTap: () {
              if (!busy) {
                unawaited(_chooseFolder());
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildWavOptions(AtelierPalette pal, bool busy) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: pal.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text('48 kHz WAV Bit Depth', style: AtelierTypography.cardTitle(pal)),
              const EditorialStateBadge(
                label: 'TPDF DITHER',
                tone: EditorialBadgeTone.active,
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
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              'Stereo Spatial Bounce',
              style: TextStyle(
                fontSize: 12.0,
                fontWeight: FontWeight.w600,
                color: pal.textPrimary,
              ),
            ),
            value: _forceStereo,
            onChanged: busy ? null : (bool v) => setState(() => _forceStereo = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              'Spatial Tail Ring-Out (+1.5 s)',
              style: TextStyle(
                fontSize: 12.0,
                fontWeight: FontWeight.w600,
                color: pal.textPrimary,
              ),
            ),
            value: _includeTail,
            onChanged: busy ? null : (bool v) => setState(() => _includeTail = v),
          ),
        ],
      ),
    );
  }

  Widget _buildMp4Options(AtelierPalette pal, bool busy) {
    final MediaProbeInfo? info = widget.controller.sourceMediaInfo;
    final String videoDesc = info != null
        ? '${info.width}×${info.height} · ${info.videoMime ?? 'video'} · 0% re-encode'
        : 'Original video bitstream copied byte-for-byte';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: pal.cyan.withValues(alpha: 0.45)),
      ),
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
                label: 'PASSTHROUGH',
                tone: EditorialBadgeTone.success,
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            videoDesc,
            style: AtelierTypography.timecode(pal, size: 11.0),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (final int kbps in const <int>[192, 256, 320])
                GoldPillChip(
                  label: '$kbps kbps AAC',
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
        ? '${wavRep.realtimeSpeedX.toStringAsFixed(1)}× · '
            'Peak ${wavRep.outputPeakDbfs.toStringAsFixed(2)} dBFS · '
            '${wavRep.momentaryLufs.toStringAsFixed(1)} LUFS'
        : (vidRep != null
            ? '${vidRep.videoMime} copied · ${vidRep.audioCodec} ${vidRep.audioBitrateKbps}k'
            : 'Master saved');

    final String location =
        publicSave != null ? publicSave.displayLocation : localPath;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.successSoft,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: pal.safeEmerald.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            stats,
            style: AtelierTypography.meterValue(
              pal,
              size: 11.5,
              color: pal.safeEmerald,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            location,
            style: TextStyle(fontSize: 11.0, color: pal.textPrimary),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: LiquidGoldButton(
                  height: 38,
                  label: _sharing ? 'Opening...' : 'Share File',
                  icon: Icons.share_rounded,
                  onPressed: _sharing
                      ? null
                      : () {
                          unawaited(_shareExported(localPath));
                        },
                ),
              ),
              const SizedBox(width: 8),
              GoldPillChip(
                label: _copiedPath ? 'Copied' : 'Copy Path',
                icon: _copiedPath ? Icons.check_rounded : Icons.copy_rounded,
                selected: _copiedPath,
                onTap: () {
                  unawaited(_copySavedPath(location));
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}
