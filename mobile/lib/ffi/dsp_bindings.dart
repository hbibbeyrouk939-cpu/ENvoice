library;

import 'dart:ffi' as ffi;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const String _kDspAssetId = 'package:atelier_voice/ffi/dsp_bindings.dart';

/// Signature vocal style presets (Stage 3, including flagship Broadcast Reference).
enum AtelierStylePreset {
  standard(0, 'Standard'),
  natural(1, 'Natural'),
  thump(2, 'Thump'),
  amped(3, 'Amped'),
  lyric(4, 'Lyric'),
  deep(5, 'Deep'),
  broadcast(6, 'Broadcast Ref');

  const AtelierStylePreset(this.nativeValue, this.displayName);

  final int nativeValue;
  final String displayName;
}

/// Independent Studio Reverb spaces (Stage 7A — Dattorro Diffused Tank).
enum AtelierReverbSpace {
  off(0, 'Off'),
  room(1, 'Room'),
  hall(2, 'Hall'),
  cathedral(3, 'Cathedral');

  const AtelierReverbSpace(this.nativeValue, this.displayName);

  final int nativeValue;
  final String displayName;
}

/// Supported WAV export formats matching `AtelierWavFormat` in `atelier_dsp.h`.
enum AtelierWavFormat {
  pcm16(1, '16-bit PCM'),
  pcm24(2, '24-bit PCM'),
  float32(3, '32-bit Float');

  const AtelierWavFormat(this.nativeValue, this.displayName);

  final int nativeValue;
  final String displayName;
}

/// Opaque native handle for `AtelierDspHandle`.
final class AtelierDspHandle extends ffi.Opaque {}

/// Exact C ABI mirror of `AtelierDspParams` (68 bytes).
final class NativeAtelierDspParams extends ffi.Struct {
  @ffi.Int32()
  external int stylePreset;

  @ffi.Float()
  external double bassDb;

  @ffi.Float()
  external double midsDb;

  @ffi.Float()
  external double trebleDb;

  @ffi.Float()
  external double warmthAmount;

  @ffi.Float()
  external double deesserAmount;

  @ffi.Float()
  external double boostLevel;

  @ffi.Float()
  external double noiseReduction;

  @ffi.Int32()
  external int reverbSpace;

  @ffi.Float()
  external double reverbMix;

  @ffi.Float()
  external double reverbDecay;

  @ffi.Int32()
  external int echoEnabled;

  @ffi.Float()
  external double echoTimeMs;

  @ffi.Float()
  external double echoFeedback;

  @ffi.Float()
  external double echoDuckingDepth;

  @ffi.Float()
  external double echoMix;

  @ffi.Int32()
  external int bypassAll;
}

/// Exact C ABI mirror of `AtelierDspMeters` (24 bytes).
final class NativeAtelierDspMeters extends ffi.Struct {
  @ffi.Float()
  external double inputPeakDbfs;

  @ffi.Float()
  external double outputPeakDbfs;

  @ffi.Float()
  external double rmsDbfs;

  @ffi.Float()
  external double momentaryLufs;

  @ffi.Float()
  external double gainReductionDb;

  @ffi.Int32()
  external int processedBlocks;
}

/// Exact C ABI mirror of `AtelierWavInfo` (32 bytes).
final class NativeAtelierWavInfo extends ffi.Struct {
  @ffi.Int32()
  external int sampleRate;

  @ffi.Int32()
  external int numChannels;

  @ffi.Int32()
  external int bitsPerSample;

  @ffi.Int32()
  external int audioFormat;

  @ffi.Int64()
  external int totalFrames;

  @ffi.Double()
  external double durationSec;
}

/// Exact C ABI mirror of `AtelierExportReport` (56 bytes).
final class NativeAtelierExportReport extends ffi.Struct {
  @ffi.Int64()
  external int inputFrames;

  @ffi.Int64()
  external int outputFrames;

  @ffi.Int32()
  external int sampleRate;

  @ffi.Int32()
  external int numChannels;

  @ffi.Float()
  external double outputPeakDbfs;

  @ffi.Float()
  external double rmsDbfs;

  @ffi.Float()
  external double momentaryLufs;

  @ffi.Float()
  external double maxGainReductionDb;

  @ffi.Double()
  external double elapsedMs;

  @ffi.Double()
  external double realtimeSpeedX;
}

/// Exact C ABI mirror of `AtelierRecordStatus` (48 bytes).
final class NativeAtelierRecordStatus extends ffi.Struct {
  @ffi.Int32()
  external int isRecording;

  @ffi.Int32()
  external int activeInputPreset;

  @ffi.Int32()
  external int fallbackCount;

  @ffi.Int32()
  external int sampleRate;

  @ffi.Int32()
  external int ringOverruns;

  @ffi.Int32()
  external int lastError;

  @ffi.Int64()
  external int capturedFrames;

  @ffi.Float()
  external double inputPeakDbfs;

  @ffi.Float()
  external double inputRmsDbfs;

