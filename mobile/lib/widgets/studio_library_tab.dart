import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/colab_health_client.dart';
import '../core/studio_audio_controller.dart';
import '../core/studio_library_store.dart';
import '../core/studio_storage_bridge.dart';
import '../theme/atelier_theme.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';

enum _LibraryFilter {
  all('All'),
  recordings('RAW'),
  aiMasters('AI Masters'),
  exports('Exports');

  const _LibraryFilter(this.label);
  final String label;
}

/// Tab 3 — VAULT (Dark Engineering Studio):
///   - Compact top status bar showing Colab AI Server status (`T4 Online` / `Offline`)
///     with one-tap URL / PIN configuration drawer.
///   - Public SAF / MediaStore export folder bar (`Download/ENvoice` or custom folder).
///   - Clean technical list of takes showing tabular Duration, LUFS, and Status Pill
///     (`RAW` / `MASTER`) with one-tap Open in Studio, Save, Share, Rename, and Delete.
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
  final ColabHealthClient _colabClient = ColabHealthClient();
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController(
    text: StudioConnectionConfig.defaultStudioPin,
  );

  List<StudioLibraryEntry> _entries = const <StudioLibraryEntry>[];
  _LibraryFilter _filter = _LibraryFilter.all;
  bool _loading = true;
  int _lastSeenRevision = -1;
  String? _statusMessage;
  bool _statusIsError = false;

  ColabHealthSnapshot? _colabHealth;
  bool _pingingColab = false;
  bool _showColabDrawer = false;

  @override
  void initState() {
    super.initState();
    _lastSeenRevision = widget.controller.libraryRevision;
    widget.controller.addListener(_onControllerChanged);
    ColabHealthClient.configRevision.addListener(_onColabConfigChanged);
    unawaited(_refresh());
    unawaited(_loadAndPingColab());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    ColabHealthClient.configRevision.removeListener(_onColabConfigChanged);
    _urlCtrl.dispose();
    _pinCtrl.dispose();
    _colabClient.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (widget.controller.libraryRevision != _lastSeenRevision) {
      _lastSeenRevision = widget.controller.libraryRevision;
      unawaited(_refresh());
    }
  }

  void _onColabConfigChanged() {
    if (!_pingingColab) {
      unawaited(_loadAndPingColab());
    }
  }

  Future<void> _loadAndPingColab() async {
    final StudioConnectionConfig cfg = await _colabClient.loadConfig();
    if (!mounted) {
      return;
    }
    _urlCtrl.text = cfg.baseUrl;
    _pinCtrl.text = cfg.studioPin;
    if (cfg.baseUrl.trim().isEmpty) {
      setState(() {
        _colabHealth = null;
      });
      return;
    }
    setState(() {
      _pingingColab = true;
    });
    final ColabHealthSnapshot snap = await _colabClient.pingHealth(
      rawUrl: cfg.baseUrl,
      studioPin: cfg.studioPin,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _colabHealth = snap;
      _pingingColab = false;
    });
  }

  Future<void> _saveAndPingColab() async {
    await HapticFeedback.lightImpact();
    final String url = _urlCtrl.text.trim();
    final String pin = _pinCtrl.text.trim().isEmpty
        ? StudioConnectionConfig.defaultStudioPin
        : _pinCtrl.text.trim();
    setState(() {
      _pingingColab = true;
    });
    await _colabClient.saveConfig(
      StudioConnectionConfig(baseUrl: url, studioPin: pin),
    );
    final ColabHealthSnapshot snap = await _colabClient.pingHealth(
      rawUrl: url,
      studioPin: pin,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _colabHealth = snap;
      _pingingColab = false;
      if (snap.healthy) {
        _showColabDrawer = false;
      }
    });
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
      _statusMessage = 'Saving ${entry.filename}...';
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
        _statusMessage = 'Export folder: ${picked.displayName}';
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
          'Reset to ${widget.controller.exportDestination.displayName}';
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
          backgroundColor: pal.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.card),
            side: BorderSide(color: pal.hairlineStrong),
          ),
          title: Text(
            'Rename Take',
            style: AtelierTypography.editorialHeadline(pal, size: 16),
          ),
          content: TextField(
            controller: textCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'File name',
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
          backgroundColor: pal.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AtelierRadius.card),
            side: BorderSide(color: pal.recordRed.withValues(alpha: 0.6)),
          ),
          title: Text(
            'Delete Take',
            style: AtelierTypography.editorialHeadline(pal, size: 16),
          ),
          content: Text(
            'Permanently delete "${entry.filename}" from local storage?',
            style: AtelierTypography.bodyMuted(pal, size: 12.5),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: pal.recordRed,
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
      color: pal.cyan,
      backgroundColor: pal.panel,
      onRefresh: () async {
        await _refresh();
        await _loadAndPingColab();
      },
      child: ListView(
        key: const PageStorageKey<String>('studio_vault_scroll'),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
        children: <Widget>[
          _buildColabTopStatusBar(pal),
          const SizedBox(height: 10),
          _buildExportFolderBar(pal, dest),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: <Widget>[
                      for (final _LibraryFilter f
                          in _LibraryFilter.values) ...<Widget>[
                        GoldPillChip(
                          label: f.label,
                          selected: _filter == f,
                          onTap: () => setState(() => _filter = f),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Refresh Vault',
                onPressed: _loading
                    ? null
                    : () {
                        unawaited(_refresh());
                      },
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 18,
                  color: pal.textSecondary,
                ),
              ),
            ],
          ),
          if (_statusMessage != null) ...<Widget>[
            const SizedBox(height: 8),
            _buildStatusStrip(pal),
          ],
          const SizedBox(height: 10),
          if (_loading)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: CircularProgressIndicator(color: pal.cyan),
              ),
            )
          else if (visible.isEmpty)
            _buildEmptyVault(pal)
          else
            for (final StudioLibraryEntry item in visible) ...<Widget>[
              _buildTechnicalTakeRow(pal, item),
              const SizedBox(height: 8),
            ],
        ],
      ),
    );
  }

  Widget _buildColabTopStatusBar(AtelierPalette pal) {
    final bool online = _colabHealth?.healthy ?? false;
    final String statusText = _pingingColab
        ? 'PROBING T4...'
        : (online
            ? 'T4 ONLINE · ${_colabHealth!.latencyMs} ms'
            : 'T4 OFFLINE');

    return VelvetCard(
      padding: const EdgeInsets.all(12),
      highlighted: online,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _pingingColab
                      ? pal.warningAmber
                      : (online ? pal.safeEmerald : pal.recordRed),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Colab AI Server · $statusText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AtelierTypography.meterValue(pal, size: 11.5),
                    ),
                    Text(
                      online
                          ? (_colabHealth!.gpuName ?? 'CUDA GPU Ready')
                          : (_urlCtrl.text.trim().isEmpty
                              ? 'Tap Configure to link trycloudflare.com tunnel'
                              : (_colabHealth?.errorMessage ??
                                  'Tunnel unreachable')),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: pal.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GoldPillChip(
                label: _showColabDrawer ? 'Close' : 'URL / PIN',
                icon: Icons.lan_outlined,
                selected: _showColabDrawer,
                onTap: () {
                  setState(() {
                    _showColabDrawer = !_showColabDrawer;
                  });
                },
              ),
            ],
          ),
          if (_showColabDrawer) ...<Widget>[
            const SizedBox(height: 10),
            Divider(height: 1, color: pal.hairline),
            const SizedBox(height: 10),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              style: AtelierTypography.meterValue(pal, size: 12),
              decoration: const InputDecoration(
                labelText: 'Cloudflare HTTPS Tunnel URL',
                hintText: 'https://xxxx.trycloudflare.com',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                SizedBox(
                  width: 108,
                  child: TextField(
                    controller: _pinCtrl,
                    keyboardType: TextInputType.number,
                    style: AtelierTypography.meterValue(pal, size: 12),
                    decoration: const InputDecoration(
                      labelText: 'PIN',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: LiquidGoldButton(
                    height: 40,
                    label: _pingingColab ? 'Connecting...' : 'Save & Ping T4',
                    icon: Icons.bolt_rounded,
                    onPressed: _pingingColab
                        ? null
                        : () {
                            unawaited(_saveAndPingColab());
                          },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildExportFolderBar(AtelierPalette pal, ExportDestinationInfo dest) {
    return VelvetCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: <Widget>[
          Icon(
            dest.isCustomFolder
                ? Icons.folder_special_outlined
                : Icons.folder_outlined,
            size: 17,
            color: pal.cyan,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Export: ${dest.displayName}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: pal.textPrimary,
              ),
            ),
          ),
          if (dest.isCustomFolder)
            IconButton(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              tooltip: 'Reset to Download/ENvoice',
              onPressed: () {
                unawaited(_resetExportFolder());
              },
              icon: Icon(
                Icons.restart_alt_rounded,
                size: 16,
                color: pal.textSecondary,
              ),
            ),
          GoldPillChip(
            label: 'Folder',
            selected: false,
            onTap: () {
              unawaited(_chooseExportFolder());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStatusStrip(AtelierPalette pal) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _statusIsError ? pal.dangerSoft : pal.successSoft,
        borderRadius: BorderRadius.circular(AtelierRadius.chip),
        border: Border.all(
          color: (_statusIsError ? pal.recordRed : pal.safeEmerald)
              .withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            _statusIsError
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
            size: 15,
            color: _statusIsError ? pal.recordRed : pal.safeEmerald,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _statusMessage!,
              style: TextStyle(fontSize: 11.5, color: pal.textPrimary),
            ),
          ),
          GestureDetector(
            onTap: () => setState(() => _statusMessage = null),
            child: Icon(Icons.close_rounded, size: 15, color: pal.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyVault(AtelierPalette pal) {
    return VelvetCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      child: Column(
        children: <Widget>[
          Icon(
            Icons.library_music_outlined,
            size: 28,
            color: pal.textSecondary,
          ),
          const SizedBox(height: 10),
          Text(
            'No takes in ${_filter.label}',
            style: AtelierTypography.cardTitle(pal),
          ),
          const SizedBox(height: 4),
          Text(
            'Record uncompressed 48 kHz audio or import media in Capture.',
            textAlign: TextAlign.center,
            style: AtelierTypography.bodyMuted(pal, size: 11.5),
          ),
        ],
      ),
    );
  }

  Widget _buildTechnicalTakeRow(AtelierPalette pal, StudioLibraryEntry item) {
    final bool isActive = widget.controller.activeWavPath == item.path;
    final String durText =
        item.durationSec != null ? _fmtDur(item.durationSec!) : '--:--';
    final String lufsText = item.estimatedLufs != null
        ? '${item.estimatedLufs!.toStringAsFixed(1)} LUFS'
        : (item.isVideo ? 'MP4' : '48 kHz');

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
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: isActive ? pal.cyanSoft : pal.tactile,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isActive ? pal.cyan : pal.hairline,
                ),
              ),
              child: Icon(
                item.isVideo
                    ? Icons.movie_creation_outlined
                    : (item.isMaster
                        ? Icons.graphic_eq_rounded
                        : Icons.mic_none_rounded),
                size: 18,
                color: isActive || item.isMaster ? pal.cyan : pal.textSecondary,
              ),
            ),
            const SizedBox(width: 10),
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
                      const SizedBox(width: 6),
                      EditorialStateBadge(
                        label: item.statusPill,
                        tone: item.isMaster
                            ? EditorialBadgeTone.active
                            : EditorialBadgeTone.neutral,
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$durText  ·  $lufsText  ·  ${_fmtSize(item.sizeBytes)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AtelierTypography.timecode(pal, size: 11.0),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Share',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              onPressed: () {
                unawaited(_shareEntry(item));
              },
              icon: Icon(Icons.share_outlined, size: 17, color: pal.cyan),
            ),
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              icon: Icon(
                Icons.more_vert_rounded,
                size: 18,
                color: pal.textSecondary,
              ),
              color: pal.panel,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AtelierRadius.control),
                side: BorderSide(color: pal.hairlineStrong),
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
                      color: pal.recordRed,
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
}
