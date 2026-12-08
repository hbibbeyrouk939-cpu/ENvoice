import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// Immutable hardware and routing snapshot returned by Android `AudioSessionHelper.kt`.
@immutable
final class AudioDiagnostics {
  const AudioDiagnostics({
    required this.apiLevel,
    required this.audioMode,
    required this.audioModeName,
    required this.modeLockedNormal,
    required this.nativeSampleRateHz,
    required this.framesPerBurst,
    required this.supportsUnprocessed,
    required this.inputPresetCascade,
    required this.preferredInputDeviceId,
    required this.preferredInputLabel,
    required this.hasUsbMic,
    required this.hasBluetoothA2dp,
    required this.scoBanned,
    required this.communicationDeviceCleared,
    required this.audioSessionConfigured,
    this.errorMessage,
  });

  factory AudioDiagnostics.fromPlatformMap(
    Map<Object?, Object?> raw, {
    required bool audioSessionConfigured,
  }) {
    final List<Object?> rawCascade =
        (raw['inputPresetCascade'] as List<Object?>?) ?? const <Object?>[];
    final List<int> cascade = rawCascade
        .whereType<int>()
        .toList(growable: false);

    return AudioDiagnostics(
      apiLevel: (raw['apiLevel'] as int?) ?? 0,
      audioMode: (raw['audioMode'] as int?) ?? -1,
      audioModeName: (raw['audioModeName'] as String?) ?? 'UNKNOWN',
      modeLockedNormal: (raw['modeLockedNormal'] as bool?) ?? false,
      nativeSampleRateHz: (raw['nativeSampleRateHz'] as int?) ?? 48000,
      framesPerBurst: (raw['framesPerBurst'] as int?) ?? 192,
      supportsUnprocessed: (raw['supportsUnprocessed'] as bool?) ?? false,
      inputPresetCascade: cascade,
      preferredInputDeviceId: (raw['preferredInputDeviceId'] as int?) ?? -1,
      preferredInputLabel:
          (raw['preferredInputLabel'] as String?) ?? 'default_non_sco',
      hasUsbMic: (raw['hasUsbMic'] as bool?) ?? false,
      hasBluetoothA2dp: (raw['hasBluetoothA2dp'] as bool?) ?? false,
      scoBanned: (raw['scoBanned'] as bool?) ?? false,
      communicationDeviceCleared:
          (raw['communicationDeviceCleared'] as bool?) ?? false,
      audioSessionConfigured: audioSessionConfigured,
    );
  }

  factory AudioDiagnostics.error(String message) {
    return AudioDiagnostics(
      apiLevel: 0,
      audioMode: -1,
      audioModeName: 'ERROR',
      modeLockedNormal: false,
      nativeSampleRateHz: 0,
      framesPerBurst: 0,
      supportsUnprocessed: false,
      inputPresetCascade: const <int>[],
      preferredInputDeviceId: -1,
      preferredInputLabel: 'unavailable',
      hasUsbMic: false,
      hasBluetoothA2dp: false,
      scoBanned: false,
      communicationDeviceCleared: false,
      audioSessionConfigured: false,
      errorMessage: message,
    );
  }

  final int apiLevel;
  final int audioMode;
  final String audioModeName;
  final bool modeLockedNormal;
  final int nativeSampleRateHz;
  final int framesPerBurst;
  final bool supportsUnprocessed;
  final List<int> inputPresetCascade;
  final int preferredInputDeviceId;
  final String preferredInputLabel;
  final bool hasUsbMic;
  final bool hasBluetoothA2dp;
  final bool scoBanned;
  final bool communicationDeviceCleared;
  final bool audioSessionConfigured;
  final String? errorMessage;

  /// Verifies MODE_NORMAL lock, SCO ban, and permanent exclusion of VOICE_COMMUNICATION (7).
  bool get passed =>
      errorMessage == null &&
      modeLockedNormal &&
      scoBanned &&
      audioSessionConfigured &&
      inputPresetCascade.isNotEmpty &&
      !inputPresetCascade.contains(7);
}

/// Snapshot of runtime permissions required on Android 13-17.
@immutable
final class StudioPermissionsSnapshot {
  const StudioPermissionsSnapshot({
    required this.microphoneGranted,
    required this.microphonePermanentlyDenied,
    required this.notificationsGranted,
    required this.notificationsPermanentlyDenied,
  });

  final bool microphoneGranted;
  final bool microphonePermanentlyDenied;
  final bool notificationsGranted;
  final bool notificationsPermanentlyDenied;

  bool get allGranted => microphoneGranted && notificationsGranted;
  bool get anyPermanentlyDenied =>
      microphonePermanentlyDenied || notificationsPermanentlyDenied;
}