  @ffi.Double()
  external double durationSec;
}

/// Exact C ABI mirror of `AtelierPlaybackStatus` (80 bytes).
final class NativeAtelierPlaybackStatus extends ffi.Struct {
  @ffi.Int32()
  external int isLoaded;

  @ffi.Int32()
  external int isPlaying;

  @ffi.Int32()
  external int isLooping;

  @ffi.Int32()
  external int sampleRate;

  @ffi.Int32()
  external int numChannels;

  @ffi.Int32()
  external int lastError;

  @ffi.Int64()
  external int positionFrames;

  @ffi.Int64()
  external int totalFrames;

  @ffi.Double()
  external double positionSec;

  @ffi.Double()
  external double durationSec;

  external NativeAtelierDspMeters meters;
}

// =============================================================================
// Direct @Native C ABI Bindings — All 27 Exported Symbols in `libatelier_dsp.so`
// =============================================================================

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_dsp_abi_version', assetId: _kDspAssetId, isLeaf: true)
external int _atelierDspAbiVersion();

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_dsp_sample_rate', assetId: _kDspAssetId, isLeaf: true)
external int _atelierDspSampleRate();

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_dsp_block_frames', assetId: _kDspAssetId, isLeaf: true)
external int _atelierDspBlockFrames();

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_dsp_self_test', assetId: _kDspAssetId, isLeaf: true)
external int _atelierDspSelfTest();

@ffi.Native<ffi.Pointer<AtelierDspHandle> Function(ffi.Int32)>(
  symbol: 'atelier_dsp_create', assetId: _kDspAssetId,
)
external ffi.Pointer<AtelierDspHandle> _atelierDspCreate(int sampleRate);

@ffi.Native<ffi.Void Function(ffi.Pointer<AtelierDspHandle>)>(
  symbol: 'atelier_dsp_destroy', assetId: _kDspAssetId,
)
external void _atelierDspDestroy(ffi.Pointer<AtelierDspHandle> handle);

@ffi.Native<ffi.Void Function(ffi.Pointer<AtelierDspHandle>)>(
  symbol: 'atelier_dsp_reset', assetId: _kDspAssetId,
  isLeaf: true,
)
external void _atelierDspReset(ffi.Pointer<AtelierDspHandle> handle);

@ffi.Native<ffi.Void Function(ffi.Pointer<NativeAtelierDspParams>)>(
  symbol: 'atelier_dsp_default_params', assetId: _kDspAssetId,
  isLeaf: true,
)
external void _atelierDspDefaultParams(
  ffi.Pointer<NativeAtelierDspParams> outParams,
);

@ffi.Native<
    ffi.Int32 Function(
      ffi.Pointer<AtelierDspHandle>,
      ffi.Pointer<NativeAtelierDspParams>,
    )>(symbol: 'atelier_dsp_set_params', assetId: _kDspAssetId, isLeaf: true)
external int _atelierDspSetParams(
  ffi.Pointer<AtelierDspHandle> handle,
  ffi.Pointer<NativeAtelierDspParams> params,
);

@ffi.Native<
    ffi.Int32 Function(
      ffi.Pointer<AtelierDspHandle>,
      ffi.Pointer<ffi.Float>,
      ffi.Pointer<ffi.Float>,
      ffi.Int32,
      ffi.Int32,
    )>(symbol: 'atelier_dsp_process_block', assetId: _kDspAssetId, isLeaf: true)
external int _atelierDspProcessBlock(
  ffi.Pointer<AtelierDspHandle> handle,
  ffi.Pointer<ffi.Float> inputInterleaved,
  ffi.Pointer<ffi.Float> outputInterleaved,
  int numFrames,
  int numChannels,
);

@ffi.Native<
    ffi.Int32 Function(
      ffi.Pointer<AtelierDspHandle>,
      ffi.Pointer<NativeAtelierDspMeters>,
    )>(symbol: 'atelier_dsp_get_meters', assetId: _kDspAssetId, isLeaf: true)
external int _atelierDspGetMeters(
  ffi.Pointer<AtelierDspHandle> handle,
  ffi.Pointer<NativeAtelierDspMeters> outMeters,
);

@ffi.Native<ffi.Float Function(ffi.Pointer<AtelierDspHandle>)>(
  symbol: 'atelier_dsp_get_integrated_lufs',
  assetId: _kDspAssetId,
  isLeaf: true,
)
external double _atelierDspGetIntegratedLufs(
  ffi.Pointer<AtelierDspHandle> handle,
);

@ffi.Native<
    ffi.Int32 Function(
      ffi.Pointer<Utf8>,
      ffi.Pointer<NativeAtelierWavInfo>,
    )>(symbol: 'atelier_dsp_probe_wav', assetId: _kDspAssetId)
external int _atelierDspProbeWav(
  ffi.Pointer<Utf8> wavPath,
  ffi.Pointer<NativeAtelierWavInfo> outInfo,
);

