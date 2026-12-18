import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Persists ENvoice's Dark Engineering Studio theme configuration.
class StudioThemeController extends ChangeNotifier {
  StudioThemeController({ThemeMode initialMode = ThemeMode.dark})
      : _themeMode = initialMode;

  ThemeMode _themeMode;
  bool _loaded = false;

  ThemeMode get themeMode => _themeMode;
  bool get isLoaded => _loaded;

  String get label => 'Dark Engineering Studio (#0B0C0E)';

  bool isEffectiveDark(Brightness platformBrightness) => true;

  Future<File> _prefsFile() async {
    final Directory support = await getApplicationSupportDirectory();
    final Directory dir = Directory(p.join(support.path, 'envoice_studio'));
    if (!dir.existsSync()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, 'theme_prefs.json'));
  }

  Future<void> load() async {
    _themeMode = ThemeMode.dark;
    _loaded = true;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = ThemeMode.dark;
    notifyListeners();
    try {
      final File file = await _prefsFile();
      await file.writeAsString(
        jsonEncode(<String, Object>{
          'themeMode': 'dark',
          'updatedAt': DateTime.now().toUtc().toIso8601String(),
        }),
        flush: true,
      );
    } on Object {
      // Non-fatal
    }
  }

  /// Keeps Android status bar and navigation bar chrome locked to `#0B0C0E`.
  static SystemUiOverlayStyle overlayStyleFor({required bool isDark}) {
    return const SystemUiOverlayStyle(
      statusBarColor: Color(0xFF0B0C0E),
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Color(0xFF131519),
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Color(0xFF262A33),
    );
  }
}
