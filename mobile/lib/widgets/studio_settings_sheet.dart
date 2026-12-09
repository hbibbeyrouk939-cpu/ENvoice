import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/audio_session_guard.dart';
import '../core/colab_health_client.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import '../theme/theme_controller.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';

/// Opens Screen 7 — Studio Settings, Dual-Theme Switcher, Colab Tunnel Config
/// & Native Hardware Diagnostics.
Future<void> showStudioSettingsSheet(
  BuildContext context, {
  required StudioThemeController themeController,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) {
      return StudioSettingsSheet(themeController: themeController);
    },
  );
}

class StudioSettingsSheet extends StatefulWidget {
  const StudioSettingsSheet({
    required this.themeController,
    super.key,
  });

  final StudioThemeController themeController;

  @override
  State<StudioSettingsSheet> createState() => _StudioSettingsSheetState();
}

class _StudioSettingsSheetState extends State<StudioSettingsSheet> {
  final AudioSessionGuard _audioGuard = const AudioSessionGuard();
  final ColabHealthClient _colabClient = ColabHealthClient();
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _pinController = TextEditingController(
    text: StudioConnectionConfig.defaultStudioPin,
  );

  NativeDspProbeResult? _dspProbe;
  AudioDiagnostics? _audioDiag;
  StudioPermissionsSnapshot? _permissions;
  ColabHealthSnapshot? _colabHealth;

