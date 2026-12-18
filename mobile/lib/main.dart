import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/studio_audio_controller.dart';
import 'ffi/dsp_bindings.dart';
import 'theme/atelier_theme.dart';
import 'theme/theme_controller.dart';
import 'widgets/acoustic_stage_panel.dart';
import 'widgets/ai_restoration_sheet.dart';
import 'widgets/editorial_components.dart';
import 'widgets/gold_chrome.dart';
import 'widgets/reflective_waveform.dart';
import 'widgets/studio_editing_deck.dart';
import 'widgets/studio_export_sheet.dart';
import 'widgets/studio_library_tab.dart';
import 'widgets/studio_settings_sheet.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EnvoiceApp());
}

/// ENvoice — Native 48 kHz Android Broadcast Voiceover Studio.
///
/// Rebuilt in the precision Dark Engineering Studio architecture:
///   - Tab 0: Capture (70% live oscilloscope & tabular dBFS telemetry + 30% dock)
///   - Tab 1: Studio (Waveform, RAW|MASTER switch, sticky SAF/Share actions,
///            AI Master & Manual C++20 Broadcast Rack)
///   - Tab 2: Vault (Colab T4 top status drawer + technical take list with LUFS)
class EnvoiceApp extends StatefulWidget {
  const EnvoiceApp({super.key});

  @override
  State<EnvoiceApp> createState() => _EnvoiceAppState();
}

class _EnvoiceAppState extends State<EnvoiceApp> {
  final StudioThemeController _themeController = StudioThemeController();

  @override
  void initState() {
    super.initState();
    unawaited(_themeController.load());
  }

  @override
  void dispose() {
    _themeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _themeController,
      builder: (BuildContext context, _) {
        return MaterialApp(
          title: 'ENvoice',
          debugShowCheckedModeBanner: false,
          themeMode: ThemeMode.dark,
          theme: AtelierTheme.dark(),
          darkTheme: AtelierTheme.dark(),
          home: EnvoiceHomeShell(themeController: _themeController),
        );
      },
    );
  }
}

class EnvoiceHomeShell extends StatefulWidget {
  const EnvoiceHomeShell({
    required this.themeController,
    super.key,
  });

  final StudioThemeController themeController;

  @override
  State<EnvoiceHomeShell> createState() => _EnvoiceHomeShellState();
}

class _EnvoiceHomeShellState extends State<EnvoiceHomeShell> {
  final StudioAudioController _studio = StudioAudioController();
  int _tabIndex = 0;

  @override
  void dispose() {
    _studio.dispose();
    super.dispose();
  }

  void _goToTab(int idx) {
    if (_tabIndex != idx) {
      setState(() {
        _tabIndex = idx;
      });
    }
  }

