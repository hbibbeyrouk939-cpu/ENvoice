import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Locally persisted Colab T4 tunnel connection configuration.
@immutable
final class StudioConnectionConfig {
  const StudioConnectionConfig({
    this.baseUrl = '',
    this.studioPin = defaultStudioPin,
  });

  factory StudioConnectionConfig.fromJson(Map<String, Object?> json) {
    return StudioConnectionConfig(
      baseUrl: (json['base_url'] as String?) ?? '',
      studioPin: (json['studio_pin'] as String?) ?? defaultStudioPin,
    );
  }

  static const String defaultStudioPin = '4829';

  final String baseUrl;
  final String studioPin;

  Map<String, Object?> toJson() => <String, Object?>{
        'base_url': baseUrl,
        'studio_pin': studioPin,
      };
}

/// Live health response from `GET /health` in `backend/server.py`.
@immutable
final class ColabHealthSnapshot {
  const ColabHealthSnapshot({
    required this.healthy,
    required this.service,
    required this.gpuName,
    required this.workerAlive,
    required this.activeJobId,
    required this.queuedJobs,
    required this.pollIntervalSec,
    required this.maxUploadMb,
    required this.latencyMs,
    this.strictAi = true,
    this.broadcastReferenceReady = true,
    this.errorMessage,
  });

  factory ColabHealthSnapshot.fromJson(
    Map<String, Object?> json, {
    required int latencyMs,
  }) {
    final String status = (json['status'] as String?) ?? '';
    return ColabHealthSnapshot(
      healthy: status == 'ok',
      service: (json['service'] as String?) ?? 'unknown',
      gpuName: json['gpu'] as String?,
      workerAlive: (json['worker_alive'] as bool?) ?? false,
      activeJobId: json['active_job_id'] as String?,
      queuedJobs: (json['queued_jobs'] as int?) ?? 0,
      pollIntervalSec: (json['poll_interval_sec'] as int?) ?? 5,
      maxUploadMb: (json['max_upload_mb'] as int?) ?? 500,
      latencyMs: latencyMs,
      strictAi: (json['strict_ai'] as bool?) ?? true,
      broadcastReferenceReady:
          (json['broadcast_reference_ready'] as bool?) ?? true,
    );
  }

  factory ColabHealthSnapshot.error(String message, {int latencyMs = 0}) {
    return ColabHealthSnapshot(
      healthy: false,
      service: 'envoice-ai',
      gpuName: null,
      workerAlive: false,
      activeJobId: null,
      queuedJobs: 0,
      pollIntervalSec: 5,
      maxUploadMb: 0,
      latencyMs: latencyMs,
      errorMessage: message,
    );
  }

  final bool healthy;
  final String service;
  final String? gpuName;
  final bool workerAlive;
  final String? activeJobId;
  final int queuedJobs;
  final int pollIntervalSec;
  final int maxUploadMb;
  final int latencyMs;
  final bool strictAi;
  final bool broadcastReferenceReady;
  final String? errorMessage;
}

/// Manages local Colab tunnel config storage and HTTPS `/health` probing via Dio.
final class ColabHealthClient {
  ColabHealthClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 10),
                sendTimeout: const Duration(seconds: 8),
              ),
            );

  static const String _configFilename = 'studio_config.json';

  /// Broadcasts whenever Colab tunnel URL/PIN is updated across Studio or Vault.
  static final ValueNotifier<int> configRevision = ValueNotifier<int>(0);

  final Dio _dio;

  /// Normalizes and validates the Cloudflare/ngrok HTTPS tunnel URL.
  /// Enforces HTTPS to match `android:usesCleartextTraffic="false"`.
  static String normalizeAndValidateUrl(String rawUrl) {
    final String trimmed = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) {
      throw const FormatException(
        'Enter your Colab trycloudflare.com HTTPS URL first.',
      );
    }
    final Uri? parsed = Uri.tryParse(trimmed);
    if (parsed == null || !parsed.hasScheme || parsed.host.isEmpty) {
      throw const FormatException(
        'Invalid URL format. Example: https://xxxx.trycloudflare.com',
      );
    }
    if (parsed.scheme.toLowerCase() != 'https') {
      throw const FormatException(
        'Only HTTPS tunnel URLs are permitted (Android cleartext traffic is disabled).',
      );
    }
    return trimmed;
  }

  Future<File> _configFile() async {
    final Directory supportDir = await getApplicationSupportDirectory();
    return File(p.join(supportDir.path, _configFilename));
  }

  Future<StudioConnectionConfig> loadConfig() async {
    try {
      final File file = await _configFile();
      if (!file.existsSync()) {
        return const StudioConnectionConfig();
      }
      final String text = await file.readAsString();
      final Object? decoded = jsonDecode(text);
      if (decoded is Map<String, Object?>) {
        return StudioConnectionConfig.fromJson(decoded);
      }
      return const StudioConnectionConfig();
    } on Object {
      return const StudioConnectionConfig();
    }
  }

  Future<void> saveConfig(StudioConnectionConfig config) async {
    final File file = await _configFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(config.toJson()), flush: true);
    configRevision.value++;
  }

  Future<ColabHealthSnapshot> pingHealth({
    required String rawUrl,
    required String studioPin,
  }) async {
    final String normalizedUrl;
    try {
      normalizedUrl = normalizeAndValidateUrl(rawUrl);
    } on FormatException catch (exc) {
      return ColabHealthSnapshot.error(exc.message);
    }

    final Stopwatch sw = Stopwatch()..start();
    try {
      final Response<Object?> response = await _dio.get<Object?>(
        '$normalizedUrl/health',
        options: Options(
          headers: <String, String>{
            'X-Studio-Pin': studioPin.trim(),
            'Accept': 'application/json',
          },
        ),
      );
      sw.stop();

      final Object? body = response.data;
      if (response.statusCode == 200 && body is Map<Object?, Object?>) {
        final Map<String, Object?> typed = <String, Object?>{
          for (final MapEntry<Object?, Object?> entry in body.entries)
            if (entry.key is String) entry.key! as String: entry.value,
        };
        return ColabHealthSnapshot.fromJson(
          typed,
          latencyMs: sw.elapsedMilliseconds,
        );
      }

      return ColabHealthSnapshot.error(
        'Unexpected response (${response.statusCode}) from /health.',
        latencyMs: sw.elapsedMilliseconds,
      );
    } on DioException catch (exc) {
      sw.stop();
      final int? statusCode = exc.response?.statusCode;
      final String statusMsg = exc.response?.statusMessage ?? 'error';
      final String detail = switch (exc.type) {
        DioExceptionType.connectionTimeout => 'Connection timed out (8s).',
        DioExceptionType.receiveTimeout => 'Server response timed out.',
        DioExceptionType.connectionError =>
          'Cannot reach tunnel. Verify Colab cell is running.',
        DioExceptionType.badResponse => 'HTTP $statusCode: $statusMsg',
        _ => exc.message ?? 'Network error.',
      };
      return ColabHealthSnapshot.error(
        detail,
        latencyMs: sw.elapsedMilliseconds,
      );
    } on Object catch (exc) {
      sw.stop();
      return ColabHealthSnapshot.error(
        exc.toString(),
        latencyMs: sw.elapsedMilliseconds,
      );
    }
  }

  void dispose() {
    _dio.close(force: true);
  }
}
