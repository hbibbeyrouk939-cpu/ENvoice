import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../ffi/dsp_bindings.dart';
import 'audio_session_guard.dart';
import 'studio_media_picker.dart';
import 'studio_storage_bridge.dart';
import 'video_remux_bridge.dart';

/// Unified Studio Audio & Video Controller for Atelier Voice.
///
/// Coordinates:
///   - `AudioSessionGuard` (MODE_NORMAL lock + mandatory `purgeAfterRecording()`).
///   - `AtelierLiveAudioBridge` (Oboe 1.11.2 48 kHz live recording & DSP playback).
///   - `AtelierDspEngine` (>50x offline WAV bounce & background waveform peaks).
///   - `VideoRemuxBridge` (zero-FFmpeg MP4 audio extraction & lossless remuxing).
final class StudioAudioController extends ChangeNotifier {
  StudioAudioController({
    AudioSessionGuard audioGuard = const AudioSessionGuard(),
    VideoRemuxBridge videoBridge = const VideoRemuxBridge(),
    StudioMediaPicker mediaPicker = const NativeStudioMediaPicker(),
    StudioStorageBridge storageBridge = const StudioStorageBridge(),
  })  : _audioGuard = audioGuard,
        _videoBridge = videoBridge,
        _mediaPicker = mediaPicker,
        _storageBridge = storageBridge,
        _liveBridge = AtelierLiveAudioBridge() {
    unawaited(refreshExportDestination());
  }

  final AudioSessionGuard _audioGuard;
  final VideoRemuxBridge _videoBridge;
  final StudioMediaPicker _mediaPicker;
  final StudioStorageBridge _storageBridge;
  final AtelierLiveAudioBridge _liveBridge;

  Timer? _pollTimer;
  bool _disposed = false;

  AtelierDspParameters _params = const AtelierDspParameters();

  /// High-frequency (30 Hz) live telemetry notifiers isolated from ChangeNotifier
  /// so scrolling, tabs, and editing faders never rebuild or jitter during playback.
  final ValueNotifier<AtelierRecordStatusSnapshot> liveRecordNotifier =
      ValueNotifier<AtelierRecordStatusSnapshot>(
    const AtelierRecordStatusSnapshot.idle(),
  );
  final ValueNotifier<AtelierPlaybackStatusSnapshot> livePlaybackNotifier =
      ValueNotifier<AtelierPlaybackStatusSnapshot>(
    const AtelierPlaybackStatusSnapshot.idle(),
  );

  AtelierRecordStatusSnapshot get _recordStatus => liveRecordNotifier.value;
  set _recordStatus(AtelierRecordStatusSnapshot value) {
    liveRecordNotifier.value = value;
  }

  AtelierPlaybackStatusSnapshot get _playbackStatus =>
      livePlaybackNotifier.value;
  set _playbackStatus(AtelierPlaybackStatusSnapshot value) {
    livePlaybackNotifier.value = value;
  }

  String? _activeWavPath;
  String? _activeLabel;
  String? _preAiOriginalWavPath;
  String? _preAiOriginalLabel;
  String? _aiMasterWavPath;
  String? _aiMasterLabel;
  bool _isViewingAiMaster = false;
  String? _sourceVideoPath;
  MediaProbeInfo? _sourceMediaInfo;
  Float32List _waveformPeaks = Float32List(0);

  int _libraryRevision = 0;
  bool _isBusy = false;
  String _busyMessage = '';
  String? _lastError;
  AtelierExportReport? _lastWavExport;
  VideoRemuxReport? _lastVideoExport;
  ExportDestinationInfo _exportDestination =
      const ExportDestinationInfo.defaultDownloads();
  SavedPublicFileReport? _lastPublicWavSave;
  SavedPublicFileReport? _lastPublicVideoSave;

