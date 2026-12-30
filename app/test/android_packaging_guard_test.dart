// T5.3 Android packaging guard (static, read-only).
//
// These tests do NOT build the APK; they guard the release-packaging decisions so a
// future edit cannot silently drop R8/resource shrinking, add network permissions,
// restore the template label/icon/splash, or commit signing secrets.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

File _file(String relative) {
  // `flutter test` runs from app/; running from the repository root is also supported.
  for (final candidate in [relative, 'app/$relative']) {
    final file = File(candidate);
    if (file.existsSync()) return file;
  }
  fail('Expected file not found (from ${Directory.current.path}): $relative');
}

String _read(String relative) => _file(relative).readAsStringSync();

void main() {
  test(
    'AndroidManifest requests no permissions and keeps only the text query',
    () {
      final manifest = _read('android/app/src/main/AndroidManifest.xml');
      expect(
        manifest.contains('uses-permission'),
        isFalse,
        reason: 'A local-only reader must not request any Android permission',
      );
      expect(manifest.contains('android.permission.INTERNET'), isFalse);
      expect(
        manifest.contains('PROCESS_TEXT'),
        isTrue,
        reason:
            'Flutter embedding still queries text processors; not a permission',
      );
      expect(manifest, contains('android:label="@string/app_name"'));
      expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));
      expect(manifest, contains('@style/LaunchTheme'));
    },
  );

  test('display name is the product name 纸页阅读', () {
    final strings = _read('android/app/src/main/res/values/strings.xml');
    expect(strings, contains('<string name="app_name">纸页阅读</string>'));
  });

  test(
    'release enables R8 minify + resource shrinking with app proguard rules',
    () {
      final gradle = _read('android/app/build.gradle.kts');
      final releaseBlock = gradle.substring(gradle.indexOf('buildTypes {'));
      expect(releaseBlock, contains('isMinifyEnabled = true'));
      expect(releaseBlock, contains('isShrinkResources = true'));
      expect(
        releaseBlock,
        contains('getDefaultProguardFile("proguard-android-optimize.txt")'),
      );
      expect(releaseBlock, contains('"proguard-rules.pro"'));
    },
  );

  test(
    'signing reads external properties and falls back to debug without them',
    () {
      final gradle = _read('android/app/build.gradle.kts');
      expect(gradle, contains('READER_KEYSTORE_PROPERTIES'));
      expect(gradle, contains('_reader_release/key.properties'));
      expect(gradle, contains('signingConfigs.getByName("debug")'));
      expect(
        gradle,
        contains('Charsets.UTF_8'),
        reason:
            'Properties keys must be read as UTF-8 for non-ASCII Windows paths',
      );
      // No literals for passwords / aliases in the build script.
      expect(RegExp(r'storePassword\s*=\s*"').hasMatch(gradle), isFalse);
      expect(RegExp(r'keyPassword\s*=\s*"').hasMatch(gradle), isFalse);
      expect(RegExp(r'keyAlias\s*=\s*"').hasMatch(gradle), isFalse);
    },
  );

  test('proguard rules keep Flutter and the JNI bridge, but never disable obfuscation', () {
    final rules = _read('android/app/proguard-rules.pro');
    expect(rules, contains('-keep class io.flutter.** { *; }'));
    expect(rules, contains('-keep class com.github.dart_lang.jni.** { *; }'));
    expect(
      rules,
      contains('-keep class com.github.dart_lang.jni_flutter.** { *; }'),
    );
    expect(rules, contains('-keep class com.example.reader_app.** { *; }'));
    // Comments explain that pdf_reader / sqlite3 are Dart/native, not Java.
    expect(rules, contains('libapp.so'));
    expect(rules, contains('libsqlite3.so'));
    expect(
      RegExp(r'^\s*-dontobfuscate\s*$', multiLine: true).hasMatch(rules),
      isFalse,
    );
  });

  test('warm-paper icon, adaptive layers and splash resources exist', () {
    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      for (final name in [
        'ic_launcher.png',
        'ic_launcher_foreground.png',
        'ic_launcher_monochrome.png',
      ]) {
        final file = _file('android/app/src/main/res/mipmap-$density/$name');
        expect(
          file.lengthSync(),
          greaterThan(500),
          reason: 'mipmap-$density/$name should be a real raster asset',
        );
      }
    }
    final adaptive26 = _read(
      'android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml',
    );
    expect(adaptive26, contains('<adaptive-icon'));
    expect(adaptive26, contains('@color/ic_launcher_background'));
    expect(adaptive26, contains('@mipmap/ic_launcher_foreground'));
    final adaptive33 = _read(
      'android/app/src/main/res/mipmap-anydpi-v33/ic_launcher.xml',
    );
    expect(adaptive33, contains('<monochrome'));
    expect(adaptive33, contains('@mipmap/ic_launcher_monochrome'));

    final colors = _read('android/app/src/main/res/values/colors.xml');
    expect(colors, contains('<color name="splash_background">#F6F1E8</color>'));
    expect(
      colors,
      contains('<color name="ic_launcher_background">#F6F1E8</color>'),
    );

    for (final dir in ['drawable', 'drawable-v21']) {
      final splash = _read(
        'android/app/src/main/res/$dir/launch_background.xml',
      );
      expect(splash, contains('@color/splash_background'));
      expect(splash, contains('@drawable/launch_mark'));
      expect(splash.contains('@android:color/white'), isFalse);
      expect(splash, isNot(contains('<webview')));
      expect(splash, isNot(contains('<video')));
    }
    expect(
      _file('android/app/src/main/res/drawable-xxxhdpi/launch_mark.png')
          .lengthSync(),
      greaterThan(1000),
    );

    final v31 = _read('android/app/src/main/res/values-v31/styles.xml');
    expect(v31, contains('android:windowSplashScreenBackground'));
    expect(v31, contains('android:windowSplashScreenAnimatedIcon'));
    expect(
      _file('android/app/src/main/res/values-night-v31/styles.xml')
          .existsSync(),
      isTrue,
    );
  });

  test('signing secrets are git-ignored and real ones are absent from the repo', () {
    final gitignore = _read('android/.gitignore');
    expect(gitignore, contains('key.properties'));
    expect(gitignore, contains('**/*.jks'));
    expect(gitignore, contains('**/*.keystore'));
    // The repository itself must never contain a keystore or the properties file.
    final androidDir = Directory('android');
    final androidRoot = androidDir.existsSync()
        ? androidDir
        : Directory('app/android');
    final leaks = androidRoot
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) {
          final path = f.path.replaceAll('\\', '/');
          if (path.contains('/build/')) return false;
          final name = path.split('/').last;
          return name == 'key.properties' ||
              name.endsWith('.jks') ||
              name.endsWith('.keystore');
        })
        .map((f) => f.path)
        .toList();
    expect(
      leaks,
      isEmpty,
      reason:
          'Keystores/key.properties belong in _reader_release outside the repo',
    );
  });
}
