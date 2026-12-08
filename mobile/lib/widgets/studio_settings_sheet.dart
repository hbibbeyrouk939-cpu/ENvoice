import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/audio_session_guard.dart';
import '../core/colab_health_client.dart';
import '../ffi/dsp_bindings.dart';
import '../theme/atelier_theme.dart';
import 'gold_chrome.dart';

/// Opens ENvoice Studio Settings, Colab Tunnel Config & Hardware Diagnostics.
Future<void> showStudioSettingsSheet(
  BuildContext context, {
  required bool isDark,
  required VoidCallback onToggleTheme,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) {
      return StudioSettingsSheet(
        initialIsDark: isDark,
        onToggleTheme: onToggleTheme,
      );
    },
  );
}

class StudioSettingsSheet extends StatefulWidget {
  const StudioSettingsSheet({
    required this.initialIsDark,
    required this.onToggleTheme,
    super.key,
  });

  final bool initialIsDark;
  final VoidCallback onToggleTheme;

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

  late bool _isDark;
  NativeDspProbeResult? _dspProbe;
  AudioDiagnostics? _audioDiag;
  StudioPermissionsSnapshot? _permissions;
  ColabHealthSnapshot? _colabHealth;

  bool _runningChecks = false;
  bool _pingingColab = false;

  @override
  void initState() {
    super.initState();
    _isDark = widget.initialIsDark;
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
    final String oboeTag = (_dspProbe?.hasOboe ?? false) ? 'YES' : 'HOST SIM';
    final int stCode = _dspProbe?.selfTestCode ?? -1;
    final String selfTestTag = stCode == 0 ? 'PASS' : 'FAIL ($stCode)';

    return Container(
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: pal.goldHairlineStrong, width: 1.2),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: pal.goldHairlineStrong,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  const AtelierBrandMark(size: 38, radius: 10),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'ENVOICE SETTINGS & DIAGNOSTICS',
                          style: AtelierTypography.sectionKicker(pal),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '48 kHz ARM64 • 16 KB ELF • Zero SCO',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: pal.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: pal.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              VelvetCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Pure Black OLED Dark Mode',
                    style: AtelierTypography.cardTitle(pal),
                  ),
                  subtitle: Text(
                    _isDark
                        ? 'Pure #000000 velvet studio theme'
                        : 'Pure #FFFFFF crisp daylight theme',
                    style: TextStyle(fontSize: 11, color: pal.textSecondary),
                  ),
                  value: _isDark,
                  onChanged: (bool next) {
                    setState(() => _isDark = next);
                    widget.onToggleTheme();
                  },
                ),
              ),
              const SizedBox(height: 12),
              _buildDiagCard(
                pal,
                title: 'Colab T4 AI Backend (/health)',
                passed: colabOk,
                pending: _pingingColab,
                lines: _colabHealth == null
                    ? const <String>[
                        'Configure your trycloudflare.com HTTPS tunnel URL.',
                      ]
                    : (_colabHealth!.healthy
                        ? <String>[
                            'Connected (${_colabHealth!.latencyMs} ms) • '
                                'GPU: ${_colabHealth!.gpuName ?? 'CPU'}',
                            'Queue: ${_colabHealth!.queuedJobs} • '
                                'Poll: ${_colabHealth!.pollIntervalSec}s',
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
                passed: dspOk,
                pending: _runningChecks && _dspProbe == null,
                lines: _dspProbe == null
                    ? const <String>['Probing libatelier_dsp.so...']
                    : <String>[
                        'ABI v${_dspProbe!.abiVersion} • '
                            '${_dspProbe!.sampleRateHz} Hz • '
                            'Oboe: $oboeTag',
                        '8-Stage Self-Test: $selfTestTag',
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
                title: 'Android 48 kHz Session (MODE_NORMAL)',
                passed: audioOk,
                pending: _runningChecks && _audioDiag == null,
                lines: _audioDiag == null
                    ? const <String>['Configuring AudioManager...']
                    : <String>[
                        'API ${_audioDiag!.apiLevel} • '
                            '${_audioDiag!.audioModeName} '
                            '(SCO Banned: ${_audioDiag!.scoBanned ? 'YES' : 'NO'})',
                        'Mic: ${_audioDiag!.preferredInputLabel} • '
                            'Cascade: ${_audioDiag!.inputPresetCascade.join(' → ')}',
                      ],
              ),
              const SizedBox(height: 12),
              _buildDiagCard(
                pal,
                title: 'Studio Permissions',
                passed: permsOk,
                pending: _runningChecks && _permissions == null,
                lines: _permissions == null
                    ? const <String>['Checking permissions...']
                    : <String>[
                        'Microphone: ${_permissions!.microphoneGranted ? 'GRANTED' : 'REQUIRED'}',
                        'Notifications: ${_permissions!.notificationsGranted ? 'GRANTED' : 'REQUIRED'}',
                      ],
                action: permsOk
                    ? null
                    : LiquidGoldButton(
                        height: 44,
                        label: 'Grant Mic & Notification Access',
                        icon: Icons.mic_rounded,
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
    required bool passed,
    required bool pending,
    required List<String> lines,
    Widget? action,
  }) {
    final Color statusColor = pending
        ? pal.goldBright
        : (passed ? pal.safeEmerald : pal.recordCrimson);

    return VelvetCard(
      padding: const EdgeInsets.all(14),
      highlighted: passed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                pending
                    ? Icons.hourglass_top_rounded
                    : (passed
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded),
                color: statusColor,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(title, style: AtelierTypography.cardTitle(pal)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final String line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text(
                line,
                style: TextStyle(fontSize: 12, color: pal.textSecondary),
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
