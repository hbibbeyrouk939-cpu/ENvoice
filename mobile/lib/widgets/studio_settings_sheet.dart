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

/// Opens Dark Engineering Studio Hardware Diagnostics & Colab Server Configuration.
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
    final String oboeTag =
        (_dspProbe?.hasOboe ?? false) ? 'OBOE 1.11.2' : 'HOST SIM';
    final int stCode = _dspProbe?.selfTestCode ?? -1;

    return Container(
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: pal.panel,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AtelierRadius.sheet),
        ),
        border: Border(top: BorderSide(color: pal.hairlineStrong)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.86,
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
                  const AtelierBrandMark(size: 32, radius: 9),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'System & Audio Diagnostics',
                          style: AtelierTypography.editorialHeadline(
                            pal,
                            size: 16,
                          ),
                        ),
                        Text(
                          '48 kHz C++20 ABI · Zero-SCO Media Routing',
                          style: AtelierTypography.timecode(pal, size: 10.5),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(
                      Icons.close_rounded,
                      size: 18,
                      color: pal.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildDiagPanel(
                pal,
                title: 'Colab T4 AI Server',
                badge: _pingingColab
                    ? 'PROBING'
                    : (_colabHealth == null
                        ? 'STANDBY'
                        : (colabOk ? 'T4 ONLINE' : 'OFFLINE')),
                tone: _pingingColab
                    ? EditorialBadgeTone.warning
                    : (colabOk
                        ? EditorialBadgeTone.success
                        : EditorialBadgeTone.neutral),
                lines: _colabHealth == null
                    ? const <String>['Paste trycloudflare.com HTTPS tunnel URL.']
                    : (_colabHealth!.healthy
                        ? <String>[
                            'Latency ${_colabHealth!.latencyMs} ms · GPU: ${_colabHealth!.gpuName ?? 'CPU'}',
                            'Strict AI: ${_colabHealth!.strictAi ? 'ENFORCED' : 'OFF'} · Queue: ${_colabHealth!.queuedJobs}',
                          ]
                        : <String>[
                            'Error: ${_colabHealth!.errorMessage ?? 'unreachable'}',
                          ]),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TextField(
                      controller: _urlController,
                      keyboardType: TextInputType.url,
                      style: AtelierTypography.meterValue(pal, size: 12),
                      decoration: const InputDecoration(
                        labelText: 'Cloudflare HTTPS URL',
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
                            controller: _pinController,
                            keyboardType: TextInputType.number,
                            style: AtelierTypography.meterValue(pal, size: 12),
                            decoration: const InputDecoration(
                              labelText: 'Studio PIN',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: LiquidGoldButton(
                            height: 40,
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
              const SizedBox(height: 10),
              _buildDiagPanel(
                pal,
                title: 'C++20 Native DSP Engine',
                badge: dspOk ? 'PASS' : 'CHECK',
                tone: dspOk
                    ? EditorialBadgeTone.success
                    : EditorialBadgeTone.warning,
                lines: _dspProbe == null
                    ? const <String>['Probing libatelier_dsp.so...']
                    : <String>[
                        'ABI v${_dspProbe!.abiVersion} · ${_dspProbe!.sampleRateHz} Hz · $oboeTag',
                        'Self-Test (Unity + Broadcast + Pause Guard): ${stCode == 0 ? 'PASS (0)' : 'CODE $stCode'}',
                      ],
                child: LiquidGoldButton(
                  height: 38,
                  secondary: true,
                  label: 'Re-Run Hardware Probe',
                  icon: Icons.refresh_rounded,
                  onPressed: _runningChecks
                      ? null
                      : () {
                          unawaited(_runDeviceChecks());
                        },
                ),
              ),
              const SizedBox(height: 10),
              _buildDiagPanel(
                pal,
                title: 'Android Audio Session Routing',
                badge: audioOk ? 'LOCKED' : 'CHECK',
                tone: audioOk
                    ? EditorialBadgeTone.success
                    : EditorialBadgeTone.warning,
                lines: _audioDiag == null
                    ? const <String>['Checking AudioManager...']
                    : <String>[
                        'API ${_audioDiag!.apiLevel} · ${_audioDiag!.audioModeName} · SCO Banned: ${_audioDiag!.scoBanned}',
                        'Input: ${_audioDiag!.preferredInputLabel} · Cascade: ${_audioDiag!.inputPresetCascade.join('→')}',
                      ],
              ),
              const SizedBox(height: 10),
              _buildDiagPanel(
                pal,
                title: 'Permissions',
                badge: permsOk ? 'GRANTED' : 'REQUIRED',
                tone: permsOk
                    ? EditorialBadgeTone.success
                    : EditorialBadgeTone.warning,
                lines: _permissions == null
                    ? const <String>['Checking runtime permissions...']
                    : <String>[
                        'Microphone: ${_permissions!.microphoneGranted ? 'GRANTED' : 'REQUIRED'} · '
                            'Notifications: ${_permissions!.notificationsGranted ? 'GRANTED' : 'REQUIRED'}',
                      ],
                child: permsOk
                    ? null
                    : LiquidGoldButton(
                        height: 38,
                        label: 'Grant Microphone & Notifications',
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

  Widget _buildDiagPanel(
    AtelierPalette pal, {
    required String title,
    required String badge,
    required EditorialBadgeTone tone,
    required List<String> lines,
    Widget? child,
  }) {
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
            children: <Widget>[
              Expanded(
                child: Text(title, style: AtelierTypography.cardTitle(pal)),
              ),
              EditorialStateBadge(label: badge, tone: tone),
            ],
          ),
          const SizedBox(height: 6),
          for (final String line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                line,
                style: AtelierTypography.timecode(pal, size: 11.0),
              ),
            ),
          if (child != null) ...<Widget>[
            const SizedBox(height: 10),
            child,
          ],
        ],
      ),
    );
  }
}
