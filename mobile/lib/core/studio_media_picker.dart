import 'package:flutter/services.dart';

/// Strongly typed native Android SAF media picker bridge over
/// `MethodChannel('com.ateliervoice.studio/media_picker')`.
abstract interface class StudioMediaPicker {
  Future<String?> pickMediaPath({
    required List<String> mimeTypes,
    required List<String> allowedExtensions,
  });
}

/// Default native Android implementation backed by `MainActivity.kt`.
final class NativeStudioMediaPicker implements StudioMediaPicker {
  const NativeStudioMediaPicker();

  static const MethodChannel _channel = MethodChannel(
    'com.ateliervoice.studio/media_picker',
  );

  @override
  Future<String?> pickMediaPath({
    required List<String> mimeTypes,
    required List<String> allowedExtensions,
  }) async {
    final String? path = await _channel.invokeMethod<String>(
      'pickMediaFile',
      <String, Object>{
        'mimeTypes': mimeTypes,
        'allowedExtensions': allowedExtensions,
      },
    );
    if (path == null || path.isEmpty) {
      return null;
    }
    return path;
  }
}
