import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/studio_audio_controller.dart';
import 'core/studio_storage_bridge.dart';
import 'core/video_remux_bridge.dart';
import 'ffi/dsp_bindings.dart';
import 'theme/atelier_theme.dart';
import 'theme/editorial_assets.dart';
import 'theme/theme_controller.dart';
import 'widgets/acoustic_stage_panel.dart';
import 'widgets/ai_restoration_sheet.dart';
import 'widgets/editorial_components.dart';
import 'widgets/gold_chrome.dart';
import 'widgets/studio_editing_deck.dart';
import 'widgets/studio_export_sheet.dart';
import 'widgets/studio_library_tab.dart';
import 'widgets/studio_settings_sheet.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const EnvoiceApp());
}

/// ENvoice — Native 48 kHz Android Voiceover Studio.
///
/// Built on an isolated C++20 8-stage DSP + Oboe 1.11.2 audio engine, zero-FFmpeg
/// lossless MP4 video remuxing, and optional Colab T4 6-stage AI broadcast
/// restoration, styled in the dual-theme VELVET EDITORIAL (Light) and
/// VELVET NOIR (Dark) design language.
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
          themeMode: _themeController.themeMode,
          theme: AtelierTheme.light(),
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

  void _switchToStudio() {
    if (_tabIndex != 0) {
      setState(() {
        _tabIndex = 0;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;
    final SystemUiOverlayStyle overlayStyle =
        StudioThemeController.overlayStyleFor(isDark: pal.isDark);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: ListenableBuilder(
        listenable: _studio,
        builder: (BuildContext context, _) {
          final bool canQuickExport =
              _studio.isLoaded && !_studio.isRecording && !_studio.isBusy;

          return Scaffold(
            appBar: AppBar(
              title: Row(
                children: <Widget>[
                  const AtelierBrandMark(size: 34, radius: 8),
                  const SizedBox(width: 11),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'ENvoice',
                        style: AtelierTypography.wordmark(pal),
                      ),
                      Text(
                        _tabIndex == 0
                            ? '48 kHz studio & 8-stage DSP'
                            : 'Local vault, AI masters & exports',
                        style: TextStyle(
                          fontSize: 11,
                          color: pal.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              actions: <Widget>[
                if (canQuickExport)
                  IconButton(
                    tooltip: 'Export Master',
                    onPressed: () {
                      unawaited(HapticFeedback.lightImpact());
                      unawaited(
                        showStudioExportSheet(context, controller: _studio),
                      );
                    },
                    icon: Icon(
                      Icons.ios_share_rounded,
                      color: pal.isDark ? pal.goldMid : pal.crimsonAccent,
                    ),
                  ),
                IconButton(
                  tooltip: 'Studio Settings & Diagnostics',
                  onPressed: () {
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(
                      showStudioSettingsSheet(
                        context,
                        themeController: widget.themeController,
                      ),
                    );
                  },
                  icon: Icon(Icons.tune_rounded, color: pal.textPrimary),
                ),
              ],
            ),
            body: SafeArea(
              child: IndexedStack(
                index: _tabIndex,
                children: <Widget>[
                  StudioWorkbenchView(controller: _studio),
                  StudioLibraryTab(
                    controller: _studio,
                    onOpenedInStudio: _switchToStudio,
                  ),
                ],
              ),
            ),
            bottomNavigationBar: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: pal.borderSubtle),
                ),
              ),
              child: NavigationBar(
                selectedIndex: _tabIndex,
                onDestinationSelected: (int idx) {
                  unawaited(HapticFeedback.selectionClick());
                  setState(() {
                    _tabIndex = idx;
                  });
                },
                destinations: const <NavigationDestination>[
                  NavigationDestination(
                    icon: Icon(Icons.graphic_eq_rounded),
                    label: 'Studio',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.library_music_outlined),
                    selectedIcon: Icon(Icons.library_music_rounded),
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

/// Primary ENvoice Studio Tab combining the Acoustic Stage, Cloud AI Banner,
/// Editorial 4-Tab Processing Rack, and Master Export card.
class StudioWorkbenchView extends StatelessWidget {
  const StudioWorkbenchView({
    required this.controller,
    super.key,
  });

  final StudioAudioController controller;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;

    return ListView(
      key: const PageStorageKey<String>('studio_workbench_scroll'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: <Widget>[
        if (controller.lastError != null) ...<Widget>[
          _ErrorBanner(
            message: controller.lastError!,
            onDismiss: controller.clearError,
          ),
          const SizedBox(height: 12),
        ],
        AcousticStagePanel(controller: controller),
        const SizedBox(height: 14),
        _buildCloudAiBanner(context, pal),
        const SizedBox(height: 18),
        StudioEditingDeck(controller: controller),
        const SizedBox(height: 16),
        _buildExportCard(context, pal),
      ],
    );
  }

  Widget _buildCloudAiBanner(BuildContext context, AtelierPalette pal) {
    final bool canLaunch =
        controller.isLoaded && !controller.isRecording && !controller.isBusy;

    return VelvetCard(
      highlighted: controller.hasAiComparison,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              EditorialFeatureThumbnail(
                asset: EditorialAsset.aiBroadcastMaster,
                width: 62,
                height: 48,
                radius: 8,
                active: controller.hasAiComparison,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'AI Broadcast Restore',
                      style: AtelierTypography.editorialHeadline(
                        pal,
                        size: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      controller.hasAiComparison
                          ? (controller.isViewingAiMaster
                              ? 'Auditioning 48 kHz AI master'
                              : 'Auditioning pre-AI original take')
                          : 'De-click, MossFormer2 & reference mastering',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: controller.hasAiComparison
                            ? pal.goldText
                            : pal.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: canLaunch
                    ? () {
                        unawaited(HapticFeedback.lightImpact());
                        unawaited(
                          showAiRestorationSheet(
                            context,
                            controller: controller,
                          ),
                        );
                      }
                    : null,
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  minimumSize: const Size(0, 38),
                ),
                child: Text(
                  controller.hasAiComparison ? 'Re-Run' : 'Enhance',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          if (controller.hasAiComparison) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: GoldPillChip(
                    label: 'Original Take',
                    icon: Icons.mic_none_rounded,
                    selected: !controller.isViewingAiMaster,
                    onTap: () {
                      if (controller.isViewingAiMaster) {
                        unawaited(controller.toggleAiOriginalComparison());
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GoldPillChip(
                    label: 'AI Master',
                    icon: Icons.auto_awesome_rounded,
                    selected: controller.isViewingAiMaster,
                    onTap: () {
                      if (!controller.isViewingAiMaster) {
                        unawaited(controller.toggleAiOriginalComparison());
                      }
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

  Widget _buildExportCard(BuildContext context, AtelierPalette pal) {
    final AtelierExportReport? wavRep = controller.lastWavExport;
    final VideoRemuxReport? vidRep = controller.lastVideoExport;
    final SavedPublicFileReport? publicWav = controller.lastPublicWavSave;
    final SavedPublicFileReport? publicVid = controller.lastPublicVideoSave;
    final String? latestSharePath =
        vidRep?.outputMp4Path ?? wavRep?.outputPath;
    final bool canExport =
        controller.isLoaded && !controller.isBusy && !controller.isRecording;

    return VelvetCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          EditorialSectionHeader(
            title: 'Master Export',
            subtitle: 'Save folder: ${controller.exportDestination.displayName}',
            trailing: EditorialStateBadge(
              label: controller.hasSourceVideo ? 'WAV / MP4' : '48 kHz WAV',
              tone: EditorialBadgeTone.neutral,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: LiquidGoldButton(
                  label: controller.hasSourceVideo
                      ? 'Export WAV or Lossless MP4'
                      : 'Export Studio Master WAV',
                  icon: Icons.ios_share_rounded,
                  onPressed: canExport
                      ? () {
                          unawaited(
                            showStudioExportSheet(
                              context,
                              controller: controller,
                            ),
                          );
                        }
                      : null,
                ),
              ),
              if (latestSharePath != null) ...<Widget>[
                const SizedBox(width: 8),
                IconButton.outlined(
                  tooltip: 'Share Last Export',
                  onPressed: () {
                    unawaited(
                      controller.shareFile(localPath: latestSharePath),
                    );
                  },
                  icon: Icon(
                    Icons.share_rounded,
                    color: pal.isDark ? pal.goldMid : pal.crimsonAccent,
                  ),
                ),
              ],
            ],
          ),
          if (wavRep != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              'Last WAV: ${wavRep.realtimeSpeedX.toStringAsFixed(1)}× · '
              'Peak ${wavRep.outputPeakDbfs.toStringAsFixed(2)} dBFS · '
              'Int. ${wavRep.momentaryLufs.toStringAsFixed(1)} LUFS'
              '${publicWav != null ? ' · ${publicWav.displayLocation}' : ''}',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: AtelierTypography.tabular,
                color: pal.safeEmerald,
              ),
            ),
          ],
          if (vidRep != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              'Last MP4: ${vidRep.videoMime} stream-copied · '
              '${vidRep.audioCodec} ${vidRep.audioBitrateKbps} kbps'
              '${publicVid != null ? ' · ${publicVid.displayLocation}' : ''}',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFeatures: AtelierTypography.tabular,
                color: pal.safeEmerald,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: pal.dangerSoft,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: pal.recordCrimson.withValues(alpha: 0.55)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline_rounded, color: pal.recordCrimson, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, color: pal.textPrimary),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close_rounded, size: 18, color: pal.textSecondary),
          ),
        ],
      ),
    );
  }
}
