import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../core/studio_library_store.dart';
import '../core/studio_storage_bridge.dart';
import '../theme/atelier_theme.dart';
import '../theme/editorial_assets.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';

enum _LibraryFilter {
  all('All'),
  recordings('Recordings'),
  aiMasters('AI Masters'),
  exports('Exports');

  const _LibraryFilter(this.label);
  final String label;
}

/// Screen 6 — Local Studio Vault / Library.
///
/// Displays local recordings, Colab T4 AI masters, and exported WAV/MP4 files
/// in the VELVET EDITORIAL / VELVET NOIR visual language with custom folder
/// controls, one-tap public saving, native sharing, safe rename, and delete.
class StudioLibraryTab extends StatefulWidget {
  const StudioLibraryTab({
    required this.controller,
    required this.onOpenedInStudio,
    super.key,
  });

  final StudioAudioController controller;
  final VoidCallback onOpenedInStudio;

  @override
  State<StudioLibraryTab> createState() => _StudioLibraryTabState();
}

class _StudioLibraryTabState extends State<StudioLibraryTab> {
  final StudioLibraryStore _store = const StudioLibraryStore();
  List<StudioLibraryEntry> _entries = const <StudioLibraryEntry>[];
  _LibraryFilter _filter = _LibraryFilter.all;
  bool _loading = true;
  int _lastSeenRevision = -1;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _lastSeenRevision = widget.controller.libraryRevision;
    widget.controller.addListener(_onControllerChanged);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (widget.controller.libraryRevision != _lastSeenRevision) {
      _lastSeenRevision = widget.controller.libraryRevision;
      unawaited(_refresh());
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
    });
    final List<StudioLibraryEntry> items = await _store.listEntries();
    if (!mounted) {
      return;
    }
    setState(() {
      _entries = items;
      _loading = false;
    });
  }

  List<StudioLibraryEntry> get _filteredEntries => switch (_filter) {
        _LibraryFilter.all => _entries,
        _LibraryFilter.recordings => _entries
            .where(
              (StudioLibraryEntry e) =>
                  e.category == StudioLibraryCategory.recording,
            )
            .toList(growable: false),
        _LibraryFilter.aiMasters => _entries
            .where(
              (StudioLibraryEntry e) =>
                  e.category == StudioLibraryCategory.aiMaster,
            )
            .toList(growable: false),
        _LibraryFilter.exports => _entries
            .where((StudioLibraryEntry e) => e.category.isExport)
            .toList(growable: false),
      };

  Future<void> _openEntry(StudioLibraryEntry entry) async {
    await HapticFeedback.lightImpact();
    final bool ok = await widget.controller.importMediaFromPath(entry.path);
    if (ok && mounted) {
      widget.onOpenedInStudio();
    }
  }

  Future<void> _saveEntryToDevice(StudioLibraryEntry entry) async {
    await HapticFeedback.lightImpact();
    setState(() {
      _statusMessage = 'Saving ${entry.filename} to device folder...';
      _statusIsError = false;
    });
    final SavedPublicFileReport? rep = await widget.controller.saveFileToDevice(
      localPath: entry.path,
      fileName: entry.filename,
    );
    if (!mounted) {
      return;
    }
    if (rep != null) {
      await HapticFeedback.mediumImpact();
      setState(() {
        _statusMessage = 'Saved to ${rep.displayLocation}';
        _statusIsError = false;
      });
    } else {
      setState(() {
        _statusMessage =
            widget.controller.lastError ?? 'Could not save to device storage.';
        _statusIsError = true;
      });
    }
  }

  Future<void> _shareEntry(StudioLibraryEntry entry) async {
    await HapticFeedback.lightImpact();
    final bool ok = await widget.controller.shareFile(
      localPath: entry.path,
      chooserTitle: 'Share ${entry.filename}',
    );
    if (!mounted) {
      return;
    }
    if (!ok && widget.controller.lastError != null) {
      setState(() {
        _statusMessage = widget.controller.lastError;
        _statusIsError = true;
      });
    }
  }

  Future<void> _chooseExportFolder() async {
    await HapticFeedback.selectionClick();
    final ExportDestinationInfo? picked =
        await widget.controller.pickCustomExportFolder();
    if (!mounted) {
      return;
    }
    if (picked != null) {
      setState(() {
        _statusMessage = 'Save folder set to ${picked.displayName}';
        _statusIsError = false;
      });
    }
  }

  Future<void> _resetExportFolder() async {
    await HapticFeedback.selectionClick();
    await widget.controller.resetExportFolderToDefault();
    if (!mounted) {
      return;
    }
    setState(() {
      _statusMessage =
          'Save folder reset to ${widget.controller.exportDestination.displayName}';
      _statusIsError = false;
    });
  }

  Future<void> _renameEntry(StudioLibraryEntry entry) async {
    final TextEditingController textCtrl = TextEditingController(
      text: entry.displayTitle,
    );
    final String? nextStem = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) {
        final AtelierPalette pal = ctx.atelier;
        return AlertDialog(
          backgroundColor: pal.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.card),
            side: BorderSide(color: pal.borderStrong),
          ),
          title: Text(
            'Rename Take',
            style: AtelierTypography.editorialHeadline(pal, size: 17),
          ),
          content: TextField(
            controller: textCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'New file name',
              isDense: true,
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(textCtrl.text),
              child: const Text('Rename'),
            ),
          ],
        );
      },
    );
    textCtrl.dispose();

    if (nextStem == null || !mounted) {
      return;
    }

    try {
      final StudioLibraryEntry renamed = await _store.renameEntry(
        entry,
        nextStem,
      );
      widget.controller.notifyRenamedPath(
        oldPath: entry.path,
        newPath: renamed.path,
      );
      setState(() {
        _statusMessage = 'Renamed to ${renamed.filename}';
        _statusIsError = false;
      });
      await _refresh();
    } on Object catch (exc) {
      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = 'Rename failed: $exc';
        _statusIsError = true;
      });
    }
  }

  Future<void> _deleteEntry(StudioLibraryEntry entry) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) {
        final AtelierPalette pal = ctx.atelier;
        return AlertDialog(
          backgroundColor: pal.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.card),
            side: BorderSide(color: pal.recordCrimson.withValues(alpha: 0.6)),
          ),
          title: Text(
            'Delete File',
            style: AtelierTypography.editorialHeadline(pal, size: 17),
          ),
          content: Text(
            'Permanently remove "${entry.filename}" from the ENvoice vault?',
            style: AtelierTypography.bodyMuted(pal, size: 13),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: pal.recordCrimson,
                foregroundColor: const Color(0xFFFFFFFF),
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    await widget.controller.unloadActiveIfMatches(entry.path);
    await _store.deleteEntry(entry);
    await HapticFeedback.mediumImpact();
    if (!mounted) {
      return;
    }
    setState(() {
      _statusMessage = 'Deleted ${entry.filename}';
      _statusIsError = false;
    });
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;
    final List<StudioLibraryEntry> visible = _filteredEntries;
    final ExportDestinationInfo dest = widget.controller.exportDestination;

    return RefreshIndicator(
      color: pal.crimsonAccent,
      backgroundColor: pal.surface,
      onRefresh: _refresh,
      child: ListView(
        key: const PageStorageKey<String>('studio_library_scroll'),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Studio Vault',
                      style: AtelierTypography.editorialHeadline(pal, size: 20),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_entries.length} local ${_entries.length == 1 ? 'file' : 'files'} stored on device',
                      style: AtelierTypography.bodyMuted(pal, size: 12),
                    ),
                  ],
                ),
              ),
              IconButton.outlined(
                tooltip: 'Refresh Vault',
                onPressed: _loading
                    ? null
                    : () {
                        unawaited(_refresh());
                      },
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 19,
                  color: pal.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          VelvetCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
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
                    size: 18,
                    color: pal.goldText,
                  ),
                ),
                const SizedBox(width: 10),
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
                      const SizedBox(height: 1),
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
                    onPressed: () {
                      unawaited(_resetExportFolder());
                    },
                    icon: Icon(
                      Icons.restart_alt_rounded,
                      size: 18,
                      color: pal.textSecondary,
                    ),
                  ),
                OutlinedButton(
                  onPressed: () {
                    unawaited(_chooseExportFolder());
                  },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: const Size(0, 36),
                  ),
                  child: const Text(
                    'Choose',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final _LibraryFilter f in _LibraryFilter.values) ...<Widget>[
                  GoldPillChip(
                    label: f.label,
                    selected: _filter == f,
                    onTap: () => setState(() => _filter = f),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          if (_statusMessage != null) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: _statusIsError ? pal.dangerSoft : pal.successSoft,
                borderRadius: BorderRadius.circular(AtelierRadius.control),
                border: Border.all(
                  color: (_statusIsError ? pal.recordCrimson : pal.safeEmerald)
                      .withValues(alpha: 0.40),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    _statusIsError
                        ? Icons.error_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 16,
                    color: _statusIsError ? pal.recordCrimson : pal.safeEmerald,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: pal.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    onPressed: () {
                      setState(() {
                        _statusMessage = null;
                      });
                    },
                    icon: Icon(
                      Icons.close_rounded,
                      size: 15,
                      color: pal.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: CircularProgressIndicator(color: pal.crimsonAccent),
              ),
            )
          else if (visible.isEmpty)
            _buildEmptyState(pal)
          else
            for (final StudioLibraryEntry item in visible) ...<Widget>[
              _buildEntryCard(pal, item),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }

  Widget _buildEmptyState(AtelierPalette pal) {
    return VelvetCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        children: <Widget>[
          const EditorialFeatureThumbnail(
            asset: EditorialAsset.stageCondenser,
            width: 112,
            height: 82,
            radius: AtelierRadius.control,
          ),
          const SizedBox(height: 14),
          Text(
            'No files in ${_filter.label.toLowerCase()} yet',
            style: AtelierTypography.editorialHeadline(pal, size: 16),
          ),
          const SizedBox(height: 4),
          Text(
            'Capture at 48 kHz or import an audio or MP4 clip from the Studio tab.',
            textAlign: TextAlign.center,
            style: AtelierTypography.bodyMuted(pal, size: 12),
          ),
          const SizedBox(height: 16),
          LiquidGoldButton(
            label: 'Open Studio Stage',
            icon: Icons.mic_none_rounded,
            onPressed: widget.onOpenedInStudio,
          ),
        ],
      ),
    );
  }

  Widget _buildEntryCard(AtelierPalette pal, StudioLibraryEntry item) {
    final bool isActive = widget.controller.activeWavPath == item.path;
    final IconData icon = switch (item.category) {
      StudioLibraryCategory.recording => Icons.mic_none_rounded,
      StudioLibraryCategory.aiMaster => Icons.auto_fix_high_rounded,
      StudioLibraryCategory.exportAudio => Icons.graphic_eq_rounded,
      StudioLibraryCategory.exportVideo => Icons.movie_creation_outlined,
    };

    final List<String> metaParts = <String>[
      item.category.label,
      if (item.durationSec != null) _fmtDur(item.durationSec!),
      _fmtSize(item.sizeBytes),
      _fmtDate(item.modifiedAt),
    ];

    return VelvetCard(
      highlighted: isActive,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        onTap: () {
          unawaited(_openEntry(item));
        },
        child: Row(
          children: <Widget>[
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AtelierRadius.control),
                color: isActive ? pal.crimsonAccent : pal.surfaceElevated,
                border: Border.all(
                  color: isActive ? pal.goldMid : pal.borderSubtle,
                ),
              ),
              child: Icon(
                icon,
                size: 20,
                color: isActive ? pal.onBurgundy : pal.goldText,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          item.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AtelierTypography.cardTitle(pal),
                        ),
                      ),
                      if (isActive) ...<Widget>[
                        const SizedBox(width: 6),
                        const EditorialStateBadge(
                          label: 'Loaded',
                          tone: EditorialBadgeTone.active,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    metaParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AtelierTypography.timecode(pal, size: 11),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Share to Apps',
              onPressed: () {
                unawaited(_shareEntry(item));
              },
              icon: Icon(
                Icons.share_outlined,
                size: 19,
                color: pal.isDark ? pal.goldMid : pal.crimsonAccent,
              ),
            ),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert_rounded, color: pal.textSecondary),
              color: pal.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AtelierRadius.control),
                side: BorderSide(color: pal.borderSubtle),
              ),
              onSelected: (String action) {
                if (action == 'open') {
                  unawaited(_openEntry(item));
                } else if (action == 'save_device') {
                  unawaited(_saveEntryToDevice(item));
                } else if (action == 'share') {
                  unawaited(_shareEntry(item));
                } else if (action == 'rename') {
                  unawaited(_renameEntry(item));
                } else if (action == 'delete') {
                  unawaited(_deleteEntry(item));
                }
              },
              itemBuilder: (BuildContext _) => <PopupMenuEntry<String>>[
                const PopupMenuItem<String>(
                  value: 'open',
                  child: Text('Open in Studio'),
                ),
                const PopupMenuItem<String>(
                  value: 'save_device',
                  child: Text('Save to Device Folder'),
                ),
                const PopupMenuItem<String>(
                  value: 'share',
                  child: Text('Share to Apps'),
                ),
                const PopupMenuItem<String>(
                  value: 'rename',
                  child: Text('Rename'),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Text(
                    'Delete',
                    style: TextStyle(
                      color: pal.recordCrimson,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _fmtDur(double sec) {
    final int total = sec.isFinite && sec > 0 ? sec.floor() : 0;
    final int m = total ~/ 60;
    final int s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  static String _fmtSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).round()} KB';
  }

  static String _fmtDate(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(dt.day)}/${two(dt.month)} ${two(dt.hour)}:${two(dt.minute)}';
  }
}
