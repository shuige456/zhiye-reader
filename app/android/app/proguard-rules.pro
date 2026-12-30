# T5.3 release R8 rules for 纸页阅读 (reader_app).
#
# Applied only to the release build because isMinifyEnabled/isShrinkResources are
# enabled there. The Flutter Gradle plugin adds flutter_proguard_rules.pro and
# proguard-android-optimize.txt automatically; this file holds the app-level keeps.
#
# Keep rules here are deliberately narrow: over-keeping inflates the APK and hides
# dead code from R8. Never add `-dontobfuscate`.

# ---------------------------------------------------------------------------
# Flutter embedding
# Engine entry points are reached from libflutter.so through JNI (e.g. FlutterJNI,
# FlutterJNI.loadLibrary / native methods), from the manifest-generated keep rules
# (FlutterActivity), and via reflection for plugin registration/attach callbacks.
# Keep the embedding + plugin API names stable so native/engine lookups resolve.
# ---------------------------------------------------------------------------
-keep class io.flutter.app.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.loader.** { *; }
-keep class io.flutter.** { *; }

# ---------------------------------------------------------------------------
# App code
# MainActivity is the manifest launcher entry; GeneratedPluginRegistrant is invoked
# by the engine. Keeping the package is cheap (one tiny Kotlin file) and makes the
# reflection entry points explicit instead of relying on AAPT/R8 inference alone.
# ---------------------------------------------------------------------------
-keep class com.example.reader_app.** { *; }

# ---------------------------------------------------------------------------
# JNI bridge used by the sqlite3 Dart package (package:jni / jni_flutter)
# sqlite3 (3.9.x) is loaded through Dart FFI AND package:jni; native methods are
# resolved by name from the native side, so their Java classes/signatures must
# survive obfuscation. The plugins ship consumer rules too; these are the
# documented keeps repeated here so a plugin bump cannot silently drop them.
# ---------------------------------------------------------------------------
-keep class com.github.dart_lang.jni.** { *; }
-keep class com.github.dart_lang.jni_flutter.** { *; }

# sqlite3 / pdf_reader themselves have NO Java classes to keep:
# - package:sqlite3 ships libsqlite3.so (native asset) and Dart FFI bindings compiled
#   into libapp.so; the .so files are never renamed or removed by R8.
# - package:pdf_reader is pure Dart (also compiled AOT into libapp.so). Any optional
#   native Pdfium engine would ship as a .so, which R8 does not touch either.
# R8's keep above only protects the shared Java JNI bridge.

# ---------------------------------------------------------------------------
# Metadata used at runtime by reflection/annotations of the kept classes.
# ---------------------------------------------------------------------------
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod

# Do not let optional compile-only Play Core deferred-component references from
# the Flutter embedding fail the R8 missing-class check. They are never loaded.
-dontwarn com.google.android.play.core.**