@ffi.Native<
    ffi.Int32 Function(
      ffi.Pointer<Utf8>,
      ffi.Pointer<ffi.Float>,
      ffi.Int32,
      ffi.Pointer<NativeAtelierWavInfo>,
    )>(symbol: 'atelier_dsp_extract_waveform', assetId: _kDspAssetId)
external int _atelierDspExtractWaveform(
  ffi.Pointer<Utf8> wavPath,
  ffi.Pointer<ffi.Float> outPeaks,
  int numBins,
  ffi.Pointer<NativeAtelierWavInfo> outInfo,
);

@ffi.Native<
    ffi.Int32 Function(
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Pointer<NativeAtelierDspParams>,
      ffi.Int32,
      ffi.Int32,
      ffi.Int32,
      ffi.Pointer<NativeAtelierExportReport>,
    )>(symbol: 'atelier_dsp_export_wav', assetId: _kDspAssetId)
external int _atelierDspExportWav(
  ffi.Pointer<Utf8> inputWavPath,
  ffi.Pointer<Utf8> outputWavPath,
  ffi.Pointer<NativeAtelierDspParams> params,
  int outputFormat,
  int forceStereo,
  int extraTailMs,
  ffi.Pointer<NativeAtelierExportReport> outReport,
);

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_audio_has_oboe', assetId: _kDspAssetId, isLeaf: true)
external int _atelierAudioHasOboe();

@ffi.Native<
    ffi.Int32 Function(
      ffi.Pointer<Utf8>,
      ffi.Int32,
      ffi.Pointer<ffi.Int32>,
      ffi.Int32,
      ffi.Int32,
    )>(symbol: 'atelier_recorder_start', assetId: _kDspAssetId)
external int _atelierRecorderStart(
  ffi.Pointer<Utf8> outputWavPath,
  int preferredDeviceId,
  ffi.Pointer<ffi.Int32> presetCascade,
  int cascadeLen,
  int targetSampleRate,
);

@ffi.Native<ffi.Int32 Function(ffi.Pointer<NativeAtelierRecordStatus>)>(
  symbol: 'atelier_recorder_stop', assetId: _kDspAssetId,
)
external int _atelierRecorderStop(
  ffi.Pointer<NativeAtelierRecordStatus> outFinalStatus,
);

@ffi.Native<ffi.Int32 Function(ffi.Pointer<NativeAtelierRecordStatus>)>(
  symbol: 'atelier_recorder_get_status', assetId: _kDspAssetId,
  isLeaf: true,
)
external int _atelierRecorderGetStatus(
  ffi.Pointer<NativeAtelierRecordStatus> outStatus,
);

@ffi.Native<ffi.Int32 Function(ffi.Pointer<Utf8>)>(
  symbol: 'atelier_player_load', assetId: _kDspAssetId,
)
external int _atelierPlayerLoad(ffi.Pointer<Utf8> wavPath);

@ffi.Native<ffi.Int32 Function(ffi.Pointer<NativeAtelierDspParams>)>(
  symbol: 'atelier_player_set_params', assetId: _kDspAssetId,
  isLeaf: true,
)
external int _atelierPlayerSetParams(
  ffi.Pointer<NativeAtelierDspParams> params,
);

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_player_play', assetId: _kDspAssetId)
external int _atelierPlayerPlay();

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_player_pause', assetId: _kDspAssetId)
external int _atelierPlayerPause();

@ffi.Native<ffi.Int32 Function()>(symbol: 'atelier_player_stop', assetId: _kDspAssetId)
external int _atelierPlayerStop();

@ffi.Native<ffi.Int32 Function(ffi.Int64)>(symbol: 'atelier_player_seek_frames', assetId: _kDspAssetId)
external int _atelierPlayerSeekFrames(int targetFrame);

@ffi.Native<ffi.Int32 Function(ffi.Int32)>(
  symbol: 'atelier_player_set_looping', assetId: _kDspAssetId,
  isLeaf: true,
)
external int _atelierPlayerSetLooping(int looping);

@ffi.Native<ffi.Int32 Function(ffi.Pointer<NativeAtelierPlaybackStatus>)>(
  symbol: 'atelier_player_get_status', assetId: _kDspAssetId,
  isLeaf: true,
)
external int _atelierPlayerGetStatus(
  ffi.Pointer<NativeAtelierPlaybackStatus> outStatus,
);

@ffi.Native<ffi.Void Function()>(symbol: 'atelier_player_unload', assetId: _kDspAssetId)
external void _atelierPlayerUnload();

// =============================================================================
// Immutable Dart Models
// =============================================================================

