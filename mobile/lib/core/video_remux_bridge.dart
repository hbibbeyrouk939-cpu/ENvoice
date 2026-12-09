import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Media track metadata returned by Kotlin `VideoRemuxManager.probeMedia`.
@immutable
final class MediaProbeInfo {
  const MediaProbeInfo({
    required this.path,
    required this.fileSizeBytes,
    required this.hasVideo,
    required this.hasAudio,
    required this.videoMime,
    required this.audioMime,
    required this.width,
    required this.height,
    required this.rotationDegrees,
    required this.isHdr,
    required this.sampleRate,
    required this.channelCount,
    required this.audioBitrateKbps,
    required this.durationMs,
  });

  factory MediaProbeInfo.fromPlatformMap(Map<Object?, Object?> raw) {
    return MediaProbeInfo(
      path: (raw['path'] as String?) ?? '',
      fileSizeBytes: (raw['fileSizeBytes'] as int?) ?? 0,
      hasVideo: (raw['hasVideo'] as bool?) ?? false,
      hasAudio: (raw['hasAudio'] as bool?) ?? false,
      videoMime: raw['videoMime'] as String?,
      audioMime: raw['audioMime'] as String?,
      width: (raw['width'] as int?) ?? 0,
      height: (raw['height'] as int?) ?? 0,
      rotationDegrees: (raw['rotationDegrees'] as int?) ?? 0,
      isHdr: (raw['isHdr'] as bool?) ?? false,
      sampleRate: (raw['sampleRate'] as int?) ?? 0,
      channelCount: (raw['channelCount'] as int?) ?? 0,
      audioBitrateKbps: raw['audioBitrateKbps'] as int?,
      durationMs: (raw['durationMs'] as int?) ?? 0,
    );
  }

  final String path;
  final int fileSizeBytes;
  final bool hasVideo;
  final bool hasAudio;
  final String? videoMime;
  final String? audioMime;
  final int width;
  final int height;
  final int rotationDegrees;
  final bool isHdr;
  final int sampleRate;
  final int channelCount;
  final int? audioBitrateKbps;
  final int durationMs;
}

/// Telemetry returned by Kotlin `VideoRemuxManager.extractAudioToWav48k`.
@immutable
final class AudioExtractionReport {
  const AudioExtractionReport({
    required this.outputWavPath,
    required this.sourceMime,
    required this.sourceSampleRate,
    required this.outputSampleRate,
    required this.outputChannels,
    required this.totalFrames,
    required this.durationSec,
    required this.elapsedMs,
  });

  factory AudioExtractionReport.fromPlatformMap(Map<Object?, Object?> raw) {
    return AudioExtractionReport(
      outputWavPath: (raw['outputWavPath'] as String?) ?? '',
      sourceMime: (raw['sourceMime'] as String?) ?? 'audio/unknown',
      sourceSampleRate: (raw['sourceSampleRate'] as int?) ?? 48000,
      outputSampleRate: (raw['outputSampleRate'] as int?) ?? 48000,
      outputChannels: (raw['outputChannels'] as int?) ?? 1,
      totalFrames: (raw['totalFrames'] as int?) ?? 0,
      durationSec: ((raw['durationSec'] as num?) ?? 0).toDouble(),
      elapsedMs: ((raw['elapsedMs'] as num?) ?? 0).toDouble(),
    );
  }

  final String outputWavPath;
  final String sourceMime;
  final int sourceSampleRate;
  final int outputSampleRate;
  final int outputChannels;
  final int totalFrames;
  final double durationSec;
  final double elapsedMs;
}

/// Telemetry returned by Kotlin `VideoRemuxManager.remuxVideoWithMasteredWav`.
@immutable
final class VideoRemuxReport {
  const VideoRemuxReport({
    required this.outputMp4Path,
    required this.videoMime,
    required this.videoStreamCopiedLosslessly,
    required this.rotationDegrees,
    required this.audioCodec,
    required this.audioSampleRate,
    required this.audioChannels,
    required this.audioBitrateKbps,
    required this.videoPacketsWritten,
    required this.audioPacketsWritten,
    required this.outputSizeBytes,
    required this.elapsedMs,
  });

