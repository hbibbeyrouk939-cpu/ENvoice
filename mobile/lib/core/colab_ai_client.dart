import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'colab_health_client.dart';

/// Configurable Colab T4 6-stage broadcast restoration parameters sent to
/// `POST /jobs` in `backend/server.py`.
@immutable
final class ColabAiJobOptions {
  const ColabAiJobOptions({
    this.preserveStereo = false,
    this.skipDeclick = false,
    this.skipSr = false,
    this.enableApollo = false,
    this.matchReference = true,
    this.strictAi = true,
    this.nfe = 128,
    this.tau = 0.5,
    this.lambd = 0.9,
    this.consonantMix = 0.15,
    this.matchAlpha = 0.75,
    this.targetLufs = -16.0,
    this.truePeak = -1.0,
    this.exportSubtype = 'PCM_24',
  });

  final bool preserveStereo;
  final bool skipDeclick;
  final bool skipSr;
  final bool enableApollo;
  final bool matchReference;
  final bool strictAi;
  final int nfe;
  final double tau;
  final double lambd;
  final double consonantMix;
  final double matchAlpha;
  final double targetLufs;
  final double truePeak;
  final String exportSubtype;

  ColabAiJobOptions copyWith({
    bool? preserveStereo,
    bool? skipDeclick,
    bool? skipSr,
    bool? enableApollo,
    bool? matchReference,
    bool? strictAi,
    int? nfe,
    double? tau,
    double? lambd,
    double? consonantMix,
    double? matchAlpha,
    double? targetLufs,
    double? truePeak,
    String? exportSubtype,
  }) {
    return ColabAiJobOptions(
      preserveStereo: preserveStereo ?? this.preserveStereo,
      skipDeclick: skipDeclick ?? this.skipDeclick,
      skipSr: skipSr ?? this.skipSr,
      enableApollo: enableApollo ?? this.enableApollo,
      matchReference: matchReference ?? this.matchReference,
      strictAi: strictAi ?? this.strictAi,
      nfe: nfe ?? this.nfe,
      tau: tau ?? this.tau,
      lambd: lambd ?? this.lambd,
      consonantMix: consonantMix ?? this.consonantMix,
      matchAlpha: matchAlpha ?? this.matchAlpha,
      targetLufs: targetLufs ?? this.targetLufs,
      truePeak: truePeak ?? this.truePeak,
      exportSubtype: exportSubtype ?? this.exportSubtype,
    );
  }

  Map<String, Object> toFormFields() => <String, Object>{
        'preserve_stereo': preserveStereo,
        'skip_declick': skipDeclick,
        'skip_sr': skipSr,
        'enable_apollo': enableApollo,
        'match_reference': matchReference,
        'strict_ai': strictAi,
        'nfe': nfe,
        'tau': tau,
        'lambd': lambd,
        'consonant_mix': consonantMix,
        'match_alpha': matchAlpha,
        'reference_match_strength': matchAlpha,
        'target_lufs': targetLufs,
        'true_peak': truePeak,
        'export_subtype': exportSubtype,
      };
}

/// Immediate `202 Accepted` response returned by `POST /jobs`.
@immutable
final class ColabJobSubmission {
  const ColabJobSubmission({
    required this.jobId,
    required this.status,
    required this.pollIntervalSec,
    required this.statusUrl,
    required this.downloadUrl,
  });

