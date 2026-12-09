import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Persists ENvoice's dual-theme appearance preference (`light`, `dark`, `system`)
/// in the app's private support directory so the user's choice survives restarts
/// with zero third-party storage plugins.
class StudioThemeController extends ChangeNotifier {
  StudioThemeController({ThemeMode initialMode = ThemeMode.system})
      : _themeMode = initialMode;

  ThemeMode _themeMode;
  bool _loaded = false;

  ThemeMode get themeMode => _themeMode;
  bool get isLoaded => _loaded;

  /// Human-readable editorial theme label.
  String get label {
    switch (_themeMode) {
      case ThemeMode.light:
        return 'Velvet Editorial (Light)';
      case ThemeMode.dark:
        return 'Velvet Noir (Dark)';
      case ThemeMode.system:
        return 'Follow System';
    }
  }

  /// Resolves whether the active surface is currently dark given [platformBrightness].
  bool isEffectiveDark(Brightness platformBrightness) {
    switch (_themeMode) {
      case ThemeMode.light:
        return false;
      case ThemeMode.dark:
        return true;
      case ThemeMode.system:
        return platformBrightness == Brightness.dark;
    }
  }

  Future<File> _prefsFile() async {
    final Directory support = await getApplicationSupportDirectory();
    final Directory dir = Directory(p.join(support.path, 'envoice_studio'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'theme_prefs.json'));
  }

  Future<void> load() async {
    try {
      final File file = await _prefsFile();
      if (file.existsSync()) {
        final Object? decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, Object?>) {
          final String? raw = decoded['themeMode'] as String?;
          final ThemeMode parsed = _parseMode(raw);
          if (parsed != _themeMode) {
            _themeMode = parsed;
          }
        }
      }
    } on Object {
      // Keep default ThemeMode.system if disk preference is unreadable.
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) {
      return;
    }
    _themeMode = mode;
    notifyListeners();
    try {
      final File file = await _prefsFile();
      await file.writeAsString(
        jsonEncode(<String, dynamic>{
          'themeMode': _serializeMode(mode),
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        }),
        flush: true,
      );
    } on Object {
      // Non-fatal: in-memory state already reflects the user's choice.
    }
  }

  /// Cycles Light -> Dark -> System for quick toolbar toggling if desired.
  Future<void> cycleThemeMode() {
    switch (_themeMode) {
      case ThemeMode.light:
        return setThemeMode(ThemeMode.dark);
      case ThemeMode.dark:
        return setThemeMode(ThemeMode.system);
      case ThemeMode.system:
        return setThemeMode(ThemeMode.light);
    }
  }

  /// Keeps Android status bar and navigation bar chrome aligned with the
  /// Velvet Editorial (#F1EBDD) or Velvet Noir (#171514) canvas.
  static SystemUiOverlayStyle overlayStyleFor({required bool isDark}) {
    if (isDark) {
      return const SystemUiOverlayStyle(
        statusBarColor: Color(0xFF171514),
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Color(0xFF171514),
        systemNavigationBarIconBrightness: Brightness.light,
        systemNavigationBarDividerColor: Color(0xFF3A3230),
      );
    }
    return const SystemUiOverlayStyle(
      statusBarColor: Color(0xFFF1EBDD),
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFFF1EBDD),
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Color(0xFFD5C9B4),
    );
  }

  static ThemeMode _parseMode(String? raw) {
    switch (raw) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      case 'system':
      default:
        return ThemeMode.system;
    }
  }

  static String _serializeMode(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.light:
        return 'light';
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
    }
  }
}
