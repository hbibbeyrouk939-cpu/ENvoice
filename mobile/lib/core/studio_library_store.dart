import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../ffi/dsp_bindings.dart';

/// Categorization of local ENvoice studio assets stored under `envoice_studio/`.
enum StudioLibraryCategory {
  recording('Recordings', 'recordings'),
  aiMaster('AI Masters', 'ai_masters'),
  exportAudio('WAV Exports', 'exports'),
  exportVideo('MP4 Exports', 'exports');

  const StudioLibraryCategory(this.label, this.folderName);

  final String label;
  final String folderName;

  bool get isExport =>
      this == StudioLibraryCategory.exportAudio ||
      this == StudioLibraryCategory.exportVideo;
}

/// Immutable descriptor for a local recording, AI master, or exported master.
@immutable
final class StudioLibraryEntry {
  const StudioLibraryEntry({
    required this.path,
    required this.filename,
    required this.category,
    required this.sizeBytes,
    required this.modifiedAt,
    this.durationSec,
    this.sampleRate,
    this.numChannels,
  });

  final String path;
  final String filename;
  final StudioLibraryCategory category;
  final int sizeBytes;
  final DateTime modifiedAt;
  final double? durationSec;
  final int? sampleRate;
  final int? numChannels;

  String get displayTitle => p.basenameWithoutExtension(filename);
  String get extension => p.extension(filename).toLowerCase();
  bool get isVideo => extension == '.mp4' || extension == '.mov';
}

/// Manages listing, safe renaming, and deleting of local ENvoice studio files.
final class StudioLibraryStore {
  const StudioLibraryStore();

  static const String _rootFolder = 'envoice_studio';
  static final RegExp _invalidChars = RegExp(r'[^A-Za-z0-9\u0600-\u06FF._ -]+');

  Future<Directory> _rootDir() async {
    final Directory base = await getApplicationDocumentsDirectory();
    return Directory(p.join(base.path, _rootFolder));
  }

  /// Scans `recordings/`, `ai_masters/`, and `exports/` sorted newest-first.
  Future<List<StudioLibraryEntry>> listEntries() async {
    final Directory root = await _rootDir();
    if (!await root.exists()) {
      return const <StudioLibraryEntry>[];
    }

    final List<StudioLibraryEntry> items = <StudioLibraryEntry>[];
    await _scanDir(
      Directory(p.join(root.path, 'recordings')),
      defaultCategory: StudioLibraryCategory.recording,
      out: items,
    );
    await _scanDir(
      Directory(p.join(root.path, 'ai_masters')),
      defaultCategory: StudioLibraryCategory.aiMaster,
      out: items,
    );
    await _scanDir(
      Directory(p.join(root.path, 'exports')),
      defaultCategory: StudioLibraryCategory.exportAudio,
      out: items,
    );

    items.sort(
      (StudioLibraryEntry a, StudioLibraryEntry b) =>
          b.modifiedAt.compareTo(a.modifiedAt),
    );
    return items;
  }

  Future<void> _scanDir(
    Directory dir, {
    required StudioLibraryCategory defaultCategory,
    required List<StudioLibraryEntry> out,
  }) async {
    if (!await dir.exists()) {
      return;
    }

    await for (final FileSystemEntity entity in dir.list(followLinks: false)) {
      if (entity is! File) {
        continue;
      }
      final String name = p.basename(entity.path);
      if (name.startsWith('.') ||
          name.endsWith('.atelier_tmp') ||
          name.endsWith('.envoice_tmp')) {
        continue;
      }

      final String ext = p.extension(name).toLowerCase();
      if (ext != '.wav' && ext != '.mp4' && ext != '.mov' && ext != '.m4a') {
        continue;
      }

      final FileStat stat = await entity.stat();
      if (stat.size <= 0) {
        continue;
      }

      final StudioLibraryCategory cat =
          (defaultCategory == StudioLibraryCategory.exportAudio &&
                  (ext == '.mp4' || ext == '.mov'))
              ? StudioLibraryCategory.exportVideo
              : defaultCategory;

      double? durSec;
      int? sr;
      int? ch;
      if (ext == '.wav') {
        try {
          final AtelierWavInfo info = AtelierDspEngine.probeWav(entity.path);
          durSec = info.durationSec;
          sr = info.sampleRate;
          ch = info.numChannels;
        } on Object {
          // Leave audio metadata null if header is partial
        }
      }

      out.add(
        StudioLibraryEntry(
          path: entity.path,
          filename: name,
          category: cat,
          sizeBytes: stat.size,
          modifiedAt: stat.modified,
          durationSec: durSec,
          sampleRate: sr,
          numChannels: ch,
        ),
      );
    }
  }

  /// Safely renames [entry] in-place while preserving its file extension.
  Future<StudioLibraryEntry> renameEntry(
    StudioLibraryEntry entry,
    String rawNewStem,
  ) async {
    final String cleaned = rawNewStem
        .trim()
        .replaceAll(_invalidChars, '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');

    if (cleaned.isEmpty) {
      throw const FormatException('Enter a valid file name.');
    }

    final String ext = p.extension(entry.filename);
    final String nextName = '$cleaned$ext';
    final String nextPath = p.join(p.dirname(entry.path), nextName);

    if (nextPath == entry.path) {
      return entry;
    }
    if (await File(nextPath).exists()) {
      throw StateError('A file named "$nextName" already exists.');
    }

    final File renamed = await File(entry.path).rename(nextPath);
    final FileStat stat = await renamed.stat();

    return StudioLibraryEntry(
      path: renamed.path,
      filename: nextName,
      category: entry.category,
      sizeBytes: stat.size,
      modifiedAt: stat.modified,
      durationSec: entry.durationSec,
      sampleRate: entry.sampleRate,
      numChannels: entry.numChannels,
    );
  }

  Future<void> deleteEntry(StudioLibraryEntry entry) async {
    final File file = File(entry.path);
    if (await file.exists()) {
      await file.delete();
    }
  }
}
