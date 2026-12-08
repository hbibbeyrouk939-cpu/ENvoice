import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/studio_audio_controller.dart';
import 'core/video_remux_bridge.dart';
import 'ffi/dsp_bindings.dart';
import 'theme/atelier_theme.dart';
import 'widgets/acoustic_stage_panel.dart';
import 'widgets/ai_restoration_sheet.dart';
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
/// restoration, draped in a Velvet Crimson & Liquid Gold identity over pure
/// black (`#000000`) in Dark Mode and pure white (`#FFFFFF`) in Light Mode.
class EnvoiceApp extends StatefulWidget {
  const EnvoiceApp({super.key});

  @override
  State<EnvoiceApp> createState() => _EnvoiceAppState();
}

class _EnvoiceAppState extends State<EnvoiceApp> {
  ThemeMode _themeMode = ThemeMode.dark;

  void _toggleTheme() {
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _themeMode =
          _themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ENvoice',
      debugShowCheckedModeBanner: false,
      themeMode: _themeMode,
      theme: AtelierTheme.light(),
      darkTheme: AtelierTheme.dark(),
      home: EnvoiceHomeShell(
        isDark: _themeMode == ThemeMode.dark,
        onToggleTheme: _toggleTheme,
      ),
    );
  }
}

class EnvoiceHomeShell extends StatefulWidget {
  const EnvoiceHomeShell({
    required this.isDark,
    required this.onToggleTheme,
    super.key,
  });

  final bool isDark;
  final VoidCallback onToggleTheme;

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

    return ListenableBuilder(
      listenable: _studio,
      builder: (BuildContext context, _) {
        final bool canQuickExport =
            _studio.isLoaded && !_studio.isRecording && !_studio.isBusy;

        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: <Widget>[
                const AtelierBrandMark(size: 36, radius: 10),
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
                          ? 'Velvet Studio • 48 kHz Oboe & 8-Stage DSP'
                          : 'Local Recordings, AI Masters & Exports',
                      style: TextStyle(
                        fontSize: 10.5,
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
                  icon: Icon(Icons.ios_share_rounded, color: pal.goldBright),
                ),
              IconButton(
                tooltip: 'Studio Settings & Diagnostics',
                onPressed: () {
                  unawaited(HapticFeedback.selectionClick());
                  unawaited(
                    showStudioSettingsSheet(
                      context,
                      isDark: widget.isDark,
                      onToggleTheme: widget.onToggleTheme,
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
          bottomNavigationBar: NavigationBar(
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
                label: 'Library',
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Primary ENvoice Studio Tab combining the Acoustic Stage, Cloud AI Banner,
/// Tactile 4-Tab Editing Deck, and Master Export card.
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
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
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
        const SizedBox(height: 16),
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
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: pal.liquidGoldGradient,
                ),
                child: Icon(
                  Icons.auto_fix_high_rounded,
                  size: 18,
                  color: pal.onGoldInk,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Colab T4 AI Broadcast Restore',
                      style: AtelierTypography.cardTitle(pal),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      controller.hasAiComparison
                          ? (controller.isViewingAiMaster
                              ? 'Auditioning 48 kHz AI Master'
                              : 'Auditioning Pre-AI Original Take')
                          : 'De-Click + MossFormer2 + Resemble + Reference Match',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: controller.hasAiComparison
                            ? pal.goldBright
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
                  minimumSize: Size.zero,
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
                    label: 'AI Broadcast Master',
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
    final bool canExport =
        controller.isLoaded && !controller.isBusy && !controller.isRecording;

    return VelvetCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                'Master Export',
                style: AtelierTypography.cardTitle(pal),
              ),
              Text(
                controller.hasSourceVideo
                    ? 'WAV • LOSSLESS MP4'
                    : '24-BIT / 32-BIT WAV',
                style: AtelierTypography.sectionKicker(pal),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LiquidGoldButton(
            label: controller.hasSourceVideo
                ? 'Export WAV or Lossless MP4'
                : 'Export Studio Master WAV',
            icon: Icons.ios_share_rounded,
            onPressed: canExport
                ? () {
                    unawaited(
                      showStudioExportSheet(context, controller: controller),
                    );
                  }
                : null,
          ),
          if (wavRep != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              'Last WAV: ${wavRep.realtimeSpeedX.toStringAsFixed(1)}× • '
              'Peak ${wavRep.outputPeakDbfs.toStringAsFixed(2)} dBFS • '
              'LUFS ${wavRep.momentaryLufs.toStringAsFixed(1)}',
              style: TextStyle(fontSize: 11.5, color: pal.safeEmerald),
            ),
          ],
          if (vidRep != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              'Last MP4: ${vidRep.videoMime} stream-copied • '
              '${vidRep.audioCodec} ${vidRep.audioBitrateKbps} kbps',
              style: TextStyle(fontSize: 11.5, color: pal.safeEmerald),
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
        color: pal.recordCrimson.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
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
