import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path_pkg;

import '../core/colab_ai_client.dart';
import '../core/colab_health_client.dart';
import '../core/studio_audio_controller.dart';
import '../core/studio_media_picker.dart';
import '../theme/atelier_theme.dart';
import 'editorial_components.dart';
import 'gold_chrome.dart';
import 'studio_gold_slider.dart';

/// Opens the AI Broadcast Restoration panel inside a modal bottom sheet if requested.
Future<void> showAiRestorationSheet(
  BuildContext context, {
  required StudioAudioController controller,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext ctx) {
      final AtelierPalette pal = ctx.atelier;
      return Container(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 12,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
        ),
        decoration: BoxDecoration(
          color: pal.panel,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AtelierRadius.sheet),
          ),
          border: Border(top: BorderSide(color: pal.hairlineStrong)),
        ),
        child: SingleChildScrollView(
          child: AiRestorationSheet(
            controller: controller,
            embedded: false,
          ),
        ),
      );
    },
  );
}

enum _AiRunPhase {
  idle,
  uploading,
  polling,
  downloading,
  completed,
  failed,
}

/// Inline & modal AI Broadcast Restoration + Broadcast Reference Matching panel.
class AiRestorationSheet extends StatefulWidget {
  const AiRestorationSheet({
    required this.controller,
    this.embedded = true,
    super.key,
  });

  final StudioAudioController controller;
  final bool embedded;

  @override
  State<AiRestorationSheet> createState() => _AiRestorationSheetState();
}

class _AiRestorationSheetState extends State<AiRestorationSheet> {
  static const List<(String, String, String)> _pipelineStages =
      <(String, String, String)>[
    ('stage1_declick', 'Stage 1 · De-Click & Plosive', 'PaulL_SileroVAD_DeClick'),
    ('stage2_se', 'Stage 2 · Spectral Denoise', 'MossFormer2_SE_48K'),
    ('stage3_apollo', 'Stage 3 · Codec Rescue', 'Apollo (JusperLee/Apollo)'),
    ('stage4_resemble', 'Stage 4 · Condenser Warmth', 'ResembleEnhance (nfe=128)'),
    ('stage5_sr', 'Stage 5 · 48 kHz Air Restore', 'MossFormer2_SR_48K'),
    (
      'stage6_mastering',
      'Stage 6 · Reference LTAS & Master',
      'BroadcastReferenceMastering_48K_24bit',
    ),
  ];

  final ColabHealthClient _healthClient = ColabHealthClient();
  final ColabAiClient _aiClient = ColabAiClient();
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _pinController = TextEditingController(
    text: StudioConnectionConfig.defaultStudioPin,
  );

  ColabHealthSnapshot? _health;
  bool _checkingHealth = false;
  bool _showConnectionEditor = false;

  ColabAiJobOptions _options = const ColabAiJobOptions();
  String? _referencePath;

  _AiRunPhase _phase = _AiRunPhase.idle;
  double _transferProgress = 0.0;
  String? _activeJobId;
  ColabJobStatus? _jobStatus;
  String? _errorText;
  CancelToken? _cancelToken;
  bool _cancelledByUser = false;

  @override
  void initState() {
    super.initState();
    ColabHealthClient.configRevision.addListener(_onExternalConfigChanged);
    unawaited(_loadAndCheckServer());
  }

  @override
  void dispose() {
    ColabHealthClient.configRevision.removeListener(_onExternalConfigChanged);
    _cancelToken?.cancel('panel_disposed');
    _urlController.dispose();
    _pinController.dispose();
    _healthClient.dispose();
    _aiClient.dispose();
    super.dispose();
  }

  void _onExternalConfigChanged() {
    if (!_isRunning) {
      unawaited(_loadAndCheckServer());
    }
  }

  bool get _isRunning =>
      _phase == _AiRunPhase.uploading ||
      _phase == _AiRunPhase.polling ||
      _phase == _AiRunPhase.downloading;

  bool get _declickAndAirEnabled =>
      !_options.skipDeclick && !_options.skipSr;