/// Immutable Dart representation of all manual 8-stage studio DSP parameters.
final class AtelierDspParameters {
  const AtelierDspParameters({
    this.stylePreset = AtelierStylePreset.natural,
    this.bassDb = 0.0,
    this.midsDb = 0.0,
    this.trebleDb = 0.0,
    this.warmthAmount = 0.0,
    this.deesserAmount = 0.0,
    this.boostLevel = 0.0,
    this.noiseReduction = 0.0,
    this.reverbSpace = AtelierReverbSpace.off,
    this.reverbMix = 0.0,
    this.reverbDecay = 0.45,
    this.echoEnabled = false,
    this.echoTimeMs = 360.0,
    this.echoFeedback = 0.32,
    this.echoDuckingDepth = 0.75,
    this.echoMix = 0.22,
    this.bypassAll = false,
  });

  /// One-tap flagship Broadcast Reference preset calibrated to the 48 kHz studio profile.
  static const AtelierDspParameters broadcastReference = AtelierDspParameters(
    stylePreset: AtelierStylePreset.broadcast,
    noiseReduction: 0.35,
  );

  final AtelierStylePreset stylePreset;
  final double bassDb;
  final double midsDb;
  final double trebleDb;
  final double warmthAmount;
  final double deesserAmount;
  final double boostLevel;
  final double noiseReduction;
  final AtelierReverbSpace reverbSpace;
  final double reverbMix;
  final double reverbDecay;
  final bool echoEnabled;
  final double echoTimeMs;
  final double echoFeedback;
  final double echoDuckingDepth;
  final double echoMix;
  final bool bypassAll;

  bool get hasSpatialTail =>
      (reverbSpace != AtelierReverbSpace.off && reverbMix > 0.01) ||
      (echoEnabled && echoMix > 0.01);

  AtelierDspParameters copyWith({
    AtelierStylePreset? stylePreset,
    double? bassDb,
    double? midsDb,
    double? trebleDb,
    double? warmthAmount,
    double? deesserAmount,
    double? boostLevel,
    double? noiseReduction,
    AtelierReverbSpace? reverbSpace,
    double? reverbMix,
    double? reverbDecay,
    bool? echoEnabled,
    double? echoTimeMs,
    double? echoFeedback,
    double? echoDuckingDepth,
    double? echoMix,
    bool? bypassAll,
  }) {
    return AtelierDspParameters(
      stylePreset: stylePreset ?? this.stylePreset,
      bassDb: bassDb ?? this.bassDb,
      midsDb: midsDb ?? this.midsDb,
      trebleDb: trebleDb ?? this.trebleDb,
      warmthAmount: warmthAmount ?? this.warmthAmount,
      deesserAmount: deesserAmount ?? this.deesserAmount,
      boostLevel: boostLevel ?? this.boostLevel,
      noiseReduction: noiseReduction ?? this.noiseReduction,
      reverbSpace: reverbSpace ?? this.reverbSpace,
      reverbMix: reverbMix ?? this.reverbMix,
      reverbDecay: reverbDecay ?? this.reverbDecay,
      echoEnabled: echoEnabled ?? this.echoEnabled,
      echoTimeMs: echoTimeMs ?? this.echoTimeMs,
      echoFeedback: echoFeedback ?? this.echoFeedback,
      echoDuckingDepth: echoDuckingDepth ?? this.echoDuckingDepth,
      echoMix: echoMix ?? this.echoMix,
      bypassAll: bypassAll ?? this.bypassAll,
    );
  }

  void writeToNative(NativeAtelierDspParams target) {
    target
      ..stylePreset = stylePreset.nativeValue
      ..bassDb = bassDb
      ..midsDb = midsDb
      ..trebleDb = trebleDb
      ..warmthAmount = warmthAmount
      ..deesserAmount = deesserAmount
      ..boostLevel = boostLevel
      ..noiseReduction = noiseReduction
      ..reverbSpace = reverbSpace.nativeValue
      ..reverbMix = reverbMix
      ..reverbDecay = reverbDecay
      ..echoEnabled = echoEnabled ? 1 : 0
      ..echoTimeMs = echoTimeMs
      ..echoFeedback = echoFeedback
      ..echoDuckingDepth = echoDuckingDepth
      ..echoMix = echoMix
      ..bypassAll = bypassAll ? 1 : 0;
  }
}

/// Immutable real-time meter snapshot returned from `libatelier_dsp.so`.
final class AtelierDspMeterSnapshot {
  const AtelierDspMeterSnapshot({
    required this.inputPeakDbfs,
    required this.outputPeakDbfs,
    required this.rmsDbfs,
    required this.momentaryLufs,
    required this.gainReductionDb,
    required this.processedBlocks,
  });

  const AtelierDspMeterSnapshot.silent()
      : inputPeakDbfs = -120.0,
        outputPeakDbfs = -120.0,
        rmsDbfs = -120.0,
        momentaryLufs = -120.0,
        gainReductionDb = 0.0,
        processedBlocks = 0;

  factory AtelierDspMeterSnapshot.fromNative(NativeAtelierDspMeters m) {
    return AtelierDspMeterSnapshot(
      inputPeakDbfs: m.inputPeakDbfs,
      outputPeakDbfs: m.outputPeakDbfs,
      rmsDbfs: m.rmsDbfs,
      momentaryLufs: m.momentaryLufs,
      gainReductionDb: m.gainReductionDb,
      processedBlocks: m.processedBlocks,
    );
  }