  AtelierDspParameters get params => _params;
  AtelierRecordStatusSnapshot get recordStatus => _recordStatus;
  AtelierPlaybackStatusSnapshot get playbackStatus => _playbackStatus;
  String? get activeWavPath => _activeWavPath;
  String? get activeLabel => _activeLabel;
  String? get sourceVideoPath => _sourceVideoPath;
  MediaProbeInfo? get sourceMediaInfo => _sourceMediaInfo;
  Float32List get waveformPeaks => _waveformPeaks;
  int get libraryRevision => _libraryRevision;
  bool get isBusy => _isBusy;
  String get busyMessage => _busyMessage;
  String? get lastError => _lastError;
  AtelierExportReport? get lastWavExport => _lastWavExport;
  VideoRemuxReport? get lastVideoExport => _lastVideoExport;
  ExportDestinationInfo get exportDestination => _exportDestination;
  SavedPublicFileReport? get lastPublicWavSave => _lastPublicWavSave;
  SavedPublicFileReport? get lastPublicVideoSave => _lastPublicVideoSave;

  bool get isRecording => _recordStatus.isRecording;
  bool get isLoaded => _playbackStatus.isLoaded && _activeWavPath != null;
  bool get isPlaying => _playbackStatus.isPlaying;
  bool get hasSourceVideo => _sourceVideoPath != null;
  bool get hasAiComparison =>
      _preAiOriginalWavPath != null && _aiMasterWavPath != null;
  bool get isViewingAiMaster => _isViewingAiMaster;

  /// Returns the clean source WAV to upload to Colab T4 (always prefers original pre-AI track).
  String? get aiUploadSourceWavPath => _preAiOriginalWavPath ?? _activeWavPath;

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _setBusy(bool busy, [String message = '']) {
    _isBusy = busy;
    _busyMessage = message;
    if (busy) {
      _lastError = null;
    }
    _safeNotify();
  }

  void clearError() {
    _lastError = null;
    _safeNotify();
  }