  Future<void> _loadAndCheckServer() async {
    final StudioConnectionConfig saved = await _healthClient.loadConfig();
    if (!mounted) {
      return;
    }
    _urlController.text = saved.baseUrl;
    _pinController.text = saved.studioPin;
    if (saved.baseUrl.isEmpty) {
      setState(() {
        _health = null;
      });
      return;
    }
    await _pingServer(persist: false);
  }

  Future<void> _pingServer({bool persist = true}) async {
    setState(() {
      _checkingHealth = true;
      _errorText = null;
    });
    final String url = _urlController.text.trim();
    final String pin = _pinController.text.trim().isEmpty
        ? StudioConnectionConfig.defaultStudioPin
        : _pinController.text.trim();

    if (persist) {
      await _healthClient.saveConfig(
        StudioConnectionConfig(baseUrl: url, studioPin: pin),
      );
    }
    final ColabHealthSnapshot snap = await _healthClient.pingHealth(
      rawUrl: url,
      studioPin: pin,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _health = snap;
      _checkingHealth = false;
      if (snap.healthy) {
        _showConnectionEditor = false;
      }
    });
  }

  Future<void> _pickReferenceTrack() async {
    await HapticFeedback.selectionClick();
    try {
      const StudioMediaPicker picker = NativeStudioMediaPicker();
      final String? path = await picker.pickMediaPath(
        mimeTypes: const <String>['audio/*'],
        allowedExtensions: const <String>[
          'wav',
          'mp3',
          'm4a',
          'aac',
          'flac',
          'ogg',
        ],
      );
      if (!mounted || path == null || path.isEmpty) {
        return;
      }
      setState(() {
        _referencePath = path;
        _options = _options.copyWith(matchReference: true);
      });
    } on Object catch (exc) {
      if (!mounted) {
        return;
      }
      setState(() {
        _errorText = 'Reference picker error: $exc';
      });
    }
  }

  Future<void> _startCloudRestoration() async {
    final String? sourceWav = widget.controller.aiUploadSourceWavPath;
    if (sourceWav == null) {
      setState(() {
        _errorText = 'Capture or import a track before running AI Master.';
      });
      return;
    }

    final String url = _urlController.text.trim();
    final String pin = _pinController.text.trim().isEmpty
        ? StudioConnectionConfig.defaultStudioPin
        : _pinController.text.trim();

    try {
      ColabHealthClient.normalizeAndValidateUrl(url);
    } on FormatException catch (exc) {
      setState(() {
        _showConnectionEditor = true;
        _errorText = exc.message;
      });
      return;
    }

    await _healthClient.saveConfig(
      StudioConnectionConfig(baseUrl: url, studioPin: pin),
    );

    if (widget.controller.isPlaying) {
      await widget.controller.stopPlayback();
    }

    _cancelToken?.cancel();
    final CancelToken token = CancelToken();
    _cancelToken = token;
    _cancelledByUser = false;

    setState(() {
      _phase = _AiRunPhase.uploading;
      _transferProgress = 0.0;
      _activeJobId = null;
      _jobStatus = null;
      _errorText = null;
    });

    try {
      final ColabJobSubmission sub = await _aiClient.submitJob(
        rawBaseUrl: url,
        studioPin: pin,
        audioFilePath: sourceWav,
        referenceFilePath: _options.matchReference ? _referencePath : null,
        options: _options,
        cancelToken: token,
        onUploadProgress: (double prog) {
          if (mounted) {
            setState(() {
              _transferProgress = prog;
            });
          }
        },
      );

      if (!mounted) {
        return;
      }
      setState(() {
        _activeJobId = sub.jobId;
        _phase = _AiRunPhase.polling;
      });

      final int pollSeconds = sub.pollIntervalSec.clamp(3, 15);
      int consecutiveNetErrors = 0;

      while (mounted && !_cancelledByUser) {
        try {
          final ColabJobStatus st = await _aiClient.getJobStatus(
            rawBaseUrl: url,
            studioPin: pin,
            jobId: sub.jobId,
            cancelToken: token,
          );
          consecutiveNetErrors = 0;

          if (!mounted) {
            return;
          }
          setState(() {
            _jobStatus = st;
          });

          if (st.isCompleted) {
            break;
          }
          if (st.isFailed) {
            throw StateError(st.error ?? 'Colab GPU job failed.');
          }
          if (st.isCancelled) {
            throw StateError('Job cancelled on server.');
          }
        } on DioException catch (exc) {
          if (_cancelledByUser || exc.type == DioExceptionType.cancel) {
            rethrow;
          }
          consecutiveNetErrors++;
          if (consecutiveNetErrors >= 3) {
            rethrow;
          }
        }

        await Future<void>.delayed(Duration(seconds: pollSeconds));
      }

      if (!mounted || _cancelledByUser) {
        return;
      }

      setState(() {
        _phase = _AiRunPhase.downloading;
        _transferProgress = 0.0;
      });

      final String destWav = await widget.controller.allocateAiMasterPath();
      await _aiClient.downloadJobOutput(
        rawBaseUrl: url,
        studioPin: pin,
        jobId: sub.jobId,
        destinationPath: destWav,
        cancelToken: token,
        onDownloadProgress: (double prog) {
          if (mounted) {
            setState(() {
              _transferProgress = prog;
            });
          }
        },
      );

      if (!mounted) {
        return;
      }

      await widget.controller.loadAiMasteredTake(masteredWavPath: destWav);
      await HapticFeedback.heavyImpact();

      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _AiRunPhase.completed;
      });
    } on DioException catch (exc) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _cancelledByUser ? _AiRunPhase.idle : _AiRunPhase.failed;
        _errorText =
            _cancelledByUser ? null : ColabAiClient.describeDioError(exc);
      });
    } on Object catch (exc) {
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _cancelledByUser ? _AiRunPhase.idle : _AiRunPhase.failed;
        _errorText = _cancelledByUser ? null : exc.toString();
      });
    }
  }

  Future<void> _cancelActiveJob() async {
    await HapticFeedback.mediumImpact();
    _cancelledByUser = true;
    _cancelToken?.cancel('user_cancelled');
    final String? jid = _activeJobId;
    if (jid != null && jid.isNotEmpty) {
      unawaited(
        _aiClient.cancelJob(
          rawBaseUrl: _urlController.text.trim(),
          studioPin: _pinController.text.trim(),
          jobId: jid,
        ),
      );
    }
    if (mounted) {
      setState(() {
        _phase = _AiRunPhase.idle;
        _activeJobId = null;
        _jobStatus = null;
        _errorText = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AtelierPalette p = context.atelier;
    final bool hasTrack = widget.controller.aiUploadSourceWavPath != null;

    return VelvetCard(
      padding: const EdgeInsets.all(14),
      highlighted: _isRunning || widget.controller.hasAiComparison,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildServerStrip(p),
          if (_showConnectionEditor && !_isRunning) ...<Widget>[
            const SizedBox(height: 10),
            _buildInlineConnectionDrawer(p),
          ],
          if (_errorText != null) ...<Widget>[
            const SizedBox(height: 10),
            _buildErrorBox(p, _errorText!),
          ],
          const SizedBox(height: 12),
          if (_isRunning) ...<Widget>[
            _buildLiveStageProgress(p),
          ] else ...<Widget>[
            LiquidGoldButton(
              label: widget.controller.hasAiComparison
                  ? 'Re-Run Broadcast Reference AI Master'
                  : 'Restore & Match Broadcast Reference',
              icon: Icons.auto_fix_high_rounded,
              onPressed: hasTrack && !widget.controller.isBusy
                  ? () {
                      unawaited(_startCloudRestoration());
                    }
                  : null,
            ),
            const SizedBox(height: 12),
            _buildCleanControls(p),
          ],
        ],
      ),
    );
  }

  Widget _buildServerStrip(AtelierPalette p) {
    final bool healthy = _health?.healthy ?? false;
    final String label = _checkingHealth
        ? 'PROBING COLAB T4...'
        : (healthy
            ? 'T4 ONLINE · ${_health!.latencyMs} ms'
            : (_urlController.text.trim().isEmpty
                ? 'COLAB URL REQUIRED'
                : 'T4 OFFLINE'));

    return Row(
      children: <Widget>[
        EditorialStateBadge(
          label: label,
          tone: _checkingHealth
              ? EditorialBadgeTone.warning
              : (healthy
                  ? EditorialBadgeTone.success
                  : EditorialBadgeTone.neutral),
          icon: healthy ? Icons.bolt_rounded : Icons.cloud_off_rounded,
        ),
        const SizedBox(width: 8),
        if (_health?.gpuName != null)
          Expanded(
            child: Text(
              _health!.gpuName!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AtelierTypography.timecode(p, size: 10.5),
            ),
          )
        else
          const Spacer(),
        if (!_isRunning)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              setState(() {
                _showConnectionEditor = !_showConnectionEditor;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(
                _showConnectionEditor ? 'Close URL' : 'Server URL',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: p.cyan,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildInlineConnectionDrawer(AtelierPalette p) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: p.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            controller: _urlController,
            keyboardType: TextInputType.url,
            style: AtelierTypography.meterValue(p, size: 12),
            decoration: const InputDecoration(
              labelText: 'Colab Cloudflare HTTPS URL',
              hintText: 'https://xxxx.trycloudflare.com',
              isDense: true,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              SizedBox(
                width: 104,
                child: TextField(
                  controller: _pinController,
                  keyboardType: TextInputType.number,
                  style: AtelierTypography.meterValue(p, size: 12),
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
                  secondary: true,
                  label: _checkingHealth ? 'Pinging...' : 'Save & Ping T4',
                  icon: Icons.sensors_rounded,
                  onPressed: _checkingHealth
                      ? null
                      : () {
                          unawaited(_pingServer());
                        },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCleanControls(AtelierPalette p) {
    final bool hasCustomRef = _referencePath != null;
    final bool isReelsLufs = (_options.targetLufs - (-14.0)).abs() < 0.25;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // 1. Loudness target (-16 LUFS Documentary / -14 LUFS Reels)
        Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    'Target Loudness',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                  Text(
                    '-1.0 dBTP True-Peak · 24-bit TPDF',
                    style: AtelierTypography.timecode(p, size: 10.5),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 176,
              child: SlidingSegmentedPill(
                leftLabel: '-16 LUFS',
                rightLabel: '-14 LUFS',
                isRightSelected: isReelsLufs,
                onChanged: (bool reels) {
                  setState(() {
                    _options = _options.copyWith(
                      targetLufs: reels ? -14.0 : -16.0,
                    );
                  });
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Divider(height: 1, color: p.hairline),
        const SizedBox(height: 6),
        // 2. Broadcast Reference Match toggle + Custom Reference Picker
        _buildCompactSwitchRow(
          p,
          title: 'Broadcast Reference Match',
          subtitle: hasCustomRef
              ? 'Custom: ${path_pkg.basename(_referencePath!)}'
              : 'Default: 30-band 48 kHz Studio Condenser LTAS',
          value: _options.matchReference,
          onChanged: (bool on) {
            setState(() {
              _options = _options.copyWith(matchReference: on);
            });
          },
        ),
        if (_options.matchReference) ...<Widget>[
          StudioGoldSlider(
            label: 'Match Strength',
            subtitle: '±6.5 dB min-phase FIR clamp',
            valueText: '${(_options.matchAlpha * 100).round()}%',
            value: _options.matchAlpha,
            min: 0.0,
            max: 1.0,
            defaultValue: 0.75,
            onChanged: (double v) {
              setState(() {
                _options = _options.copyWith(matchAlpha: v);
              });
            },
          ),
          const SizedBox(height: 4),
          Row(
            children: <Widget>[
              GoldPillChip(
                label: hasCustomRef ? 'Change Custom Ref' : 'Custom Ref Audio',
                icon: Icons.audio_file_outlined,
                selected: hasCustomRef,
                onTap: () {
                  unawaited(_pickReferenceTrack());
                },
              ),
              if (hasCustomRef) ...<Widget>[
                const SizedBox(width: 8),
                GoldPillChip(
                  label: 'Use Built-In Profile',
                  icon: Icons.restart_alt_rounded,
                  selected: false,
                  onTap: () {
                    setState(() {
                      _referencePath = null;
                    });
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
        ],
        Divider(height: 1, color: p.hairline),
        const SizedBox(height: 6),
        // 3. De-Click & 48 kHz Air Super-Resolution toggle
        _buildCompactSwitchRow(
          p,
          title: 'De-Click & 48 kHz Air Restore',
          subtitle: 'Paul-L De-Click + Plosive Guard + MossFormer2_SR_48K',
          value: _declickAndAirEnabled,
          onChanged: (bool on) {
            setState(() {
              _options = _options.copyWith(skipDeclick: !on, skipSr: !on);
            });
          },
        ),
        _buildCompactSwitchRow(
          p,
          title: 'Apollo Codec Artifact Rescue',
          subtitle: 'Enable for low-bitrate MP3 or WhatsApp voice notes',
          value: _options.enableApollo,
          onChanged: (bool on) {
            setState(() {
              _options = _options.copyWith(enableApollo: on);
            });
          },
        ),
      ],
    );
  }

  Widget _buildCompactSwitchRow(
    AtelierPalette p, {
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: p.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: p.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: value,
            onChanged: (bool next) {
              unawaited(HapticFeedback.selectionClick());
              onChanged(next);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildLiveStageProgress(AtelierPalette p) {
    final ColabJobStatus? st = _jobStatus;
    final int pct = switch (_phase) {
      _AiRunPhase.uploading => (_transferProgress * 100).round(),
      _AiRunPhase.downloading => (_transferProgress * 100).round(),
      _AiRunPhase.polling => st?.progressPercent ?? 5,
      _ => 100,
    };

    final String activeModel = switch (_phase) {
      _AiRunPhase.uploading => 'HTTPS Multipart Stream → Colab T4',
      _AiRunPhase.downloading => 'Downloading 48 kHz 24-bit WAV Master',
      _AiRunPhase.polling => st?.activeEngine ?? 'MossFormer2_SE_48K',
      _ => 'BroadcastMaster_48K_24bit',
    };

    final String phaseHeadline = switch (_phase) {
      _AiRunPhase.uploading => 'Uploading source track...',
      _AiRunPhase.downloading => 'Fetching mastered 24-bit WAV...',
      _AiRunPhase.polling =>
        st?.currentStageLabel ?? 'Running neural GPU restoration...',
      _ => 'Broadcast Master Ready',
    };

    final Set<String> doneKeys = st?.completedStages ?? const <String>{};
    final String currentKey = st?.currentStage ?? '';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.recessed,
        borderRadius: BorderRadius.circular(AtelierRadius.control),
        border: Border.all(color: p.cyan.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              EditorialStateBadge(
                label: activeModel,
                tone: EditorialBadgeTone.active,
                icon: Icons.memory_rounded,
              ),
              const Spacer(),
              Text(
                '$pct%',
                style: AtelierTypography.meterValue(
                  p,
                  size: 13.0,
                  color: p.cyan,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            phaseHeadline,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.0,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              minHeight: 4,
              value: (pct / 100.0).clamp(0.02, 1.0),
              backgroundColor: p.panel,
              valueColor: AlwaysStoppedAnimation<Color>(p.cyan),
            ),
          ),
          const SizedBox(height: 10),
          for (final (String key, String title, String defaultEngine)
              in _pipelineStages)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2.5),
              child: Row(
                children: <Widget>[
                  Icon(
                    doneKeys.contains(key)
                        ? Icons.check_circle_rounded
                        : (currentKey == key
                            ? Icons.radio_button_checked_rounded
                            : Icons.circle_outlined),
                    size: 13,
                    color: doneKeys.contains(key)
                        ? p.safeEmerald
                        : (currentKey == key ? p.cyan : p.textMuted),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.0,
                        fontWeight: currentKey == key
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: currentKey == key
                            ? p.textPrimary
                            : p.textSecondary,
                      ),
                    ),
                  ),
                  Text(
                    st?.stageEngines[key] ?? defaultEngine,
                    maxLines: 1,
                    style: AtelierTypography.timecode(p, size: 9.5),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 10),
          LiquidGoldButton(
            height: 38,
            danger: true,
            label: 'Cancel GPU Job',
            icon: Icons.stop_rounded,
            onPressed: () {
              unawaited(_cancelActiveJob());
            },
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBox(AtelierPalette p, String message) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: p.dangerSoft,
        borderRadius: BorderRadius.circular(AtelierRadius.chip),
        border: Border.all(color: p.recordRed.withValues(alpha: 0.65)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 16, color: p.recordRed),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: p.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