/// Coordinates the Kotlin `AudioSessionHelper` MethodChannel, `audio_session ^0.2.3`,
/// and Android 13-17 runtime permissions.
final class AudioSessionGuard {
  const AudioSessionGuard();

  static const MethodChannel _channel = MethodChannel(
    'com.ateliervoice.studio/audio_session',
  );

  static const AudioSessionConfiguration _studioMediaConfig =
      AudioSessionConfiguration(
    androidAudioAttributes: AndroidAudioAttributes(
      contentType: AndroidAudioContentType.speech,
      usage: AndroidAudioUsage.media,
    ),
    androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
    androidWillPauseWhenDucked: false,
  );

  /// Locks Android `AudioManager` to `MODE_NORMAL`, purges any Bluetooth SCO
  /// communication device, and configures `audio_session` for 48 kHz USAGE_MEDIA.
  Future<AudioDiagnostics> enforceMediaMode() async {
    return _invokeNativeGuard('enforceMediaMode');
  }

  /// Must be called immediately after closing the Oboe recording stream.
  Future<AudioDiagnostics> purgeAfterRecording() async {
    return _invokeNativeGuard('purgeAfterRecording');
  }

  /// Queries hardware audio capabilities without mutating active session state.
  Future<AudioDiagnostics> getDiagnostics() async {
    try {
      final AudioSession session = await AudioSession.instance;
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>(
        'getAudioDiagnostics',
      );
      if (raw == null) {
        return AudioDiagnostics.error(
          'Native audio diagnostics channel returned null.',
        );
      }
      return AudioDiagnostics.fromPlatformMap(
        raw,
        audioSessionConfigured: session.isConfigured,
      );
    } on PlatformException catch (exc) {
      return AudioDiagnostics.error(
        'PlatformException(${exc.code}): ${exc.message ?? 'unknown error'}',
      );
    } on MissingPluginException catch (exc) {
      return AudioDiagnostics.error('Native channel unavailable: $exc');
    } on Object catch (exc) {
      return AudioDiagnostics.error(exc.toString());
    }
  }

  /// Requests or releases OS audio focus ONLY while the app is foregrounded
  /// or running an active typed foreground service (Android 15-17 compliance).
  Future<bool> setSessionActive(bool active) async {
    final AudioSession session = await AudioSession.instance;
    if (!session.isConfigured) {
      await session.configure(_studioMediaConfig);
    }
    return session.setActive(active);
  }

  Future<bool> startMediaProcessingGuard({
    required String title,
    required String text,
  }) async {
    try {
      final bool? started = await _channel.invokeMethod<bool>(
        'startMediaProcessingGuard',
        <String, String>{
          'title': title,
          'text': text,
        },
      );
      return started ?? false;
    } on Object {
      return false;
    }
  }

  Future<void> stopMediaProcessingGuard() async {
    try {
      await _channel.invokeMethod<bool>('stopMediaProcessingGuard');
    } on Object {
      // Safe no-op if service was already stopped.
    }
  }

  Future<StudioPermissionsSnapshot> checkPermissions() async {
    final PermissionStatus mic = await Permission.microphone.status;
    final PermissionStatus notif = await Permission.notification.status;
    return StudioPermissionsSnapshot(
      microphoneGranted: mic.isGranted,
      microphonePermanentlyDenied: mic.isPermanentlyDenied,
      notificationsGranted: notif.isGranted,
      notificationsPermanentlyDenied: notif.isPermanentlyDenied,
    );
  }

  Future<StudioPermissionsSnapshot> requestStudioPermissions() async {
    final PermissionStatus mic = await Permission.microphone.request();
    final PermissionStatus notif = await Permission.notification.request();
    return StudioPermissionsSnapshot(
      microphoneGranted: mic.isGranted,
      microphonePermanentlyDenied: mic.isPermanentlyDenied,
      notificationsGranted: notif.isGranted,
      notificationsPermanentlyDenied: notif.isPermanentlyDenied,
    );
  }

  Future<bool> openSystemSettings() => openAppSettings();

  Future<AudioDiagnostics> _invokeNativeGuard(String method) async {
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>(method);
      if (raw == null) {
        return AudioDiagnostics.error(
          'Native $method returned null diagnostics.',
        );
      }
      final AudioSession session = await AudioSession.instance;
      await session.configure(_studioMediaConfig);
      return AudioDiagnostics.fromPlatformMap(
        raw,
        audioSessionConfigured: session.isConfigured,
      );
    } on PlatformException catch (exc) {
      final String msg = exc.message ?? 'unknown error';
      return AudioDiagnostics.error('PlatformException(${exc.code}): $msg');
    } on MissingPluginException catch (exc) {
      return AudioDiagnostics.error('Native channel unavailable: $exc');
    } on Object catch (exc) {
      return AudioDiagnostics.error(exc.toString());
    }
  }
}