  Future<Directory> _studioDir(String subDir) async {
    final Directory base = await getApplicationDocumentsDirectory();
    final Directory dir = Directory(p.join(base.path, 'envoice_studio', subDir));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  String _timestampTag() {
    final DateTime now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${now.year}${two(now.month)}${two(now.day)}_'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  }

  // ===========================================================================
  // Live 48 kHz Oboe Recording (with mandatory post-record MODE_NORMAL purge)
  // ===========================================================================

  Future<bool> startRecording() async {
    if (_isBusy || isRecording) {
      return false;
    }
    _lastError = null;

    try {
      // Stop any active playback cleanly before opening the microphone
      if (isPlaying) {
        _liveBridge.pause();
      }
      _stopPolling();

      // Verify runtime microphone permission
      StudioPermissionsSnapshot perms = await _audioGuard.checkPermissions();
      if (!perms.microphoneGranted) {
        perms = await _audioGuard.requestStudioPermissions();
      }
      if (!perms.microphoneGranted) {
        _lastError = 'Microphone permission is required to record at 48 kHz.';
        _safeNotify();
        return false;
      }

      // Query non-SCO mic device ID & InputPreset cascade (strictly excludes VOICE_COMMUNICATION=7)
      final AudioDiagnostics diag = await _audioGuard.enforceMediaMode();
      await _audioGuard.setSessionActive(true);

      final Directory recDir = await _studioDir('recordings');
      final String outPath = p.join(recDir.path, 'rec_${_timestampTag()}.wav');

      _liveBridge.startRecording(
        outputWavPath: outPath,
        preferredDeviceId: diag.preferredInputDeviceId,
        inputPresetCascade: diag.inputPresetCascade,
      );

      _activeWavPath = outPath;
      _activeLabel = p.basename(outPath);
      _preAiOriginalWavPath = null;
      _preAiOriginalLabel = null;
      _aiMasterWavPath = null;
      _aiMasterLabel = null;
      _isViewingAiMaster = false;
      _sourceVideoPath = null;
      _sourceMediaInfo = null;
      _lastWavExport = null;
      _lastVideoExport = null;
      _lastPublicWavSave = null;
      _lastPublicVideoSave = null;
      _waveformPeaks = Float32List(0);
      _recordStatus = _liveBridge.getRecordStatus();
      _startPolling();
      _safeNotify();
      return true;
    } on Object catch (exc) {
      _lastError = 'Record start failed: $exc';
      await _audioGuard.purgeAfterRecording();
      _safeNotify();
      return false;
    }
  }

  Future<void> stopRecording() async {
    if (!isRecording) {
      return;
    }
    _stopPolling();
    _setBusy(true, 'Finalizing 48 kHz Float32 WAV...');

    try {
      _recordStatus = _liveBridge.stopRecording();
    } on Object catch (exc) {
      _lastError = 'Stop recording error: $exc';
    } finally {
      // Mandatory Android SCO/MODE_NORMAL purge immediately after closing Oboe input stream
      await _audioGuard.purgeAfterRecording();
    }

    final String? recordedPath = _activeWavPath;
    if (recordedPath != null && File(recordedPath).existsSync()) {
      _libraryRevision++;
      await _loadWavIntoStudioInternal(
        wavPath: recordedPath,
        label: p.basename(recordedPath),
      );
    }
    _setBusy(false);
  }

  // ===========================================================================
  // Media Import (Audio WAV/MP3/M4A/FLAC or Video MP4/MOV -> 48 kHz Float32 WAV)
  // ===========================================================================

  Future<bool> pickAndImportMedia() async {
    if (_isBusy || isRecording) {
      return false;
    }
    _lastError = null;

    try {
      final String? pickedPath = await _mediaPicker.pickMediaPath(
        mimeTypes: const <String>['audio/*', 'video/*'],
        allowedExtensions: const <String>[
          'wav',
          'mp3',
          'm4a',
          'aac',
          'ogg',
          'flac',
          'mp4',
          'mov',
          'mkv',
        ],
      );
      if (pickedPath == null || pickedPath.isEmpty) {
        return false;
      }
      final bool imported = await importMediaFromPath(pickedPath);
      return imported;
    } on Object catch (exc) {
      _lastError = 'File picker error: $exc';
      _safeNotify();
      return false;
    }
  }

  Future<bool> importMediaFromPath(String inputPath) async {
    if (_isBusy || isRecording) {
      return false;
    }
    _stopPolling();
    if (isPlaying) {
      _liveBridge.pause();
    }

    _setBusy(true, 'Analyzing & preparing 48 kHz studio track...');
    try {
      final String ext = p.extension(inputPath).toLowerCase();
      String targetWavPath = inputPath;
      String? videoOrigin;
      MediaProbeInfo? probedInfo;

      if (ext == '.wav') {
        final AtelierWavInfo wi = AtelierDspEngine.probeWav(inputPath);
        if (wi.sampleRate != 48000) {
          // Resample non-48kHz WAV cleanly via Kotlin MediaExtractor/Cubic resampler
          final Directory workDir = await _studioDir('extracted');
          targetWavPath = p.join(workDir.path, 'src_${_timestampTag()}_48k.wav');
          await _videoBridge.extractAudioToWav48k(
            inputPath: inputPath,
            outputWavPath: targetWavPath,
          );
        }
      } else {
        probedInfo = await _videoBridge.probeMedia(inputPath);
        if (!probedInfo.hasAudio) {
          throw StateError('Selected media file has no audio track.');
        }
        if (probedInfo.hasVideo) {
          videoOrigin = inputPath;
        }
        final Directory workDir = await _studioDir('extracted');
        targetWavPath = p.join(workDir.path, 'src_${_timestampTag()}_48k.wav');
        await _videoBridge.extractAudioToWav48k(
          inputPath: inputPath,
          outputWavPath: targetWavPath,
        );
      }

      _preAiOriginalWavPath = null;
      _preAiOriginalLabel = null;
      _aiMasterWavPath = null;
      _aiMasterLabel = null;
      _isViewingAiMaster = false;
      _sourceVideoPath = videoOrigin;
      _sourceMediaInfo = probedInfo;
      _lastWavExport = null;
      _lastVideoExport = null;
      _lastPublicWavSave = null;
      _lastPublicVideoSave = null;

      await _loadWavIntoStudioInternal(
        wavPath: targetWavPath,
        label: p.basename(inputPath),
      );
      _setBusy(false);
      return true;
    } on Object catch (exc) {
      _lastError = 'Import failed: $exc';
      _setBusy(false);
      return false;
    }
  }

  Future<void> _loadWavIntoStudioInternal({
    required String wavPath,
    required String label,
  }) async {
    _liveBridge.loadPlayer(wavPath);
    _liveBridge.setPlayerParams(_params);
    _activeWavPath = wavPath;
    _activeLabel = label;

    final AtelierWaveformData wf = await AtelierDspEngine.extractWaveformAsync(
      wavPath,
    );
    _waveformPeaks = wf.peaks;
    _playbackStatus = _liveBridge.getPlaybackStatus();
    _safeNotify();
  }

  /// Prepares a persistent destination path inside `envoice_studio/ai_masters`.
  Future<String> allocateAiMasterPath() async {
    final Directory aiDir = await _studioDir('ai_masters');
    final String stem = p.basenameWithoutExtension(
      _preAiOriginalLabel ?? _activeLabel ?? 'voice',
    );
    return p.join(aiDir.path, '${stem}_ai_${_timestampTag()}.wav');
  }

  /// Loads a downloaded Colab T4 AI master directly into the Acoustic Stage
  /// while preserving the original pre-AI track for instant A/B auditioning.
  Future<void> loadAiMasteredTake({
    required String masteredWavPath,
    String? label,
  }) async {
    if (!File(masteredWavPath).existsSync()) {
      _lastError = 'AI master file missing on disk.';
      _safeNotify();
      return;
    }

    if (isPlaying) {
      await stopPlayback();
    }

    // Snapshot original pre-AI track on first AI restoration for this session
    if (_preAiOriginalWavPath == null && _activeWavPath != null) {
      _preAiOriginalWavPath = _activeWavPath;
      _preAiOriginalLabel = _activeLabel ?? p.basename(_activeWavPath!);
    }

    final String resolvedLabel =
        label ?? 'AI Master • ${_preAiOriginalLabel ?? p.basename(masteredWavPath)}';
    _aiMasterWavPath = masteredWavPath;
    _aiMasterLabel = resolvedLabel;
    _isViewingAiMaster = true;
    _lastWavExport = null;
    _lastVideoExport = null;
    _lastPublicWavSave = null;
    _lastPublicVideoSave = null;

    _setBusy(true, 'Loading 48 kHz AI Broadcast Master...');
    try {
      await _loadWavIntoStudioInternal(
        wavPath: masteredWavPath,
        label: resolvedLabel,
      );
      // Set neutral bypass-safe dry view so user hears pure Colab AI master first,
      // while remaining free to add local Reverb/Ducking Echo or Style on top!
      _libraryRevision++;
      updateParams(_params.copyWith(bypassAll: true));
      _setBusy(false);
    } on Object catch (exc) {
      _lastError = 'Failed to load AI master: $exc';
      _setBusy(false);
    }
  }

  /// Instantly swaps the Acoustic Stage between the original pre-AI take
  /// and the Colab T4 AI Broadcast Master (preserving playhead ratio).
  Future<void> toggleAiOriginalComparison() async {
    if (!hasAiComparison || _isBusy || isRecording) {
      return;
    }
    final bool wasPlaying = isPlaying;
    final double prevRatio = _playbackStatus.progress;
    if (wasPlaying) {
      _liveBridge.pause();
      _stopPolling();
    }

    final bool switchToAi = !_isViewingAiMaster;
    final String targetPath =
        switchToAi ? _aiMasterWavPath! : _preAiOriginalWavPath!;
    final String targetLabel =
        switchToAi ? (_aiMasterLabel ?? 'AI Master') : (_preAiOriginalLabel ?? 'Original');

    _isViewingAiMaster = switchToAi;
    await _loadWavIntoStudioInternal(
      wavPath: targetPath,
      label: targetLabel,
    );
    if (prevRatio > 0.01 && prevRatio < 0.98) {
      seekToRatio(prevRatio);
    }
    if (wasPlaying) {
      await togglePlayPause();
    }
  }

  // ===========================================================================
  // Live 48 kHz Oboe DSP Preview Controls (Zero-Latency Wait-Free Updates)
  // ===========================================================================

  void updateParams(AtelierDspParameters next) {
    _params = next;
    if (isLoaded) {
      _liveBridge.setPlayerParams(next);
    }
    _safeNotify();
  }

  void toggleBypassAB() {
    updateParams(_params.copyWith(bypassAll: !_params.bypassAll));
  }

  Future<void> togglePlayPause() async {
    if (!isLoaded || isRecording || _isBusy) {
      return;
    }
    _lastError = null;
    try {
      if (isPlaying) {
        _liveBridge.pause();
        _playbackStatus = _liveBridge.getPlaybackStatus();
        _stopPolling();
        await _audioGuard.setSessionActive(false);
      } else {
        await _audioGuard.enforceMediaMode();
        await _audioGuard.setSessionActive(true);
        _liveBridge.setPlayerParams(_params);
        _liveBridge.play();
        _playbackStatus = _liveBridge.getPlaybackStatus();
        _startPolling();
      }
      _safeNotify();
    } on Object catch (exc) {
      _lastError = 'Playback error: $exc';
      _safeNotify();
    }
  }

  Future<void> stopPlayback() async {
    if (!isLoaded) {
      return;
    }
    _stopPolling();
    _liveBridge.stopPlayback();
    _playbackStatus = _liveBridge.getPlaybackStatus();
    await _audioGuard.setSessionActive(false);
    _safeNotify();
  }

  void seekToRatio(double normalizedPosition) {
    if (!isLoaded || _playbackStatus.totalFrames <= 0) {
      return;
    }
    final double clamped = normalizedPosition.clamp(0.0, 1.0);
    final int targetFrame = (clamped * _playbackStatus.totalFrames).round();
    _liveBridge.seekFrames(targetFrame);
    _playbackStatus = _liveBridge.getPlaybackStatus();
  }

  void setLooping(bool looping) {
    _liveBridge.setLooping(looping);
    _playbackStatus = _liveBridge.getPlaybackStatus();
    _safeNotify();
  }

  // ===========================================================================
  // Offline >50x WAV Bounce & Lossless MP4 Video Remux
  // ===========================================================================

  Future<AtelierExportReport?> exportMasteredWav({
    AtelierWavFormat format = AtelierWavFormat.pcm24,
    bool? forceStereo,
    int? extraTailMs,
  }) async {
    final String? inWav = _activeWavPath;
    if (inWav == null || _isBusy || isRecording) {
      return null;
    }
    if (isPlaying) {
      await stopPlayback();
    }

    _setBusy(true, 'Bouncing 48 kHz studio master (${format.displayName})...');
    await _audioGuard.startMediaProcessingGuard(
      title: 'ENvoice',
      text: 'Exporting 48 kHz studio WAV master...',
    );

    try {
      final Directory outDir = await _studioDir('exports');
      final String stem = p.basenameWithoutExtension(_activeLabel ?? 'voice');
      final String outPath =
          p.join(outDir.path, '${stem}_master_${_timestampTag()}.wav');

      final AtelierExportReport report = await AtelierDspEngine.exportWavAsync(
        inputWavPath: inWav,
        outputWavPath: outPath,
        params: _params,
        format: format,
        forceStereo: forceStereo ?? _params.hasSpatialTail,
        extraTailMs: extraTailMs ?? (_params.hasSpatialTail ? 1500 : 0),
      );
      _lastWavExport = report;
      _lastPublicWavSave = null;
      _setBusy(true, 'Saving master to ${_exportDestination.displayName}...');
      try {
        _lastPublicWavSave = await _storageBridge.saveFileToDevice(
          sourcePath: report.outputPath,
          fileName: p.basename(report.outputPath),
          mimeType: 'audio/wav',
        );
      } on Object catch (saveExc) {
        _lastError = 'Saved to Vault, but public folder copy failed: $saveExc';
      }
      _libraryRevision++;
      _setBusy(false);
      return report;
    } on Object catch (exc) {
      _lastError = 'WAV export failed: $exc';
      _setBusy(false);
      return null;
    } finally {
      await _audioGuard.stopMediaProcessingGuard();
    }
  }

  Future<VideoRemuxReport?> exportLosslessMp4({
    int audioBitrateKbps = 320,
  }) async {
    final String? srcVideo = _sourceVideoPath;
    final String? inWav = _activeWavPath;
    if (srcVideo == null || inWav == null || _isBusy || isRecording) {
      return null;
    }
    if (isPlaying) {
      await stopPlayback();
    }

    _setBusy(true, 'Bouncing audio + lossless MP4 stream-copy...');
    try {
      // Step 1: Bounce 32-bit Float mastered WAV via unified C++20 DSP
      final Directory tmpDir = await _studioDir('tmp_remux');
      final String tmpMasterWav =
          p.join(tmpDir.path, 'master_${_timestampTag()}.wav');

      await AtelierDspEngine.exportWavAsync(
        inputWavPath: inWav,
        outputWavPath: tmpMasterWav,
        params: _params,
        format: AtelierWavFormat.float32,
        forceStereo: true,
      );

      // Step 2: Lossless MP4 video stream-copy + hardware AAC-LC 256 kbps mux
      final Directory outDir = await _studioDir('exports');
      final String stem = p.basenameWithoutExtension(srcVideo);
      final String outMp4 =
          p.join(outDir.path, '${stem}_envoice_${_timestampTag()}.mp4');

      final VideoRemuxReport report =
          await _videoBridge.remuxVideoWithMasteredWav(
        sourceVideoPath: srcVideo,
        masteredWavPath: tmpMasterWav,
        outputMp4Path: outMp4,
        audioBitrateKbps: audioBitrateKbps,
        trimAudioToVideo: true,
      );

      // Clean temporary intermediate WAV
      final File tmpFile = File(tmpMasterWav);
      if (tmpFile.existsSync()) {
        await tmpFile.delete();
      }

      _lastVideoExport = report;
      _lastPublicVideoSave = null;
      _setBusy(true, 'Saving lossless MP4 to ${_exportDestination.displayName}...');
      try {
        _lastPublicVideoSave = await _storageBridge.saveFileToDevice(
          sourcePath: report.outputMp4Path,
          fileName: p.basename(report.outputMp4Path),
          mimeType: 'video/mp4',
        );
      } on Object catch (saveExc) {
        _lastError = 'Saved to Vault, but public folder copy failed: $saveExc';
      }
      _libraryRevision++;
      _setBusy(false);
      return report;
    } on Object catch (exc) {
      _lastError = 'Video export failed: $exc';
      _setBusy(false);
      return null;
    }
  }


  // ===========================================================================
  // Public Device Storage (Custom SAF Folder / MediaStore) & Native Sharing
  // ===========================================================================

  Future<void> refreshExportDestination() async {
    final ExportDestinationInfo dest =
        await _storageBridge.getExportDestination();
    _exportDestination = dest;
    _safeNotify();
  }

  Future<ExportDestinationInfo?> pickCustomExportFolder() async {
    _lastError = null;
    try {
      final ExportDestinationInfo? picked =
          await _storageBridge.pickExportFolder();
      if (picked != null) {
        _exportDestination = picked;
        _safeNotify();
      }
      return picked;
    } on Object catch (exc) {
      _lastError = 'Folder selection failed: $exc';
      _safeNotify();
      return null;
    }
  }

  Future<void> resetExportFolderToDefault() async {
    _lastError = null;
    try {
      _exportDestination = await _storageBridge.clearCustomExportFolder();
      _safeNotify();
    } on Object catch (exc) {
      _lastError = 'Could not reset export folder: $exc';
      _safeNotify();
    }
  }

  Future<SavedPublicFileReport?> saveFileToDevice({
    required String localPath,
    String? fileName,
  }) async {
    _lastError = null;
    try {
      final SavedPublicFileReport report =
          await _storageBridge.saveFileToDevice(
        sourcePath: localPath,
        fileName: fileName ?? p.basename(localPath),
      );
      await refreshExportDestination();
      return report;
    } on Object catch (exc) {
      _lastError = 'Save to device failed: $exc';
      _safeNotify();
      return null;
    }
  }

  Future<bool> shareFile({
    required String localPath,
    String? chooserTitle,
  }) async {
    _lastError = null;
    try {
      return await _storageBridge.shareFile(
        sourcePath: localPath,
        chooserTitle: chooserTitle ?? 'Share ENvoice Master',
      );
    } on Object catch (exc) {
      _lastError = 'Share failed: $exc';
      _safeNotify();
      return false;
    }
  }

  /// Unloads the active track cleanly if the user deletes it from the Library.
  Future<void> unloadActiveIfMatches(String deletedPath) async {
    if (_activeWavPath == deletedPath ||
        _preAiOriginalWavPath == deletedPath ||
        _aiMasterWavPath == deletedPath) {
      _stopPolling();
      _liveBridge.unloadPlayer();
      await _audioGuard.setSessionActive(false);
      _activeWavPath = null;
      _activeLabel = null;
      _preAiOriginalWavPath = null;
      _preAiOriginalLabel = null;
      _aiMasterWavPath = null;
      _aiMasterLabel = null;
      _isViewingAiMaster = false;
      _sourceVideoPath = null;
      _sourceMediaInfo = null;
      _waveformPeaks = Float32List(0);
      _playbackStatus = const AtelierPlaybackStatusSnapshot.idle();
      _safeNotify();
    }
  }

  /// Keeps active track metadata synced if the user renames it in the Library.
  void notifyRenamedPath({
    required String oldPath,
    required String newPath,
  }) {
    bool changed = false;
    if (_activeWavPath == oldPath) {
      _activeWavPath = newPath;
      _activeLabel = p.basename(newPath);
      changed = true;
    }
    if (_preAiOriginalWavPath == oldPath) {
      _preAiOriginalWavPath = newPath;
      _preAiOriginalLabel = p.basename(newPath);
      changed = true;
    }
    if (_aiMasterWavPath == oldPath) {
      _aiMasterWavPath = newPath;
      _aiMasterLabel = p.basename(newPath);
      changed = true;
    }
    if (changed) {
      _safeNotify();
    }
  }

  // ===========================================================================
  // Lock-Free Metering Polling Loop (30 Hz)
  // ===========================================================================

  void _startPolling() {
    _stopPolling();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (_disposed) {
        return;
      }
      if (isRecording) {
        final AtelierRecordStatusSnapshot nextRec =
            _liveBridge.getRecordStatus();
        final bool stoppedRec = _recordStatus.isRecording && !nextRec.isRecording;
        _recordStatus = nextRec;
        if (stoppedRec) {
          _stopPolling();
          _safeNotify();
        }
      } else if (_playbackStatus.isLoaded) {
        final AtelierPlaybackStatusSnapshot next =
            _liveBridge.getPlaybackStatus();
        final bool stoppedNaturally = _playbackStatus.isPlaying && !next.isPlaying;
        _playbackStatus = next;
        if (stoppedNaturally) {
          _stopPolling();
          unawaited(_audioGuard.setSessionActive(false));
          _safeNotify();
        }
      }
    });
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopPolling();
    liveRecordNotifier.dispose();
    livePlaybackNotifier.dispose();
    _liveBridge.dispose();
    super.dispose();
  }
}
