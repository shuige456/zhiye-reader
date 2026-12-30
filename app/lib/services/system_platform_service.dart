import 'package:flutter/services.dart';

/// Thin bridge to Android's system capabilities. Everything is best-effort:
/// desktop/test embeddings without the channel simply report unavailable.
abstract final class SystemPlatformService {
  static const MethodChannel _channel = MethodChannel('reader_app/system');

  /// Opens a full external HTTPS URL in the system browser. The app itself
  /// never embeds a web view and declares no INTERNET permission.
  static bool isAllowedExternalUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty;
  }

  static Future<bool> openExternalUrl(String url) async {
    if (!isAllowedExternalUrl(url)) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'openExternalUrl',
            <String, Object>{'url': url.trim()},
          ) ??
          false;
    } on Object {
      return false;
    }
  }

  /// Android 12+ wallpaper-derived accent, or null when unavailable.
  static Future<Color?> systemAccentColor() async {
    try {
      final argb = await _channel.invokeMethod<int>('getSystemAccentColor');
      if (argb == null) return null;
      return Color(argb | 0xFF000000);
    } on Object {
      return null;
    }
  }

  /// Overridable with `--dart-define=ZLIBRARY_URL=https://...` at build time.
  static const String zLibraryUrl = String.fromEnvironment(
    'ZLIBRARY_URL',
    defaultValue: 'https://zh.declaude.ru/',
  );

  static Future<bool> openZLibrary() => openExternalUrl(zLibraryUrl);
}
