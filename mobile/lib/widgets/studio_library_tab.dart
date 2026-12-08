import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/studio_audio_controller.dart';
import '../core/studio_library_store.dart';
import '../theme/atelier_theme.dart';
import 'gold_chrome.dart';

enum _LibraryFilter {
  all('All'),
  recordings('Recordings'),
  aiMasters('AI Masters'),
  exports('Exports');

  const _LibraryFilter(this.label);
  final String label;
}

/// Local ENvoice Take & Export Library (Phase 4.5).
///
/// Lists recordings, Colab T4 AI masters, and exported WAV/MP4 files with
/// instant loading into the Acoustic Stage, safe in-place rename, and deletion.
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
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: pal.goldHairlineStrong),
          ),
          title: Text('Rename Take', style: AtelierTypography.cardTitle(pal)),
          content: TextField(
            controller: textCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'New Name',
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
      });
      await _refresh();
    } on Object catch (exc) {
      if (!mounted) {
        return;
      }
      setState(() {
        _statusMessage = 'Rename failed: $exc';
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
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: pal.recordCrimson.withValues(alpha: 0.6)),
          ),
          title: Text('Delete File?', style: AtelierTypography.cardTitle(pal)),
          content: Text(
            'Permanently remove "${entry.filename}" from ENvoice storage?',
            style: TextStyle(fontSize: 13, color: pal.textSecondary),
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
    });
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;
    final List<StudioLibraryEntry> visible = _filteredEntries;

    return RefreshIndicator(
      color: pal.goldBright,
      backgroundColor: pal.surfaceElevated,
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'LOCAL STUDIO VAULT',
                      style: AtelierTypography.sectionKicker(pal),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${_entries.length} studio ${_entries.length == 1 ? 'file' : 'files'} on device',
                      style: TextStyle(fontSize: 12, color: pal.textSecondary),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Refresh Library',
                onPressed: _loading
                    ? null
                    : () {
                        unawaited(_refresh());
                      },
                icon: Icon(Icons.refresh_rounded, color: pal.goldMid),
              ),
            ],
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
            Text(
              _statusMessage!,
              style: TextStyle(fontSize: 11.5, color: pal.goldBright),
            ),
          ],
          const SizedBox(height: 14),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: CircularProgressIndicator(color: pal.goldMid),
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
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 30),
      child: Column(
        children: <Widget>[
          Icon(
            Icons.library_music_outlined,
            size: 38,
            color: pal.goldMid.withValues(alpha: 0.75),
          ),
          const SizedBox(height: 12),
          Text(
            'No takes in ${_filter.label.toLowerCase()} yet',
            style: AtelierTypography.cardTitle(pal),
          ),
          const SizedBox(height: 4),
          Text(
            'Record at 48 kHz or import an audio / MP4 clip from the Studio tab.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: pal.textSecondary),
          ),
          const SizedBox(height: 16),
          LiquidGoldButton(
            label: 'Go to Studio',
            icon: Icons.mic_rounded,
            onPressed: widget.onOpenedInStudio,
          ),
        ],
      ),
    );
  }

  Widget _buildEntryCard(AtelierPalette pal, StudioLibraryEntry item) {
    final bool isActive = widget.controller.activeWavPath == item.path;
    final IconData icon = switch (item.category) {
      StudioLibraryCategory.recording => Icons.mic_rounded,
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
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () {
          unawaited(_openEntry(item));
        },
        child: Row(
          children: <Widget>[
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                gradient: isActive ? pal.liquidGoldGradient : null,
                color: isActive ? null : pal.surfacePressed,
                border: Border.all(
                  color: isActive ? pal.goldBright : pal.goldHairline,
                ),
              ),
              child: Icon(
                icon,
                size: 20,
                color: isActive ? pal.onGoldInk : pal.goldBright,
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
                      if (isActive)
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: pal.crimsonAccent,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: pal.goldMid),
                          ),
                          child: Text(
                            'LOADED',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.7,
                              color: pal.goldBright,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    metaParts.join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AtelierTypography.timecode(pal, size: 11),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert_rounded, color: pal.textSecondary),
              color: pal.surfaceElevated,
              onSelected: (String action) {
                if (action == 'open') {
                  unawaited(_openEntry(item));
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
                  value: 'rename',
                  child: Text('Rename'),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Text(
                    'Delete',
                    style: TextStyle(color: pal.recordCrimson),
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
