import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../ffi/dsp_bindings.dart';

/// Categorization of local ENvoice studio assets stored under `envoice_studio/`.
enum StudioLibraryCategory {
  recording('RAW', 'recordings'),
  aiMaster('AI MASTER', 'ai_masters'),
  exportAudio('MASTER', 'exports'),
  exportVideo('MP4 MASTER', 'exports');

  const StudioLibraryCategory(this.label, this.folderName);

  final String label;
  final String folderName;

  bool get isExport =>
      this == StudioLibraryCategory.exportAudio ||
      this == StudioLibraryCategory.exportVideo;

  bool get isMaster => this != StudioLibraryCategory.recording;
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
    this.estimatedLufs,
  });

  final String path;
  final String filename;
  final StudioLibraryCategory category;
  final int sizeBytes;
  final DateTime modifiedAt;
  final double? durationSec;
  final int? sampleRate;
  final int? numChannels;
  final double? estimatedLufs;

  String get displayTitle => p.basenameWithoutExtension(filename);
  String get extension => p.extension(filename).toLowerCase();
  bool get isVideo => extension == '.mp4' || extension == '.mov';
  bool get isMaster => category.isMaster;
  String get statusPill => isMaster ? 'MASTER' : 'RAW';
}

/// Manages listing, fast sampled LUFS estimation, safe renaming, and deleting of local files.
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
    if (!root.existsSync()) {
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
    if (!dir.existsSync()) {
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

      final FileStat stat = entity.statSync();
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
      double? estLufs;
      if (ext == '.wav') {
        try {
          final AtelierWavInfo info = AtelierDspEngine.probeWav(entity.path);
          durSec = info.durationSec;
          sr = info.sampleRate;
          ch = info.numChannels;
          estLufs = _estimateWavLufsFast(entity, info, stat.size);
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
          estimatedLufs: estLufs,
        ),
      );
    }
  }

  /// Fast O(1) strided loudness estimate (< 1.5 ms per file) sampling 8 windows across WAV body.
  static double? _estimateWavLufsFast(
    File file,
    AtelierWavInfo info,
    int fileSize,
  ) {
    final int bps = info.bitsPerSample ~/ 8;
    if (bps < 2 || bps > 4 || info.totalFrames <= 0 || fileSize <= 128) {
      return null;
    }
    final int blockAlign = bps * math.max(1, info.numChannels);
    const int headerSkip = 64;
    final int usableBytes = fileSize - headerSkip;
    if (usableBytes < blockAlign * 32) {
      return null;
    }

    RandomAccessFile? raf;
    try {
      raf = file.openSync();
      const int numWindows = 8;
      const int framesPerWin = 512;
      final int winBytes = framesPerWin * blockAlign;
      final List<double> winPowers = <double>[];

      for (int w = 0; w < numWindows; w++) {
        final double ratio = (w + 0.5) / numWindows;
        final int rawOffset = headerSkip + ((usableBytes - winBytes) * ratio).floor();
        final int alignedOffset =
            headerSkip + ((math.max(0, rawOffset - headerSkip) ~/ blockAlign) * blockAlign);
        if (alignedOffset + blockAlign >= fileSize) {
          continue;
        }
        raf.setPositionSync(alignedOffset);
        final Uint8List buf = raf.readSync(math.min(winBytes, fileSize - alignedOffset));
        final ByteData bd = ByteData.sublistView(buf);
        final int nSamples = buf.length ~/ bps;
        if (nSamples <= 0) {
          continue;
        }
        double sumSq = 0.0;
        if (info.audioFormat == 3 && bps == 4) {
          for (int i = 0; i < nSamples; i++) {
            final double s = bd.getFloat32(i * 4, Endian.little);
            if (s.isFinite) {
              sumSq += s * s;
            }
          }
        } else if (bps == 2) {
          for (int i = 0; i < nSamples; i++) {
            final double s = bd.getInt16(i * 2, Endian.little) / 32768.0;
            sumSq += s * s;
          }
        } else if (bps == 3) {
          for (int i = 0; i < nSamples; i++) {
            final int b0 = buf[i * 3];
            final int b1 = buf[i * 3 + 1];
            final int b2 = buf[i * 3 + 2];
            int v = b0 | (b1 << 8) | (b2 << 16);
            if ((v & 0x800000) != 0) {
              v |= -16777216;
            }
            final double s = v / 8388608.0;
            sumSq += s * s;
          }
        }
        final double meanPwr = sumSq / nSamples;
        if (meanPwr > 1e-9) {
          winPowers.add(meanPwr);
        }
      }
      if (winPowers.isEmpty) {
        return null;
      }
      double avgPwr = 0.0;
      for (final double pwr in winPowers) {
        avgPwr += pwr;
      }
      avgPwr /= winPowers.length;
      final double lufs = -0.691 + 10.0 * (math.log(avgPwr) / math.ln10);
      return lufs.clamp(-70.0, 0.0);
    } on Object {
      return null;
    } finally {
      try {
        raf?.closeSync();
      } on Object {
        // Ignore close error
      }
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
    if (File(nextPath).existsSync()) {
      throw StateError('A file named "$nextName" already exists.');
    }

    final File renamed = await File(entry.path).rename(nextPath);
    final FileStat stat = renamed.statSync();

    return StudioLibraryEntry(
      path: renamed.path,
      filename: nextName,
      category: entry.category,
      sizeBytes: stat.size,
      modifiedAt: stat.modified,
      durationSec: entry.durationSec,
      sampleRate: entry.sampleRate,
      numChannels: entry.numChannels,
      estimatedLufs: entry.estimatedLufs,
    );
  }

  Future<void> deleteEntry(StudioLibraryEntry entry) async {
    final File file = File(entry.path);
    if (file.existsSync()) {
      await file.delete();
    }
  }
}
