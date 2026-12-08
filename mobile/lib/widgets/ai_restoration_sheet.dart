import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/colab_ai_client.dart';
import '../core/colab_health_client.dart';
import '../core/studio_audio_controller.dart';
import '../theme/atelier_theme.dart';
import 'gold_chrome.dart';
import 'studio_gold_slider.dart';

/// Opens the Velvet Crimson & Liquid Gold Colab T4 AI Broadcast Restoration
/// bottom sheet for the currently loaded take.
Future<void> showAiRestorationSheet(
  BuildContext context, {
  required StudioAudioController controller,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) {
      return AiRestorationSheet(controller: controller);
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

class AiRestorationSheet extends StatefulWidget {
  const AiRestorationSheet({
    required this.controller,
    super.key,
  });

  final StudioAudioController controller;

  @override
  State<AiRestorationSheet> createState() => _AiRestorationSheetState();
}

class _AiRestorationSheetState extends State<AiRestorationSheet> {
  static const List<(String, String, String)> _pipelineStages =
      <(String, String, String)>[
    ('stage1_declick', '1. Surgical De-Click', 'Paul-L + Silero VAD + De-Plosive'),
    ('stage2_se', '2. Spectral Cleaning', 'MossFormer2_SE_48K'),
    ('stage3_apollo', '3. Codec Rescue', 'Conditional Apollo Restoration'),
    ('stage4_resemble', '4. Studio Mic Warmth', 'Resemble Enhance (nfe=128) + 15% Guard'),
    ('stage5_sr', '5. 48 kHz Air Restore', 'MossFormer2_SR_48K'),
    ('stage6_mastering', '6. Broadcast Mastering', 'VAD Reference Match & -16 LUFS'),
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
    unawaited(_loadAndCheckServer());
  }

  @override
  void dispose() {
    _cancelToken?.cancel('sheet_disposed');
    _urlController.dispose();
    _pinController.dispose();
    _healthClient.dispose();
    _aiClient.dispose();
    super.dispose();
  }

  bool get _isRunning =>
      _phase == _AiRunPhase.uploading ||
      _phase == _AiRunPhase.polling ||
      _phase == _AiRunPhase.downloading;

  Future<void> _loadAndCheckServer() async {
    final StudioConnectionConfig saved = await _healthClient.loadConfig();
    if (!mounted) {
      return;
    }
    _urlController.text = saved.baseUrl;
    _pinController.text = saved.studioPin;
    if (saved.baseUrl.isEmpty) {
      setState(() {
        _showConnectionEditor = true;
      });
      return;
    }
    await _pingServer();
  }

  Future<void> _pingServer() async {
    setState(() {
      _checkingHealth = true;
      _errorText = null;
    });
    final String url = _urlController.text.trim();
    final String pin = _pinController.text.trim().isEmpty
        ? StudioConnectionConfig.defaultStudioPin
        : _pinController.text.trim();

    await _healthClient.saveConfig(
      StudioConnectionConfig(baseUrl: url, studioPin: pin),
    );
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
      final dynamic picker = FilePicker;
      final dynamic picked = await picker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>[
          'wav',
          'mp3',
          'm4a',
          'aac',
          'flac',
          'ogg',
        ],
      );
      if (!mounted || picked == null) {
        return;
      }
      final Object? rawFiles = picked.files;
      if (rawFiles is! List<Object?> || rawFiles.isEmpty) {
        return;
      }
      final Object? firstItem = rawFiles.first;
      if (firstItem == null) {
        return;
      }
      final String? path = (firstItem as dynamic).path as String?;
      if (path != null && path.isNotEmpty) {
        setState(() {
          _referencePath = path;
        });
      }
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
        _errorText = 'Record or import an audio track first.';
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
      // 1. Streaming multipart upload -> POST /jobs (202 Accepted)
      final ColabJobSubmission sub = await _aiClient.submitJob(
        rawBaseUrl: url,
        studioPin: pin,
        audioFilePath: sourceWav,
        referenceFilePath: _referencePath,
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

      // 2. Resilient 5-second polling loop across all 6 isolated GPU stages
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
            throw StateError('Job was cancelled on the Colab server.');
          }
        } on DioException catch (exc) {
          if (_cancelledByUser || exc.type == DioExceptionType.cancel) {
            rethrow;
          }
          // Tolerate up to 3 transient tunnel hiccups before aborting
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

      // 3. Atomic download of 48 kHz AI Broadcast Master WAV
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

      // 4. Load AI master straight into Acoustic Stage with Original<->AI A/B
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
    final AtelierPalette palette = context.atelier;
    final double bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      margin: EdgeInsets.only(bottom: bottomInset),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(
          top: BorderSide(color: palette.goldHairlineStrong, width: 1.2),
        ),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.goldHairlineStrong,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              _buildHeader(palette),
              const SizedBox(height: 14),
              _buildConnectionCard(palette),
              const SizedBox(height: 12),
              if (_errorText != null) ...<Widget>[
                _buildErrorBox(palette, _errorText!),
                const SizedBox(height: 12),
              ],
              if (_isRunning || _phase == _AiRunPhase.completed) ...<Widget>[
                _buildProgressCard(palette),
                const SizedBox(height: 14),
              ] else ...<Widget>[
                _buildReferenceCard(palette),
                const SizedBox(height: 12),
                _buildPipelineOptionsCard(palette),
                const SizedBox(height: 16),
              ],
              _buildFooterActions(palette),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(AtelierPalette pal) {
    return Row(
      children: <Widget>[
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: pal.liquidGoldGradient,
          ),
          child: Icon(
            Icons.auto_fix_high_rounded,
            size: 20,
            color: pal.onGoldInk,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'COLAB T4 CLOUD STUDIO',
                style: AtelierTypography.sectionKicker(pal),
              ),
              const SizedBox(height: 2),
              Text(
                '6-Stage AI Broadcast Restoration',
                style: AtelierTypography.cardTitle(pal),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: _isRunning ? null : () => Navigator.of(context).pop(),
          icon: Icon(Icons.close_rounded, color: pal.textSecondary),
        ),
      ],
    );
  }

  Widget _buildConnectionCard(AtelierPalette pal) {
    final bool healthy = _health?.healthy ?? false;
    final String statusText = _checkingHealth
        ? 'Checking Colab T4 tunnel...'
        : (healthy
            ? 'Connected (${_health!.latencyMs} ms) • ${_health!.gpuName ?? 'GPU'}'
            : (_urlController.text.trim().isEmpty
                ? 'Paste your Colab trycloudflare.com URL'
                : 'Tunnel offline — tap Edit to update URL'));

    return VelvetCard(
      padding: const EdgeInsets.all(14),
      highlighted: healthy,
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
                  color: _checkingHealth
                      ? pal.goldBright
                      : (healthy ? pal.safeEmerald : pal.recordCrimson),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: pal.textPrimary,
                  ),
                ),
              ),
              if (!_isRunning)
                TextButton(
                  onPressed: () {
                    setState(() {
                      _showConnectionEditor = !_showConnectionEditor;
                    });
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: pal.goldMid,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    _showConnectionEditor ? 'Hide' : 'Edit',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          if (_showConnectionEditor && !_isRunning) ...<Widget>[
            const SizedBox(height: 12),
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
                  child: OutlinedButton.icon(
                    onPressed: _checkingHealth
                        ? null
                        : () {
                            unawaited(_pingServer());
                          },
                    icon: const Icon(Icons.bolt_rounded, size: 17),
                    label: const Text('Save & Test'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReferenceCard(AtelierPalette pal) {
    final bool hasRef = _referencePath != null;
    return VelvetCard(
      padding: const EdgeInsets.all(14),
      highlighted: hasRef,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Pro Reference Voice Matching',
                      style: AtelierTypography.cardTitle(pal),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasRef
                          ? p.basename(_referencePath!)
                          : 'Optional: match tonal curve via Silero VAD + FIR',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: hasRef ? pal.goldBright : pal.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasRef)
                IconButton(
                  tooltip: 'Remove reference track',
                  onPressed: () {
                    setState(() {
                      _referencePath = null;
                    });
                  },
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: pal.textSecondary,
                  ),
                )
              else
                OutlinedButton.icon(
                  onPressed: () {
                    unawaited(_pickReferenceTrack());
                  },
                  icon: Icon(
                    Icons.audio_file_outlined,
                    size: 16,
                    color: pal.goldBright,
                  ),
                  label: const Text('Attach'),
                ),
            ],
          ),
          if (hasRef) ...<Widget>[
            const SizedBox(height: 6),
            StudioGoldSlider(
              label: 'Match α',
              subtitle: 'Tonal Blend Strength',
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
          ],
        ],
      ),
    );
  }

  Widget _buildPipelineOptionsCard(AtelierPalette pal) {
    return VelvetCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'AI Restoration Chain',
            style: AtelierTypography.cardTitle(pal),
          ),
          const SizedBox(height: 6),
          _optionSwitch(
            pal,
            title: 'Surgical Mouth-Click & Plosive Removal',
            subtitle: 'Stage 1: Paul-L + Silero VAD + adeclick > 2.2 kHz',
            value: !_options.skipDeclick,
            onChanged: (bool on) => setState(
              () => _options = _options.copyWith(skipDeclick: !on),
            ),
          ),
          _optionSwitch(
            pal,
            title: '48 kHz Air Super-Resolution',
            subtitle: 'Stage 5: MossFormer2_SR_48K studio shimmer',
            value: !_options.skipSr,
            onChanged: (bool on) => setState(
              () => _options = _options.copyWith(skipSr: !on),
            ),
          ),
          _optionSwitch(
            pal,
            title: 'Apollo Codec Artifact Rescue',
            subtitle: 'Stage 3: Enable for compressed WhatsApp / MP3 clips',
            value: _options.enableApollo,
            onChanged: (bool on) => setState(
              () => _options = _options.copyWith(enableApollo: on),
            ),
          ),
          Divider(height: 16, color: pal.goldHairline),
          StudioGoldSlider(
            label: 'Consonant Shield',
            subtitle: 'Stage 2 High-Freq Blend',
            valueText: '${(_options.consonantMix * 100).round()}%',
            value: _options.consonantMix,
            min: 0.0,
            max: 0.35,
            defaultValue: 0.15,
            onChanged: (double v) {
              setState(() {
                _options = _options.copyWith(consonantMix: v);
              });
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                'Target Loudness',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: pal.textPrimary,
                ),
              ),
              const Spacer(),
              GoldPillChip(
                label: '-16 LUFS',
                selected: (_options.targetLufs - (-16.0)).abs() < 0.2,
                onTap: () => setState(
                  () => _options = _options.copyWith(targetLufs: -16.0),
                ),
              ),
              const SizedBox(width: 8),
              GoldPillChip(
                label: '-14 LUFS',
                selected: (_options.targetLufs - (-14.0)).abs() < 0.2,
                onTap: () => setState(
                  () => _options = _options.copyWith(targetLufs: -14.0),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _optionSwitch(
    AtelierPalette pal, {
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: pal.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(fontSize: 10.5, color: pal.textMuted),
                ),
              ],
            ),
          ),
        ),
        Switch(
          value: value,
          onChanged: (bool next) {
            unawaited(HapticFeedback.selectionClick());
            onChanged(next);
          },
        ),
      ],
    );
  }

  Widget _buildProgressCard(AtelierPalette pal) {
    final ColabJobStatus? st = _jobStatus;
    final double barProgress = switch (_phase) {
      _AiRunPhase.uploading => _transferProgress * 0.15,
      _AiRunPhase.polling =>
        0.15 + ((st?.progressPercent ?? 0) / 100.0) * 0.75,
      _AiRunPhase.downloading => 0.90 + _transferProgress * 0.10,
      _AiRunPhase.completed => 1.0,
      _ => 0.0,
    };

    final String phaseHeadline = switch (_phase) {
      _AiRunPhase.uploading =>
        'Uploading 48 kHz take (${(_transferProgress * 100).round()}%)',
      _AiRunPhase.polling => st?.currentStageLabel.isNotEmpty == true
          ? st!.currentStageLabel
          : 'Queued on Colab T4 GPU...',
      _AiRunPhase.downloading =>
        'Downloading 48 kHz Broadcast Master (${(_transferProgress * 100).round()}%)',
      _AiRunPhase.completed =>
        'AI Broadcast Master Loaded in Acoustic Stage!',
      _ => '',
    };

    return VelvetCard(
      highlighted: true,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  phaseHeadline,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: _phase == _AiRunPhase.completed
                        ? pal.safeEmerald
                        : pal.goldBright,
                  ),
                ),
              ),
              Text(
                '${(barProgress * 100).round()}%',
                style: AtelierTypography.meterValue(pal),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: barProgress.clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: pal.goldHairline,
              valueColor: AlwaysStoppedAnimation<Color>(
                _phase == _AiRunPhase.completed
                    ? pal.safeEmerald
                    : pal.goldBright,
              ),
            ),
          ),
          const SizedBox(height: 14),
          for (final (String key, String label, String desc) in _pipelineStages)
            _buildStageRow(pal, key: key, label: label, desc: desc, st: st),
        ],
      ),
    );
  }

  Widget _buildStageRow(
    AtelierPalette pal, {
    required String key,
    required String label,
    required String desc,
    required ColabJobStatus? st,
  }) {
    final bool done = _phase == _AiRunPhase.completed ||
        _phase == _AiRunPhase.downloading ||
        (st?.completedStages.contains(key) ?? false);
    final bool active =
        _phase == _AiRunPhase.polling && st?.currentStage == key && !done;

    final Color iconColor = done
        ? pal.safeEmerald
        : (active ? pal.goldBright : pal.textMuted);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          Icon(
            done
                ? Icons.check_circle_rounded
                : (active
                    ? Icons.motion_photos_on_rounded
                    : Icons.radio_button_unchecked_rounded),
            size: 16,
            color: iconColor,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active || done ? FontWeight.w700 : FontWeight.w500,
                color: active || done ? pal.textPrimary : pal.textSecondary,
              ),
            ),
          ),
          Text(
            desc,
            style: TextStyle(fontSize: 10, color: pal.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBox(AtelierPalette pal, String msg) {
    return Container(
      padding: const EdgeInsets.all(12),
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
              msg,
              style: TextStyle(fontSize: 12, color: pal.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooterActions(AtelierPalette pal) {
    if (_phase == _AiRunPhase.completed) {
      return LiquidGoldButton(
        label: 'Audition AI Master in Stage',
        icon: Icons.headphones_rounded,
        onPressed: () => Navigator.of(context).pop(),
      );
    }

    if (_isRunning) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          foregroundColor: pal.recordCrimson,
          side: BorderSide(color: pal.recordCrimson.withValues(alpha: 0.65)),
        ),
        onPressed: () {
          unawaited(_cancelActiveJob());
        },
        icon: const Icon(Icons.stop_circle_outlined, size: 19),
        label: const Text('Cancel GPU Job'),
      );
    }

    return LiquidGoldButton(
      label: 'Restore on Colab T4 GPU',
      icon: Icons.auto_fix_high_rounded,
      onPressed: () {
        unawaited(_startCloudRestoration());
      },
    );
  }
}