  void _openDiagnostics() {
    unawaited(HapticFeedback.selectionClick());
    unawaited(
      showStudioSettingsSheet(
        context,
        themeController: widget.themeController,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;
    final SystemUiOverlayStyle overlayStyle =
        StudioThemeController.overlayStyleFor(isDark: true);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: ListenableBuilder(
        listenable: _studio,
        builder: (BuildContext context, _) {
          final String subLabel = switch (_tabIndex) {
            0 => '48 kHz · 32-BIT CAPTURE',
            1 => 'BROADCAST REFERENCE STUDIO',
            _ => 'VAULT & COLAB T4 SERVER',
          };

          return Scaffold(
            appBar: AppBar(
              titleSpacing: 14,
              title: Row(
                children: <Widget>[
                  const AtelierBrandMark(size: 30, radius: 9),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'ENvoice',
                        style: AtelierTypography.wordmark(pal),
                      ),
                      Text(
                        subLabel,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.65,
                          fontFeatures: AtelierTypography.tabular,
                          color: pal.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              actions: <Widget>[
                IconButton(
                  tooltip: 'System & Audio Diagnostics',
                  onPressed: _openDiagnostics,
                  icon: Icon(
                    Icons.tune_rounded,
                    size: 20,
                    color: pal.textSecondary,
                  ),
                ),
                const SizedBox(width: 4),
              ],
            ),
            body: SafeArea(
              child: IndexedStack(
                index: _tabIndex,
                children: <Widget>[
                  // Tab 0: Capture
                  AcousticStagePanel(
                    controller: _studio,
                    onNavigateToStudio: () => _goToTab(1),
                    onOpenDiagnostics: _openDiagnostics,
                  ),
                  // Tab 1: Studio (AI Master + Manual C++20 Rack)
                  StudioWorkbenchView(
                    controller: _studio,
                    onNavigateToCapture: () => _goToTab(0),
                  ),
                  // Tab 2: Vault
                  StudioLibraryTab(
                    controller: _studio,
                    onOpenedInStudio: () => _goToTab(1),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: pal.hairline),
                ),
              ),
              child: NavigationBar(
                selectedIndex: _tabIndex,
                onDestinationSelected: (int idx) {
                  unawaited(HapticFeedback.selectionClick());
                  _goToTab(idx);
                },
                destinations: const <NavigationDestination>[
                  NavigationDestination(
                    icon: Icon(Icons.mic_none_rounded),
                    selectedIcon: Icon(Icons.mic_rounded),
                    label: 'Capture',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.graphic_eq_rounded),
                    selectedIcon: Icon(Icons.graphic_eq_rounded),
                    label: 'Studio',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.folder_copy_outlined),
                    selectedIcon: Icon(Icons.folder_copy_rounded),
                    label: 'Vault',
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

enum _StudioMode { aiMaster, manualRack }

/// Tab 1 — STUDIO:
///   - Sticky top track & Export / Share actions wired to Kotlin `StudioStorageManager`
///   - Scrubbable waveform + timeline + zero-gap `RAW | MASTER` segmented pill
///   - Isolated fixed-height 30Hz `LUFS / PEAK / GR` telemetry bar
///   - Clean 2-mode deck below: `AI Master` | `Manual Rack`
class StudioWorkbenchView extends StatefulWidget {
  const StudioWorkbenchView({
    required this.controller,
    required this.onNavigateToCapture,
    super.key,
  });

  final StudioAudioController controller;
  final VoidCallback onNavigateToCapture;

  @override
  State<StudioWorkbenchView> createState() => _StudioWorkbenchViewState();
}

class _StudioWorkbenchViewState extends State<StudioWorkbenchView> {
  _StudioMode _mode = _StudioMode.aiMaster;

  StudioAudioController get _ctrl => widget.controller;

  /// True when MASTER (AI Master or active C++20 DSP) is currently auditioned.
  bool get _isMasterActive {
    if (_ctrl.hasAiComparison) {
      return _ctrl.isViewingAiMaster;
    }
    return !_ctrl.params.bypassAll;
  }

  void _handleAbChanged(bool selectMaster) {
    if (_ctrl.hasAiComparison) {
      if (_ctrl.isViewingAiMaster != selectMaster) {
        unawaited(_ctrl.toggleAiOriginalComparison());
      }
      return;
    }
    // Zero-gap live Oboe C++20 bypass toggle
    if (selectMaster && _ctrl.params.bypassAll) {
      _ctrl.updateParams(_ctrl.params.copyWith(bypassAll: false));
    } else if (!selectMaster && !_ctrl.params.bypassAll) {
      _ctrl.updateParams(_ctrl.params.copyWith(bypassAll: true));
    }
  }

  Future<void> _quickShare() async {
    final String? sharePath = _ctrl.lastVideoExport?.outputMp4Path ??
        _ctrl.lastWavExport?.outputPath ??
        _ctrl.activeWavPath;
    if (sharePath == null) {
      return;
    }
    await HapticFeedback.lightImpact();
    await _ctrl.shareFile(localPath: sharePath);
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool isLoaded = _ctrl.isLoaded;
    final bool canAct = isLoaded && !_ctrl.isBusy && !_ctrl.isRecording;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Sticky Top Track + Export / Share Action Bar
        _buildStickyTopBar(context, p, isLoaded, canAct),
        Expanded(
          child: ListView(
            key: const PageStorageKey<String>('studio_engineering_scroll'),
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
            children: <Widget>[
              if (_ctrl.lastError != null) ...<Widget>[
                _StudioErrorBanner(
                  message: _ctrl.lastError!,
                  onDismiss: _ctrl.clearError,
                ),
                const SizedBox(height: 10),
              ],
              _buildWaveformAndTransportPanel(p, isLoaded, canAct),
              const SizedBox(height: 12),
              SlidingSegmentedPill(
                height: 38,
                leftLabel: 'AI MASTER',
                rightLabel: 'MANUAL RACK',
                isRightSelected: _mode == _StudioMode.manualRack,
                onChanged: (bool manual) {
                  setState(() {
                    _mode = manual
                        ? _StudioMode.manualRack
                        : _StudioMode.aiMaster;
                  });
                },
              ),
              const SizedBox(height: 10),
              if (_mode == _StudioMode.aiMaster)
                AiRestorationSheet(controller: _ctrl)
              else
                StudioEditingDeck(controller: _ctrl),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStickyTopBar(
    BuildContext context,
    AtelierPalette p,
    bool isLoaded,
    bool canAct,
  ) {
    final String title = _ctrl.activeLabel ?? 'No Track Loaded';
    final String badgeText = !isLoaded
        ? 'IDLE'
        : (_ctrl.hasSourceVideo
            ? 'MP4 LINKED'
            : (_ctrl.hasAiComparison ? 'AI 48K' : '48 kHz'));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: p.panel,
        border: Border(bottom: BorderSide(color: p.hairline)),
      ),
      child: Row(
        children: <Widget>[
          EditorialStateBadge(
            label: badgeText,
            tone: isLoaded
                ? EditorialBadgeTone.active
                : EditorialBadgeTone.neutral,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AtelierTypography.cardTitle(p),
            ),
          ),
          const SizedBox(width: 8),
          // Sticky Share button (wired to Kotlin StudioStorageManager FileProvider)
          _StickyIconSquircle(
            tooltip: 'Share via FileProvider',
            icon: Icons.share_outlined,
            enabled: canAct,
            onTap: () {
              unawaited(_quickShare());
            },
          ),
          const SizedBox(width: 6),
          // Sticky Export button (wired to SAF Folder / MediaStore Download/ENvoice)
          LiquidGoldButton(
            height: 34,
            label: _ctrl.hasSourceVideo ? 'Export MP4' : 'Export',
            icon: Icons.download_rounded,
            onPressed: canAct
                ? () {
                    unawaited(
                      showStudioExportSheet(context, controller: _ctrl),
                    );
                  }
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildWaveformAndTransportPanel(
    AtelierPalette p,
    bool isLoaded,
    bool canAct,
  ) {
    if (!isLoaded) {
      return VelvetCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        child: Column(
          children: <Widget>[
            Icon(Icons.graphic_eq_rounded, size: 28, color: p.textSecondary),
            const SizedBox(height: 8),
            Text(
              'No Audio Track Loaded in Studio',
              style: AtelierTypography.cardTitle(p),
            ),
            const SizedBox(height: 4),
            Text(
              'Record at 48 kHz in Capture or import an audio/video file.',
              textAlign: TextAlign.center,
              style: AtelierTypography.bodyMuted(p, size: 11.5),
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: LiquidGoldButton(
                    height: 42,
                    secondary: true,
                    label: 'Import Media',
                    icon: Icons.folder_open_rounded,
                    onPressed: _ctrl.isBusy
                        ? null
                        : () {
                            unawaited(_ctrl.pickAndImportMedia());
                          },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: LiquidGoldButton(
                    height: 42,
                    label: 'Go to Capture',
                    icon: Icons.mic_rounded,
                    onPressed: widget.onNavigateToCapture,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return RepaintBoundary(
      child: VelvetCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Top A/B comparison bar: RAW | MASTER sliding segmented pill
            Row(
              children: <Widget>[
                Text(
                  _ctrl.hasAiComparison ? 'A/B AI COMPARE' : 'A/B DSP MONITOR',
                  style: TextStyle(
                    fontSize: 10.0,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: p.textSecondary,
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: 168,
                  child: SlidingSegmentedPill(
                    height: 30,
                    leftLabel: 'RAW',
                    rightLabel: 'MASTER',
                    isRightSelected: _isMasterActive,
                    enabled: !_ctrl.isBusy,
                    onChanged: _handleAbChanged,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            // Scrubbable Waveform + Timeline isolated via ValueListenableBuilder
            Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
              decoration: BoxDecoration(
                color: p.recessed,
                borderRadius: BorderRadius.circular(AtelierRadius.control),
                border: Border.all(color: p.hairline),
              ),
              child: ValueListenableBuilder<AtelierPlaybackStatusSnapshot>(
                valueListenable: _ctrl.livePlaybackNotifier,
                builder: (
                  BuildContext _,
                  AtelierPlaybackStatusSnapshot ps,
                  Widget? _,
                ) {
                  return Column(
                    children: <Widget>[
                      ReflectiveWaveform(
                        peaks: _ctrl.waveformPeaks,
                        progress: ps.progress,
                        isRecording: false,
                        isLoaded: true,
                        liveLevel: 0.0,
                        onSeekRatio: _ctrl.seekToRatio,
                        height: 92,
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        height: 16,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              _fmtTime(ps.positionSec),
                              style: AtelierTypography.timecode(p, size: 11.0),
                            ),
                            Text(
                              '${ps.sampleRate ~/ 1000} kHz · '
                              '${_isMasterActive ? (_ctrl.hasAiComparison ? 'AI MASTER' : _ctrl.params.stylePreset.displayName.toUpperCase()) : 'RAW'}',
                              style: AtelierTypography.timecode(p, size: 10.0),
                            ),
                            Text(
                              _fmtTime(ps.durationSec),
                              style: AtelierTypography.timecode(p, size: 11.0),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            if (_ctrl.isBusy) ...<Widget>[
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  minHeight: 3,
                  backgroundColor: p.recessed,
                  valueColor: AlwaysStoppedAnimation<Color>(p.cyan),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _ctrl.busyMessage,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.0, color: p.cyan),
              ),
            ],
            const SizedBox(height: 10),
            // Fixed-height 32dp 30Hz LUFS / PEAK / GR Telemetry Bar (Zero Jitter)
            SizedBox(
              height: 32,
              child: ValueListenableBuilder<AtelierPlaybackStatusSnapshot>(
                valueListenable: _ctrl.livePlaybackNotifier,
                builder: (
                  BuildContext _,
                  AtelierPlaybackStatusSnapshot ps,
                  Widget? _,
                ) {
                  final AtelierDspMeterSnapshot m = ps.meters;
                  final bool tpClip = m.outputPeakDbfs > -1.0;
                  final bool lufsOk =
                      m.momentaryLufs >= -18.5 && m.momentaryLufs <= -12.5;
                  return Row(
                    children: <Widget>[
                      Expanded(
                        child: StudioMeterPill(
                          label: 'LUFS',
                          value: m.momentaryLufs <= -100.0
                              ? '--.-'
                              : m.momentaryLufs.toStringAsFixed(1),
                          dotColor: lufsOk ? p.safeEmerald : p.cyan,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: StudioMeterPill(
                          label: 'PEAK',
                          value: m.outputPeakDbfs <= -100.0
                              ? '--.- dB'
                              : '${m.outputPeakDbfs.toStringAsFixed(1)} dB',
                          dotColor: tpClip ? p.recordRed : p.safeEmerald,
                          alert: tpClip,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: StudioMeterPill(
                          label: 'GR',
                          value: '${m.gainReductionDb.toStringAsFixed(1)} dB',
                          dotColor:
                              m.gainReductionDb < -0.3 ? p.cyan : p.textMuted,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
            // Tactile Squircle Transport Controls
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                _TransportSquircle(
                  tooltip: 'Import Another Track',
                  icon: Icons.folder_open_rounded,
                  enabled: canAct,
                  onTap: () {
                    unawaited(_ctrl.pickAndImportMedia());
                  },
                ),
                const SizedBox(width: 10),
                _TransportSquircle(
                  tooltip: 'Stop & Rewind',
                  icon: Icons.replay_rounded,
                  enabled: canAct,
                  onTap: () {
                    unawaited(_ctrl.stopPlayback());
                  },
                ),
                const SizedBox(width: 12),
                // Primary Play / Pause Squircle
                Expanded(
                  child: LiquidGoldButton(
                    height: 44,
                    label: _ctrl.isPlaying ? 'Pause' : 'Play',
                    icon: _ctrl.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    onPressed: canAct
                        ? () {
                            unawaited(_ctrl.togglePlayPause());
                          }
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                _TransportSquircle(
                  tooltip: _ctrl.playbackStatus.isLooping
                      ? 'Loop Active'
                      : 'Enable Loop',
                  icon: Icons.repeat_rounded,
                  selected: _ctrl.playbackStatus.isLooping,
                  enabled: canAct,
                  onTap: () =>
                      _ctrl.setLooping(!_ctrl.playbackStatus.isLooping),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _fmtTime(double sec) {
    final int total = sec.isFinite && sec > 0 ? sec.floor() : 0;
    final int m = total ~/ 60;
    final int s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

class _StickyIconSquircle extends StatelessWidget {
  const _StickyIconSquircle({
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Tooltip(
      message: tooltip,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.42,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.tactile,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.hairlineStrong),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: enabled ? onTap : null,
              child: SizedBox(
                width: 34,
                height: 34,
                child: Icon(icon, size: 16, color: p.cyan),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportSquircle extends StatelessWidget {
  const _TransportSquircle({
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.selected = false,
  });

  final String tooltip;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Tooltip(
      message: tooltip,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.42,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected ? p.cyanSoft : p.tactile,
            borderRadius: BorderRadius.circular(AtelierRadius.control),
            border: Border.all(
              color: selected ? p.cyan : p.hairlineStrong,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(AtelierRadius.control),
              onTap: enabled
                  ? () {
                      unawaited(HapticFeedback.selectionClick());
                      onTap();
                    }
                  : null,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Icon(
                  icon,
                  size: 19,
                  color: selected ? p.cyan : p.textPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StudioErrorBanner extends StatelessWidget {
  const _StudioErrorBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: p.dangerSoft,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: p.recordRed.withValues(alpha: 0.65)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline_rounded, color: p.recordRed, size: 17),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.0, color: p.textPrimary),
            ),
          ),
          GestureDetector(
            onTap: onDismiss,
            child: Icon(Icons.close_rounded, size: 17, color: p.textSecondary),
          ),
        ],
      ),
    );
  }
}