  final double inputPeakDbfs;
  final double outputPeakDbfs;
  final double rmsDbfs;
  final double momentaryLufs;
  final double gainReductionDb;
  final int processedBlocks;
}

/// Startup health probe result for `libatelier_dsp.so`.
final class NativeDspProbeResult {
  const NativeDspProbeResult({
    required this.loaded,
    required this.abiVersion,
    required this.sampleRateHz,
    required this.blockFrames,
    required this.selfTestCode,
    required this.hasOboe,
    this.errorMessage,
  });

  final bool loaded;
  final int abiVersion;
  final int sampleRateHz;
  final int blockFrames;
  final int selfTestCode;
  final bool hasOboe;
  final String? errorMessage;

  bool get passed => loaded && abiVersion == 1 && selfTestCode == 0;
}

/// Decoded WAV header metadata from `atelier_dsp_probe_wav`.
final class AtelierWavInfo {
  const AtelierWavInfo({
    required this.sampleRate,
    required this.numChannels,
    required this.bitsPerSample,
    required this.audioFormat,
    required this.totalFrames,
    required this.durationSec,
  });

  factory AtelierWavInfo.fromNative(NativeAtelierWavInfo n) {
    return AtelierWavInfo(
      sampleRate: n.sampleRate,
      numChannels: n.numChannels,
      bitsPerSample: n.bitsPerSample,
      audioFormat: n.audioFormat,
      totalFrames: n.totalFrames,
      durationSec: n.durationSec,
    );
  }

  final int sampleRate;
  final int numChannels;
  final int bitsPerSample;
  final int audioFormat;
  final int totalFrames;
  final double durationSec;
}

/// Result of `atelier_dsp_extract_waveform` for Flutter CustomPainter rendering.
final class AtelierWaveformData {
  const AtelierWaveformData({
    required this.peaks,
    required this.wavInfo,
  });

  final Float32List peaks;
  final AtelierWavInfo wavInfo;
}

/// Telemetry returned by `atelier_dsp_export_wav` (>50x offline bounce).
final class AtelierExportReport {
  const AtelierExportReport({
    required this.outputPath,
    required this.inputFrames,
    required this.outputFrames,
    required this.sampleRate,
    required this.numChannels,
    required this.outputPeakDbfs,
    required this.rmsDbfs,
    required this.momentaryLufs,
    required this.maxGainReductionDb,
    required this.elapsedMs,
    required this.realtimeSpeedX,
  });

  factory AtelierExportReport.fromNative(
    String outputPath,
    NativeAtelierExportReport r,
  ) {
    return AtelierExportReport(
      outputPath: outputPath,
      inputFrames: r.inputFrames,
      outputFrames: r.outputFrames,
      sampleRate: r.sampleRate,
      numChannels: r.numChannels,
      outputPeakDbfs: r.outputPeakDbfs,
      rmsDbfs: r.rmsDbfs,
      momentaryLufs: r.momentaryLufs,
      maxGainReductionDb: r.maxGainReductionDb,
      elapsedMs: r.elapsedMs,
      realtimeSpeedX: r.realtimeSpeedX,
    );
  }

  final String outputPath;
  final int inputFrames;
  final int outputFrames;
  final int sampleRate;
  final int numChannels;
  final double outputPeakDbfs;
  final double rmsDbfs;
  final double momentaryLufs;
  final double maxGainReductionDb;
  final double elapsedMs;
  final double realtimeSpeedX;
}

/// Live Oboe 48 kHz recorder telemetry snapshot.
final class AtelierRecordStatusSnapshot {
  const AtelierRecordStatusSnapshot({
    required this.isRecording,
    required this.activeInputPreset,
    required this.fallbackCount,
    required this.sampleRate,
    required this.ringOverruns,
    required this.lastError,
    required this.capturedFrames,
    required this.inputPeakDbfs,
    required this.inputRmsDbfs,
    required this.durationSec,
  });

  const AtelierRecordStatusSnapshot.idle()
      : isRecording = false,
        activeInputPreset = 9,
        fallbackCount = 0,
        sampleRate = 48000,
        ringOverruns = 0,
        lastError = 0,
        capturedFrames = 0,
        inputPeakDbfs = -120.0,
        inputRmsDbfs = -120.0,
        durationSec = 0.0;

  factory AtelierRecordStatusSnapshot.fromNative(NativeAtelierRecordStatus s) {
    return AtelierRecordStatusSnapshot(
      isRecording: s.isRecording != 0,
      activeInputPreset: s.activeInputPreset,
      fallbackCount: s.fallbackCount,
      sampleRate: s.sampleRate,
      ringOverruns: s.ringOverruns,
      lastError: s.lastError,
      capturedFrames: s.capturedFrames,
      inputPeakDbfs: s.inputPeakDbfs,
      inputRmsDbfs: s.inputRmsDbfs,
      durationSec: s.durationSec,
    );
  }