  factory VideoRemuxReport.fromPlatformMap(Map<Object?, Object?> raw) {
    return VideoRemuxReport(
      outputMp4Path: (raw['outputMp4Path'] as String?) ?? '',
      videoMime: (raw['videoMime'] as String?) ?? 'video/unknown',
      videoStreamCopiedLosslessly:
          (raw['videoStreamCopiedLosslessly'] as bool?) ?? true,
      rotationDegrees: (raw['rotationDegrees'] as int?) ?? 0,
      audioCodec: (raw['audioCodec'] as String?) ?? 'AAC-LC',
      audioSampleRate: (raw['audioSampleRate'] as int?) ?? 48000,
      audioChannels: (raw['audioChannels'] as int?) ?? 2,
      audioBitrateKbps: (raw['audioBitrateKbps'] as int?) ?? 320,
      videoPacketsWritten: (raw['videoPacketsWritten'] as int?) ?? 0,
      audioPacketsWritten: (raw['audioPacketsWritten'] as int?) ?? 0,
      outputSizeBytes: (raw['outputSizeBytes'] as int?) ?? 0,
      elapsedMs: ((raw['elapsedMs'] as num?) ?? 0).toDouble(),
    );
  }

  final String outputMp4Path;
  final String videoMime;
  final bool videoStreamCopiedLosslessly;
  final int rotationDegrees;
  final String audioCodec;
  final int audioSampleRate;
  final int audioChannels;
  final int audioBitrateKbps;
  final int videoPacketsWritten;
  final int audioPacketsWritten;
  final int outputSizeBytes;
  final double elapsedMs;
}

/// Typed Dart bridge over `MethodChannel('com.ateliervoice.studio/video_remux')`.
final class VideoRemuxBridge {
  const VideoRemuxBridge();

  static const MethodChannel _channel = MethodChannel(
    'com.ateliervoice.studio/video_remux',
  );

  Future<MediaProbeInfo> probeMedia(String inputPath) async {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMapMethod<Object?, Object?>(
      'probeMedia',
      <String, Object?>{'inputPath': inputPath},
    );
    if (raw == null) {
      throw StateError('probeMedia returned null response.');
    }
    return MediaProbeInfo.fromPlatformMap(raw);
  }

  Future<AudioExtractionReport> extractAudioToWav48k({
    required String inputPath,
    required String outputWavPath,
  }) async {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMapMethod<Object?, Object?>(
      'extractAudioToWav48k',
      <String, Object?>{
        'inputPath': inputPath,
        'outputWavPath': outputWavPath,
      },
    );
    if (raw == null) {
      throw StateError('extractAudioToWav48k returned null response.');
    }
    return AudioExtractionReport.fromPlatformMap(raw);
  }

  Future<VideoRemuxReport> remuxVideoWithMasteredWav({
    required String sourceVideoPath,
    required String masteredWavPath,
    required String outputMp4Path,
    int audioBitrateKbps = 320,
    bool trimAudioToVideo = false,
  }) async {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMapMethod<Object?, Object?>(
      'remuxVideoWithMasteredWav',
      <String, Object?>{
        'sourceVideoPath': sourceVideoPath,
        'masteredWavPath': masteredWavPath,
        'outputMp4Path': outputMp4Path,
        'audioBitrateKbps': audioBitrateKbps,
        'trimAudioToVideo': trimAudioToVideo,
      },
    );
    if (raw == null) {
      throw StateError('remuxVideoWithMasteredWav returned null response.');
    }
    return VideoRemuxReport.fromPlatformMap(raw);
  }

  Future<void> cancelActiveJob() async {
    try {
      await _channel.invokeMethod<bool>('cancelActiveJob');
    } on Object {
      // Safe no-op if no job is active.
    }
  }
}
