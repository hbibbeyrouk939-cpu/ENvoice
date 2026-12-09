import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Current user-selected or default public export destination on Android.
@immutable
final class ExportDestinationInfo {
  const ExportDestinationInfo({
    required this.isCustomFolder,
    required this.displayName,
    this.treeUri,
  });

  const ExportDestinationInfo.defaultDownloads()
      : isCustomFolder = false,
        displayName = 'Download/ENvoice',
        treeUri = null;

  factory ExportDestinationInfo.fromPlatformMap(Map<Object?, Object?> raw) {
    return ExportDestinationInfo(
      isCustomFolder: (raw['isCustomFolder'] as bool?) ?? false,
      displayName: (raw['displayName'] as String?) ?? 'Download/ENvoice',
      treeUri: raw['treeUri'] as String?,
    );
  }

  final bool isCustomFolder;
  final String displayName;
  final String? treeUri;
}

/// Telemetry returned when a file is mirrored into public storage (SAF / MediaStore).
@immutable
final class SavedPublicFileReport {
  const SavedPublicFileReport({
    required this.savedUri,
    required this.displayLocation,
    required this.folderName,
    required this.fileName,
    required this.usedCustomFolder,
    required this.sizeBytes,
  });

  factory SavedPublicFileReport.fromPlatformMap(Map<Object?, Object?> raw) {
    return SavedPublicFileReport(
      savedUri: (raw['savedUri'] as String?) ?? '',
      displayLocation: (raw['displayLocation'] as String?) ?? '',
      folderName: (raw['folderName'] as String?) ?? 'Download/ENvoice',
      fileName: (raw['fileName'] as String?) ?? '',
      usedCustomFolder: (raw['usedCustomFolder'] as bool?) ?? false,
      sizeBytes: (raw['sizeBytes'] as int?) ?? 0,
    );
  }

  final String savedUri;
  final String displayLocation;
  final String folderName;
  final String fileName;
  final bool usedCustomFolder;
  final int sizeBytes;
}

/// Typed Dart bridge over `MethodChannel('com.ateliervoice.studio/storage')`.
///
/// Backed by native Kotlin `StudioStorageManager` (SAF `ACTION_OPEN_DOCUMENT_TREE`,
/// zero-permission MediaStore `Download/ENvoice`, and `FileProvider` sharing).
final class StudioStorageBridge {
  const StudioStorageBridge();

  static const MethodChannel _channel = MethodChannel(
    'com.ateliervoice.studio/storage',
  );

  Future<ExportDestinationInfo> getExportDestination() async {
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>(
        'getExportDestination',
      );
      if (raw == null) {
        return const ExportDestinationInfo.defaultDownloads();
      }
      return ExportDestinationInfo.fromPlatformMap(raw);
    } on Object {
      return const ExportDestinationInfo.defaultDownloads();
    }
  }

  /// Launches Android's system folder picker (`ACTION_OPEN_DOCUMENT_TREE`).
  /// Returns `null` if the user cancels without choosing a folder.
  Future<ExportDestinationInfo?> pickExportFolder() async {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMapMethod<Object?, Object?>('pickExportFolder');
    if (raw == null) {
      return null;
    }
    return ExportDestinationInfo.fromPlatformMap(raw);
  }

  /// Clears any saved custom folder and restores default `Download/ENvoice`.
  Future<ExportDestinationInfo> clearCustomExportFolder() async {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMapMethod<Object?, Object?>(
      'clearCustomExportFolder',
    );
    if (raw == null) {
      return const ExportDestinationInfo.defaultDownloads();
    }
    return ExportDestinationInfo.fromPlatformMap(raw);
  }

  /// Saves a copy of [sourcePath] to the chosen SAF folder or `Download/ENvoice`.
  Future<SavedPublicFileReport> saveFileToDevice({
    required String sourcePath,
    String? fileName,
    String? mimeType,
  }) async {
    final Map<Object?, Object?>? raw =
        await _channel.invokeMapMethod<Object?, Object?>(
      'saveFileToDevice',
      <String, Object?>{
        'sourcePath': sourcePath,
        if (fileName != null) 'fileName': fileName,
        if (mimeType != null) 'mimeType': mimeType,
      },
    );
    if (raw == null) {
      throw StateError('saveFileToDevice returned null response.');
    }
    return SavedPublicFileReport.fromPlatformMap(raw);
  }

  /// Shares [sourcePath] to external apps (WhatsApp, CapCut, Drive, etc.) via FileProvider.
  Future<bool> shareFile({
    required String sourcePath,
    String? chooserTitle,
    String? mimeType,
  }) async {
    final bool? launched = await _channel.invokeMethod<bool>(
      'shareFile',
      <String, Object?>{
        'sourcePath': sourcePath,
        if (chooserTitle != null) 'chooserTitle': chooserTitle,
        if (mimeType != null) 'mimeType': mimeType,
      },
    );
    return launched ?? false;
  }
}