  final bool isRecording;
  final int activeInputPreset;
  final int fallbackCount;
  final int sampleRate;
  final int ringOverruns;
  final int lastError;
  final int capturedFrames;
  final double inputPeakDbfs;
  final double inputRmsDbfs;
  final double durationSec;

  String get presetLabel => switch (activeInputPreset) {
        9 => 'UNPROCESSED',
        6 => 'VOICE_RECOGNITION',
        10 => 'VOICE_PERFORMANCE',
        1 => 'GENERIC',
        _ => 'PRESET_$activeInputPreset',
      };
}

/// Live Oboe 48 kHz DSP playback telemetry snapshot.
final class AtelierPlaybackStatusSnapshot {
  const AtelierPlaybackStatusSnapshot({
    required this.isLoaded,
    required this.isPlaying,
    required this.isLooping,
    required this.sampleRate,
    required this.numChannels,
    required this.lastError,
    required this.positionFrames,
    required this.totalFrames,
    required this.positionSec,
    required this.durationSec,
    required this.meters,
  });

  const AtelierPlaybackStatusSnapshot.idle()
      : isLoaded = false,
        isPlaying = false,
        isLooping = false,
        sampleRate = 48000,
        numChannels = 2,
        lastError = 0,
        positionFrames = 0,
        totalFrames = 0,
        positionSec = 0.0,
        durationSec = 0.0,
        meters = const AtelierDspMeterSnapshot.silent();

  factory AtelierPlaybackStatusSnapshot.fromNative(
    NativeAtelierPlaybackStatus s,
  ) {
    return AtelierPlaybackStatusSnapshot(
      isLoaded: s.isLoaded != 0,
      isPlaying: s.isPlaying != 0,
      isLooping: s.isLooping != 0,
      sampleRate: s.sampleRate,
      numChannels: s.numChannels,
      lastError: s.lastError,
      positionFrames: s.positionFrames,
      totalFrames: s.totalFrames,
      positionSec: s.positionSec,
      durationSec: s.durationSec,
      meters: AtelierDspMeterSnapshot.fromNative(s.meters),
    );
  }

  final bool isLoaded;
  final bool isPlaying;
  final bool isLooping;
  final int sampleRate;
  final int numChannels;
  final int lastError;
  final int positionFrames;
  final int totalFrames;
  final double positionSec;
  final double durationSec;
  final AtelierDspMeterSnapshot meters;

  double get progress =>
      totalFrames > 0 ? (positionFrames / totalFrames).clamp(0.0, 1.0) : 0.0;
}

// =============================================================================
// High-Level Memory-Safe Facades: Processor, Offline WAV & Live Oboe Audio
// =============================================================================

/// High-level, memory-safe Dart facade over `libatelier_dsp.so`.
final class AtelierDspEngine {
  AtelierDspEngine({int sampleRate = 48000}) {
    _handle = _atelierDspCreate(sampleRate);
    if (_handle == ffi.nullptr) {
      throw StateError('Failed to allocate native AtelierDspHandle.');
    }
    _paramsPtr = calloc<NativeAtelierDspParams>();
    _metersPtr = calloc<NativeAtelierDspMeters>();
    _atelierDspDefaultParams(_paramsPtr);
  }

  late final ffi.Pointer<AtelierDspHandle> _handle;
  late final ffi.Pointer<NativeAtelierDspParams> _paramsPtr;
  late final ffi.Pointer<NativeAtelierDspMeters> _metersPtr;
  bool _disposed = false;

  /// Verifies that `libatelier_dsp.so` is bundled, 16 KB loaded, and executing C++20 DSP.
  static NativeDspProbeResult probeLibrary() {
    try {
      final int abi = _atelierDspAbiVersion();
      final int sr = _atelierDspSampleRate();
      final int blk = _atelierDspBlockFrames();
      final int testCode = _atelierDspSelfTest();
      final bool oboe = _atelierAudioHasOboe() != 0;
      return NativeDspProbeResult(
        loaded: true,
        abiVersion: abi,
        sampleRateHz: sr,
        blockFrames: blk,
        selfTestCode: testCode,
        hasOboe: oboe,
      );
    } on Object catch (err) {
      return NativeDspProbeResult(
        loaded: false,
        abiVersion: -1,
        sampleRateHz: 0,
        blockFrames: 0,
        selfTestCode: -999,
        hasOboe: false,
        errorMessage: err.toString(),
      );
    }
  }

  static AtelierWavInfo probeWav(String wavPath) {
    final ffi.Pointer<Utf8> pathPtr = wavPath.toNativeUtf8();
    final ffi.Pointer<NativeAtelierWavInfo> infoPtr =
        calloc<NativeAtelierWavInfo>();
    try {
      final int rc = _atelierDspProbeWav(pathPtr, infoPtr);
      if (rc != 0) {
        throw StateError('atelier_dsp_probe_wav failed (code $rc) for $wavPath');
      }
      return AtelierWavInfo.fromNative(infoPtr.ref);
    } finally {
      calloc.free(pathPtr);
      calloc.free(infoPtr);
    }
  }