  factory ColabJobSubmission.fromJson(Map<String, Object?> json) {
    return ColabJobSubmission(
      jobId: (json['job_id'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'queued',
      pollIntervalSec: (json['poll_interval_sec'] as int?) ?? 5,
      statusUrl: (json['status_url'] as String?) ?? '',
      downloadUrl: (json['download_url'] as String?) ?? '',
    );
  }

  final String jobId;
  final String status;
  final int pollIntervalSec;
  final String statusUrl;
  final String downloadUrl;
}

/// Persistent job status snapshot returned by `GET /jobs/{id}/status`.
@immutable
final class ColabJobStatus {
  const ColabJobStatus({
    required this.jobId,
    required this.status,
    required this.currentStage,
    required this.currentStageLabel,
    required this.activeEngine,
    required this.progressPercent,
    required this.inputFilename,
    required this.referenceFilename,
    required this.completedStages,
    required this.stageEngines,
    this.error,
  });

  factory ColabJobStatus.fromJson(Map<String, Object?> json) {
    final Object? rawStages = json['stages'];
    final Set<String> doneKeys = <String>{};
    final Map<String, String> engines = <String, String>{};
    if (rawStages is Map<Object?, Object?>) {
      for (final MapEntry<Object?, Object?> entry in rawStages.entries) {
        final Object? key = entry.key;
        final Object? val = entry.value;
        if (key is String) {
          doneKeys.add(key);
          if (val is Map<Object?, Object?> && val['engine'] is String) {
            engines[key] = val['engine']! as String;
          }
        }
      }
    }

    final String curStage = (json['current_stage'] as String?) ?? 'queued';
    final String explicitEngine = (json['active_engine'] as String?) ?? '';
    final String resolvedEngine = explicitEngine.isNotEmpty
        ? explicitEngine
        : (engines[curStage] ?? _defaultEngineName(curStage));

    return ColabJobStatus(
      jobId: (json['job_id'] as String?) ?? '',
      status: (json['status'] as String?) ?? 'queued',
      currentStage: curStage,
      currentStageLabel: (json['current_stage_label'] as String?) ?? '',
      activeEngine: resolvedEngine,
      progressPercent: ((json['progress_percent'] as num?) ?? 0).round(),
      inputFilename: (json['input_filename'] as String?) ?? '',
      referenceFilename: json['reference_filename'] as String?,
      completedStages: doneKeys,
      stageEngines: engines,
      error: json['error'] as String?,
    );
  }

  static String _defaultEngineName(String stageKey) => switch (stageKey) {
        'stage0_prep' => 'PreConditioner_48K',
        'stage1_declick' => 'PaulL_SileroVAD_DeClick',
        'stage2_se' => 'MossFormer2_SE_48K',
        'stage3_apollo' => 'Apollo (JusperLee/Apollo)',
        'stage4_resemble' => 'ResembleEnhance (nfe=128)',
        'stage5_sr' => 'MossFormer2_SR_48K',
        'stage6_mastering' => 'BroadcastReferenceMastering_48K_24bit',
        'done' => 'BroadcastMaster_48K_24bit',
        _ => 'GPUQueue',
      };

  final String jobId;
  final String status;
  final String currentStage;
  final String currentStageLabel;
  final String activeEngine;
  final int progressPercent;
  final String inputFilename;
  final String? referenceFilename;
  final Set<String> completedStages;
  final Map<String, String> stageEngines;
  final String? error;

  bool get isCompleted => status == 'completed';
  bool get isFailed => status == 'failed';
  bool get isCancelled => status == 'cancelled';
  bool get isTerminal => isCompleted || isFailed || isCancelled;
}

/// Asynchronous Dio REST client for the ENvoice Colab T4 AI Broadcast Backend.
final class ColabAiClient {
  ColabAiClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 15),
                sendTimeout: const Duration(minutes: 5),
                receiveTimeout: const Duration(minutes: 5),
              ),
            );

  final Dio _dio;

  Map<String, String> _headers(String studioPin) => <String, String>{
        'X-Studio-Pin': studioPin.trim(),
        'Accept': 'application/json',
      };

  static Map<String, Object?> _asStringMap(Object? body) {
    if (body is Map<Object?, Object?>) {
      return <String, Object?>{
        for (final MapEntry<Object?, Object?> e in body.entries)
          if (e.key is String) e.key! as String: e.value,
      };
    }
    throw const FormatException('Server returned non-JSON object response.');
  }

  static String describeDioError(DioException exc) {
    if (exc.type == DioExceptionType.cancel) {
      return 'Cancelled by user.';
    }
    final int? code = exc.response?.statusCode;
    final Object? data = exc.response?.data;
    if (data is Map<Object?, Object?> && data['detail'] is String) {
      return 'HTTP $code: ${data['detail']}';
    }
    return switch (exc.type) {
      DioExceptionType.connectionTimeout =>
        'Connection timed out. Verify your Colab cell & tunnel are running.',
      DioExceptionType.sendTimeout =>
        'Upload timed out. Check network speed and try again.',
      DioExceptionType.receiveTimeout =>
        'Server response timed out. Colab tunnel may have paused.',
      DioExceptionType.connectionError =>
        'Cannot reach Colab tunnel. Paste a fresh trycloudflare.com URL.',
      DioExceptionType.badResponse =>
        'Server error HTTP ${code ?? '?'}: ${exc.response?.statusMessage ?? ''}',
      _ => exc.message ?? 'Network error communicating with Colab.',
    };
  }

  /// Streams primary audio (and optional pro reference track) to `POST /jobs`.
  Future<ColabJobSubmission> submitJob({
    required String rawBaseUrl,
    required String studioPin,
    required String audioFilePath,
    String? referenceFilePath,
    ColabAiJobOptions options = const ColabAiJobOptions(),
    void Function(double progress)? onUploadProgress,
    CancelToken? cancelToken,
  }) async {
    final String baseUrl = ColabHealthClient.normalizeAndValidateUrl(rawBaseUrl);
    final File audioFile = File(audioFilePath);
    if (!audioFile.existsSync()) {
      throw StateError('Audio file not found: $audioFilePath');
    }

    final Map<String, Object> fields = options.toFormFields();
    final FormData formData = FormData.fromMap(<String, Object>{
      ...fields,
      'file': await MultipartFile.fromFile(audioFilePath),
      if (referenceFilePath != null &&
          referenceFilePath.isNotEmpty &&
          File(referenceFilePath).existsSync())
        'reference_file': await MultipartFile.fromFile(referenceFilePath),
    });

    final Response<Object?> response = await _dio.post<Object?>(
      '$baseUrl/jobs',
      data: formData,
      cancelToken: cancelToken,
      options: Options(headers: _headers(studioPin)),
      onSendProgress: (int sent, int total) {
        if (onUploadProgress != null && total > 0) {
          onUploadProgress((sent / total).clamp(0.0, 1.0));
        }
      },
    );

    if (response.statusCode != 202 && response.statusCode != 200) {
      throw StateError('Unexpected status ${response.statusCode} from POST /jobs');
    }
    return ColabJobSubmission.fromJson(_asStringMap(response.data));
  }

  /// Polls `GET /jobs/{jobId}/status` for live stage & progress percentage.
  Future<ColabJobStatus> getJobStatus({
    required String rawBaseUrl,
    required String studioPin,
    required String jobId,
    CancelToken? cancelToken,
  }) async {
    final String baseUrl = ColabHealthClient.normalizeAndValidateUrl(rawBaseUrl);
    final Response<Object?> response = await _dio.get<Object?>(
      '$baseUrl/jobs/$jobId/status',
      cancelToken: cancelToken,
      options: Options(
        headers: _headers(studioPin),
        receiveTimeout: const Duration(seconds: 12),
      ),
    );
    return ColabJobStatus.fromJson(_asStringMap(response.data));
  }

  /// Streams `GET /jobs/{jobId}/download` atomically to [destinationPath].
  Future<File> downloadJobOutput({
    required String rawBaseUrl,
    required String studioPin,
    required String jobId,
    required String destinationPath,
    void Function(double progress)? onDownloadProgress,
    CancelToken? cancelToken,
  }) async {
    final String baseUrl = ColabHealthClient.normalizeAndValidateUrl(rawBaseUrl);
    final File destFile = File(destinationPath);
    await destFile.parent.create(recursive: true);
    final File tmpFile = File('$destinationPath.envoice_tmp');
    if (tmpFile.existsSync()) {
      await tmpFile.delete();
    }

    try {
      await _dio.download(
        '$baseUrl/jobs/$jobId/download',
        tmpFile.path,
        cancelToken: cancelToken,
        deleteOnError: true,
        options: Options(
          headers: <String, String>{
            'X-Studio-Pin': studioPin.trim(),
            'Accept': 'audio/wav',
          },
        ),
        onReceiveProgress: (int received, int total) {
          if (onDownloadProgress != null && total > 0) {
            onDownloadProgress((received / total).clamp(0.0, 1.0));
          }
        },
      );

      if (!tmpFile.existsSync() || tmpFile.lengthSync() < 44) {
        throw StateError('Downloaded AI master WAV was empty or corrupted.');
      }

      if (destFile.existsSync()) {
        await destFile.delete();
      }
      return await tmpFile.rename(destinationPath);
    } catch (_) {
      if (tmpFile.existsSync()) {
        await tmpFile.delete();
      }
      rethrow;
    }
  }

  /// Cancels a queued or running GPU job via `DELETE /jobs/{jobId}`.
  Future<void> cancelJob({
    required String rawBaseUrl,
    required String studioPin,
    required String jobId,
    bool purge = false,
  }) async {
    try {
      final String baseUrl =
          ColabHealthClient.normalizeAndValidateUrl(rawBaseUrl);
      await _dio.delete<Object?>(
        '$baseUrl/jobs/$jobId',
        queryParameters: <String, Object>{'purge': purge},
        options: Options(
          headers: _headers(studioPin),
          receiveTimeout: const Duration(seconds: 10),
        ),
      );
    } on Object {
      // Best-effort cancellation if tunnel already dropped.
    }
  }

  void dispose() {
    _dio.close(force: true);
  }
}