  bool _runningChecks = false;
  bool _pingingColab = false;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _urlController.dispose();
    _pinController.dispose();
    _colabClient.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final StudioConnectionConfig saved = await _colabClient.loadConfig();
    if (!mounted) {
      return;
    }
    _urlController.text = saved.baseUrl;
    _pinController.text = saved.studioPin;
    await _runDeviceChecks();
  }

  Future<void> _runDeviceChecks() async {
    setState(() {
      _runningChecks = true;
    });
    final NativeDspProbeResult probe = AtelierDspEngine.probeLibrary();
    final AudioDiagnostics audioDiag = await _audioGuard.enforceMediaMode();
    final StudioPermissionsSnapshot perms =
        await _audioGuard.checkPermissions();

    if (!mounted) {
      return;
    }
    setState(() {
      _dspProbe = probe;
      _audioDiag = audioDiag;
      _permissions = perms;
      _runningChecks = false;
    });
  }

  Future<void> _requestPermissions() async {
    await HapticFeedback.lightImpact();
    final StudioPermissionsSnapshot updated =
        await _audioGuard.requestStudioPermissions();
    if (!mounted) {
      return;
    }
    setState(() {
      _permissions = updated;
    });
    if (updated.anyPermanentlyDenied) {
      await _audioGuard.openSystemSettings();
    }
  }

  Future<void> _saveAndPingColab() async {
    await HapticFeedback.lightImpact();
    setState(() {
      _pingingColab = true;
    });
    final String url = _urlController.text.trim();
    final String pin = _pinController.text.trim().isEmpty
        ? StudioConnectionConfig.defaultStudioPin
        : _pinController.text.trim();

    await _colabClient.saveConfig(
      StudioConnectionConfig(baseUrl: url, studioPin: pin),
    );
    final ColabHealthSnapshot health = await _colabClient.pingHealth(
      rawUrl: url,
      studioPin: pin,
    );

    if (!mounted) {
      return;
    }
    setState(() {
      _colabHealth = health;
      _pingingColab = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette pal = context.atelier;
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bool dspOk = _dspProbe?.passed ?? false;
    final bool audioOk = _audioDiag?.passed ?? false;
    final bool permsOk = _permissions?.allGranted ?? false;
    final bool colabOk = _colabHealth?.healthy ?? false;
    final String oboeTag = (_dspProbe?.hasOboe ?? false) ? 'Active' : 'Host Sim';
    final int stCode = _dspProbe?.selfTestCode ?? -1;
    final String selfTestTag = stCode == 0 ? 'Pass' : 'Fail ($stCode)';

    return Container(
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: pal.scaffoldBg,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AtelierRadius.sheet),
        ),
        border: Border(
          top: BorderSide(color: pal.borderStrong, width: 1.0),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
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
              Row(
                children: <Widget>[
                  const AtelierBrandMark(size: 38, radius: 9),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Settings & Diagnostics',
                          style: AtelierTypography.editorialHeadline(
                            pal,
                            size: 18,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '48 kHz Oboe engine · zero-SCO media routing',
                          style: AtelierTypography.bodyMuted(pal, size: 11.5),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close Settings',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: pal.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              VelvetCard(
                padding: const EdgeInsets.all(14),
                child: ListenableBuilder(
                  listenable: widget.themeController,
                  builder: (BuildContext _, Widget? _) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: <Widget>[
                            Text(
                              'Appearance',
                              style: AtelierTypography.cardTitle(pal),
                            ),
                            EditorialStateBadge(
                              label: pal.isDark
                                  ? 'Velvet Noir'
                                  : 'Velvet Editorial',
                              tone: EditorialBadgeTone.neutral,
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.themeController.label,
                          style: AtelierTypography.bodyMuted(pal, size: 11.5),
                        ),
                        const SizedBox(height: 12),
                        EditorialThemeSelector(
                          currentMode: widget.themeController.themeMode,
                          onChanged: (ThemeMode mode) {
                            unawaited(widget.themeController.setThemeMode(mode));
                          },
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              _buildDiagCard(
                pal,
                title: 'Colab T4 AI Backend',
                statusLabel: _pingingColab
                    ? 'Pinging'
                    : (_colabHealth == null
                        ? 'Standby'
                        : (colabOk ? 'Online' : 'Offline')),
                tone: _pingingColab
                    ? EditorialBadgeTone.warning
                    : (_colabHealth == null
                        ? EditorialBadgeTone.neutral
                        : (colabOk
                            ? EditorialBadgeTone.success
                            : EditorialBadgeTone.error)),
                lines: _colabHealth == null
                    ? const <String>[
                        'Configure your trycloudflare.com HTTPS tunnel URL.',
                      ]
                    : (_colabHealth!.healthy
                        ? <String>[
                            'Connected (${_colabHealth!.latencyMs} ms) · '
                                'GPU: ${_colabHealth!.gpuName ?? 'CPU'}',
                            'Queue: ${_colabHealth!.queuedJobs} · '
                                'Poll interval: ${_colabHealth!.pollIntervalSec}s',
                          ]
                        : <String>[
                            'Unreachable: ${_colabHealth!.errorMessage ?? 'error'}',
                          ]),
                action: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextField(
                      controller: _urlController,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Cloudflare Tunnel HTTPS URL',
                        hintText: 'https://xxxx.trycloudflare.com',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        SizedBox(
                          width: 112,
                          child: TextField(
                            controller: _pinController,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Studio PIN',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: LiquidGoldButton(
                            height: 44,
                            label: 'Save & Ping',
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
                ),
              ),
              const SizedBox(height: 12),
              _buildDiagCard(
                pal,
                title: 'Native C++20 DSP & Oboe 1.11.2',
                statusLabel: _runningChecks && _dspProbe == null
                    ? 'Probing'
                    : (dspOk ? 'Verified' : 'Check'),
                tone: _runningChecks && _dspProbe == null
                    ? EditorialBadgeTone.warning
                    : (dspOk
                        ? EditorialBadgeTone.success
                        : EditorialBadgeTone.error),
                lines: _dspProbe == null
                    ? const <String>['Probing libatelier_dsp.so...']
                    : <String>[
                        'ABI v${_dspProbe!.abiVersion} · '
                            '${_dspProbe!.sampleRateHz} Hz · '
                            'Oboe: $oboeTag',
                        '8-stage self-test: $selfTestTag',
                      ],
                action: OutlinedButton.icon(
                  onPressed: _runningChecks
                      ? null
                      : () {
                          unawaited(_runDeviceChecks());
                        },
                  icon: const Icon(Icons.refresh_rounded, size: 17),
                  label: const Text('Re-run Device Checks'),
                ),
              ),
              const SizedBox(height: 12),
              _buildDiagCard(
                pal,
                title: 'Android 48 kHz Session',
                statusLabel: _runningChecks && _audioDiag == null
                    ? 'Checking'
                    : (audioOk ? 'Locked' : 'Warning'),
                tone: _runningChecks && _audioDiag == null
                    ? EditorialBadgeTone.warning
                    : (audioOk
                        ? EditorialBadgeTone.success
                        : EditorialBadgeTone.warning),
                lines: _audioDiag == null
                    ? const <String>['Configuring AudioManager...']
                    : <String>[
                        'API ${_audioDiag!.apiLevel} · '
                            '${_audioDiag!.audioModeName} '
                            '(SCO banned: ${_audioDiag!.scoBanned ? 'Yes' : 'No'})',
                        'Mic: ${_audioDiag!.preferredInputLabel} · '
                            'Cascade: ${_audioDiag!.inputPresetCascade.join(' → ')}',
                      ],
              ),
              const SizedBox(height: 12),
              _buildDiagCard(
                pal,
                title: 'Studio Permissions',
                statusLabel: _runningChecks && _permissions == null
                    ? 'Checking'
                    : (permsOk ? 'Granted' : 'Required'),
                tone: _runningChecks && _permissions == null
                    ? EditorialBadgeTone.warning
                    : (permsOk
                        ? EditorialBadgeTone.success
                        : EditorialBadgeTone.warning),
                lines: _permissions == null
                    ? const <String>['Checking runtime permissions...']
                    : <String>[
                        'Microphone: ${_permissions!.microphoneGranted ? 'Granted' : 'Required'}',
                        'Notifications: ${_permissions!.notificationsGranted ? 'Granted' : 'Required'}',
                      ],
                action: permsOk
                    ? null
                    : LiquidGoldButton(
                        height: 44,
                        label: 'Grant Mic & Notification Access',
                        icon: Icons.mic_none_rounded,
                        onPressed: () {
                          unawaited(_requestPermissions());
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDiagCard(
    AtelierPalette pal, {
    required String title,
    required String statusLabel,
    required EditorialBadgeTone tone,
    required List<String> lines,
    Widget? action,
  }) {
    return VelvetCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(title, style: AtelierTypography.cardTitle(pal)),
              ),
              const SizedBox(width: 8),
              EditorialStateBadge(label: statusLabel, tone: tone),
            ],
          ),
          const SizedBox(height: 8),
          for (final String line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                line,
                style: AtelierTypography.bodyMuted(pal, size: 12),
              ),
            ),
          if (action != null) ...<Widget>[
            const SizedBox(height: 10),
            action,
          ],
        ],
      ),
    );
  }
}