  /// Extracts normalized waveform peaks on a background isolate (zero UI jank).
  static Future<AtelierWaveformData> extractWaveformAsync(
    String wavPath, {
    int numBins = 96,
  }) {
    return Isolate.run<AtelierWaveformData>(() {
      final ffi.Pointer<Utf8> pathPtr = wavPath.toNativeUtf8();
      final ffi.Pointer<ffi.Float> peaksPtr = calloc<ffi.Float>(numBins);
      final ffi.Pointer<NativeAtelierWavInfo> infoPtr =
          calloc<NativeAtelierWavInfo>();
      try {
        final int rc = _atelierDspExtractWaveform(
          pathPtr,
          peaksPtr,
          numBins,
          infoPtr,
        );
        if (rc != 0) {
          throw StateError('atelier_dsp_extract_waveform failed (code $rc)');
        }
        return AtelierWaveformData(
          peaks: Float32List.fromList(peaksPtr.asTypedList(numBins)),
          wavInfo: AtelierWavInfo.fromNative(infoPtr.ref),
        );
      } finally {
        calloc.free(pathPtr);
        calloc.free(peaksPtr);
        calloc.free(infoPtr);
      }
    });
  }

  /// Runs >50x offline bounce through the exact same C++20 processBlock() on a background isolate.
  static Future<AtelierExportReport> exportWavAsync({
    required String inputWavPath,
    required String outputWavPath,
    required AtelierDspParameters params,
    AtelierWavFormat format = AtelierWavFormat.pcm24,
    bool forceStereo = false,
    int extraTailMs = 0,
  }) {
    return Isolate.run<AtelierExportReport>(() {
      final ffi.Pointer<Utf8> inPtr = inputWavPath.toNativeUtf8();
      final ffi.Pointer<Utf8> outPtr = outputWavPath.toNativeUtf8();
      final ffi.Pointer<NativeAtelierDspParams> paramsPtr =
          calloc<NativeAtelierDspParams>();
      final ffi.Pointer<NativeAtelierExportReport> reportPtr =
          calloc<NativeAtelierExportReport>();
      try {
        params.writeToNative(paramsPtr.ref);
        final int rc = _atelierDspExportWav(
          inPtr,
          outPtr,
          paramsPtr,
          format.nativeValue,
          forceStereo ? 1 : 0,
          extraTailMs,
          reportPtr,
        );
        if (rc != 0) {
          throw StateError('atelier_dsp_export_wav failed (code $rc)');
        }
        return AtelierExportReport.fromNative(outputWavPath, reportPtr.ref);
      } finally {
        calloc.free(inPtr);
        calloc.free(outPtr);
        calloc.free(paramsPtr);
        calloc.free(reportPtr);
      }
    });
  }

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('AtelierDspEngine has already been disposed.');
    }
  }

  void reset() {
    _ensureNotDisposed();
    _atelierDspReset(_handle);
  }

  void updateParameters(AtelierDspParameters params) {
    _ensureNotDisposed();
    params.writeToNative(_paramsPtr.ref);
    final int rc = _atelierDspSetParams(_handle, _paramsPtr);
    if (rc != 0) {
      throw StateError('atelier_dsp_set_params failed with code $rc');
    }
  }

  Float32List processBlock(
    Float32List inputInterleaved, {
    int numChannels = 1,
  }) {
    _ensureNotDisposed();
    if (numChannels < 1 || numChannels > 2) {
      throw ArgumentError.value(numChannels, 'numChannels', 'Must be 1 or 2');
    }
    if (inputInterleaved.isEmpty ||
        inputInterleaved.length % numChannels != 0) {
      throw ArgumentError(
        'inputInterleaved length (${inputInterleaved.length}) must be a positive '
        'multiple of numChannels ($numChannels).',
      );
    }

    final int totalSamples = inputInterleaved.length;
    final int numFrames = totalSamples ~/ numChannels;
    final ffi.Pointer<ffi.Float> inPtr = calloc<ffi.Float>(totalSamples);
    final ffi.Pointer<ffi.Float> outPtr = calloc<ffi.Float>(totalSamples);

    try {
      inPtr.asTypedList(totalSamples).setAll(0, inputInterleaved);
      final int rc = _atelierDspProcessBlock(
        _handle,
        inPtr,
        outPtr,
        numFrames,
        numChannels,
      );
      if (rc != 0) {
        throw StateError('atelier_dsp_process_block failed with code $rc');
      }
      return Float32List.fromList(outPtr.asTypedList(totalSamples));
    } finally {
      calloc.free(inPtr);
      calloc.free(outPtr);
    }
  }

  AtelierDspMeterSnapshot readMeters() {
    _ensureNotDisposed();
    final int rc = _atelierDspGetMeters(_handle, _metersPtr);
    if (rc != 0) {
      throw StateError('atelier_dsp_get_meters failed with code $rc');
    }
    return AtelierDspMeterSnapshot.fromNative(_metersPtr.ref);
  }

  double readIntegratedLufs() {
    _ensureNotDisposed();
    return _atelierDspGetIntegratedLufs(_handle);
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _atelierDspDestroy(_handle);
    calloc.free(_paramsPtr);
    calloc.free(_metersPtr);
  }
}

/// Memory-safe FFI bridge to the singleton live Oboe 1.11.2 Recorder & DSP Player.
final class AtelierLiveAudioBridge {
  AtelierLiveAudioBridge()
      : _paramsPtr = calloc<NativeAtelierDspParams>(),
        _recStatusPtr = calloc<NativeAtelierRecordStatus>(),
        _playStatusPtr = calloc<NativeAtelierPlaybackStatus>();

  final ffi.Pointer<NativeAtelierDspParams> _paramsPtr;
  final ffi.Pointer<NativeAtelierRecordStatus> _recStatusPtr;
  final ffi.Pointer<NativeAtelierPlaybackStatus> _playStatusPtr;
  bool _disposed = false;

  void _ensureOpen() {
    if (_disposed) {
      throw StateError('AtelierLiveAudioBridge has been disposed.');
    }
  }

  bool get hasOboe => _atelierAudioHasOboe() != 0;

  void startRecording({
    required String outputWavPath,
    required int preferredDeviceId,
    required List<int> inputPresetCascade,
    int sampleRate = 48000,
  }) {
    _ensureOpen();
    final ffi.Pointer<Utf8> pathPtr = outputWavPath.toNativeUtf8();
    final int len = inputPresetCascade.length;
    final ffi.Pointer<ffi.Int32> cascadePtr =
        len > 0 ? calloc<ffi.Int32>(len) : ffi.nullptr;
    try {
      for (int i = 0; i < len; i++) {
        cascadePtr[i] = inputPresetCascade[i];
      }
      final int rc = _atelierRecorderStart(
        pathPtr,
        preferredDeviceId,
        cascadePtr,
        len,
        sampleRate,
      );
      if (rc != 0) {
        throw StateError('atelier_recorder_start failed with code $rc');
      }
    } finally {
      calloc.free(pathPtr);
      if (cascadePtr != ffi.nullptr) {
        calloc.free(cascadePtr);
      }
    }
  }

  AtelierRecordStatusSnapshot stopRecording() {
    _ensureOpen();
    final int rc = _atelierRecorderStop(_recStatusPtr);
    final AtelierRecordStatusSnapshot snap =
        AtelierRecordStatusSnapshot.fromNative(_recStatusPtr.ref);
    if (rc != 0) {
      throw StateError('atelier_recorder_stop failed with code $rc');
    }
    return snap;
  }

  AtelierRecordStatusSnapshot getRecordStatus() {
    _ensureOpen();
    _atelierRecorderGetStatus(_recStatusPtr);
    return AtelierRecordStatusSnapshot.fromNative(_recStatusPtr.ref);
  }

  void loadPlayer(String wavPath) {
    _ensureOpen();
    final ffi.Pointer<Utf8> pathPtr = wavPath.toNativeUtf8();
    try {
      final int rc = _atelierPlayerLoad(pathPtr);
      if (rc != 0) {
        throw StateError('atelier_player_load failed (code $rc) for $wavPath');
      }
    } finally {
      calloc.free(pathPtr);
    }
  }

  void setPlayerParams(AtelierDspParameters params) {
    _ensureOpen();
    params.writeToNative(_paramsPtr.ref);
    final int rc = _atelierPlayerSetParams(_paramsPtr);
    if (rc != 0) {
      throw StateError('atelier_player_set_params failed with code $rc');
    }
  }

  void play() {
    _ensureOpen();
    final int rc = _atelierPlayerPlay();
    if (rc != 0) {
      throw StateError('atelier_player_play failed with code $rc');
    }
  }

  void pause() {
    _ensureOpen();
    _atelierPlayerPause();
  }

  void stopPlayback() {
    _ensureOpen();
    _atelierPlayerStop();
  }

  void seekFrames(int targetFrame) {
    _ensureOpen();
    _atelierPlayerSeekFrames(targetFrame);
  }

  void setLooping(bool looping) {
    _ensureOpen();
    _atelierPlayerSetLooping(looping ? 1 : 0);
  }

  AtelierPlaybackStatusSnapshot getPlaybackStatus() {
    _ensureOpen();
    _atelierPlayerGetStatus(_playStatusPtr);
    return AtelierPlaybackStatusSnapshot.fromNative(_playStatusPtr.ref);
  }

  void unloadPlayer() {
    if (!_disposed) {
      _atelierPlayerUnload();
    }
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _atelierPlayerUnload();
    calloc.free(_paramsPtr);
    calloc.free(_recStatusPtr);
    calloc.free(_playStatusPtr);
  }
}
