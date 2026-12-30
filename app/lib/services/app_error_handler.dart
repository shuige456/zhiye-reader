import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ErrorCallback;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Captures uncaught Dart / Flutter errors and keeps a small local-only log.
///
/// Privacy and safety rules:
///  * Logs are written only below the app-private directory returned by
///    [getApplicationSupportDirectory] (or an injected directory in tests).
///  * Nothing is sent anywhere; there is no network or third-party SDK code.
///  * Entries are JSON Lines, so exception text can never forge extra log
///    lines. Absolute file paths, `path = '...'` values and file/content URIs
///    are replaced with placeholders before writing.
///  * Messages, context and stack traces are truncated and code locations are
///    kept; book text is never read or logged by this class. Third-party
///    exception messages are truncated and path-redacted, and should still be
///    treated as potentially sensitive.
///
/// The log is a single primary file ([logFileName]) capped at [maxLogBytes].
/// When a new entry would overflow it, the primary file is rotated to
/// [archiveFileName] (the previous archive is replaced). A single oversized
/// entry is clamped so that both files always stay within the cap.
///
/// Call [install] once from `main` (after or before binding initialization)
/// and [uninstall] only in tests. Logging never throws and never rethrows an
/// application error.
class AppErrorHandler {
  AppErrorHandler({
    Directory? logDirectory,
    Future<Directory> Function()? logDirectoryResolver,
    this.maxLogBytes = defaultMaxLogBytes,
    DateTime Function()? clock,
  }) : _logDirectory = logDirectory,
       _logDirectoryResolver = logDirectoryResolver ?? defaultLogDirectory,
       _clock = clock ?? DateTime.now {
    if (maxLogBytes < minMaxLogBytes) {
      throw ArgumentError.value(
        maxLogBytes,
        'maxLogBytes',
        'must be at least $minMaxLogBytes bytes',
      );
    }
    if (logDirectory != null && logDirectoryResolver != null) {
      throw ArgumentError(
        'Provide either logDirectory or logDirectoryResolver, not both.',
      );
    }
  }

  /// 256 KiB per file: primary + one rotated archive = at most 512 KiB.
  static const int defaultMaxLogBytes = 256 * 1024;

  /// Smallest supported file cap. Keeps a compact JSON entry representable.
  static const int minMaxLogBytes = 1024;

  static const String logFileName = 'app-errors.log';
  static const String archiveFileName = 'app-errors.log.1';
  static const String defaultLogSubdirectory = 'logs';

  /// Upper bound for the main log file, including its trailing newline.
  final int maxLogBytes;

  final Directory? _logDirectory;
  final Future<Directory> Function() _logDirectoryResolver;
  final DateTime Function() _clock;

  Directory? _cachedLogDirectory;
  Future<void> _tail = Future<void>.value();

  static AppErrorHandler? _installed;

  /// Whether [install] currently owns the global error hooks.
  static bool get isInstalled => _installed != null;

  /// The app-private log directory: `<application support>/logs`.
  static Future<Directory> defaultLogDirectory() async {
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, defaultLogSubdirectory));
  }

  /// Installs this handler as the global Flutter and platform error sink.
  ///
  /// The previous [FlutterError.onError] (normally [FlutterError.presentError])
  /// is still invoked so the usual console diagnostics remain available. The
  /// previous [PlatformDispatcher.onError] is invoked too, but this handler
  /// always reports the error as handled (`true`) so it cannot crash the UI.
  ///
  /// Calling [install] again returns the already installed instance and does
  /// not stack handlers. Pair it with [uninstall] in tests.
  static AppErrorHandler install({
    Directory? logDirectory,
    Future<Directory> Function()? logDirectoryResolver,
    int maxLogBytes = defaultMaxLogBytes,
    DateTime Function()? clock,
  }) {
    final existing = _installed;
    if (existing != null) return existing;
    final handler = AppErrorHandler(
      logDirectory: logDirectory,
      logDirectoryResolver: logDirectoryResolver,
      maxLogBytes: maxLogBytes,
      clock: clock,
    );
    handler._install();
    _installed = handler;
    return handler;
  }

  /// Removes the installed hooks and restores the previous handlers.
  ///
  /// Handlers replaced by other code after [install] are left untouched.
  static void uninstall() {
    final handler = _installed;
    if (handler == null) return;
    _installed = null;
    handler._uninstall();
  }

  /// Records an error through the installed handler.
  ///
  /// Safe to call before [install]: it is then a no-op, so tests and early
  /// startup code never touch the real application log directory implicitly.
  /// The returned future completes after the write attempt and never fails.
  static Future<void> recordError(
    Object error,
    StackTrace? stackTrace, {
    String source = 'manual',
    String? context,
  }) {
    final handler = _installed;
    if (handler == null) return Future<void>.value();
    try {
      return handler.record(
        error,
        stackTrace,
        source: source,
        context: context,
      );
    } catch (_) {
      return Future<void>.value();
    }
  }

  /// Queues an error for writing. Never throws synchronously or asynchronously.
  ///
  /// Writes are serialized in call order. The returned future completes after
  /// this entry's write attempt (successful or not).
  Future<void> record(
    Object error,
    StackTrace? stackTrace, {
    String source = 'manual',
    String? context,
  }) {
    String? line;
    try {
      line = _encodeEntry(
        error: error,
        stackTrace: stackTrace,
        source: source,
        context: context,
      );
    } catch (_) {
      line = null;
    }
    if (line == null) return Future<void>.value();

    final entry = line;
    final next = _tail
        .then((_) => _appendEntry(entry))
        .catchError((Object _) {});
    _tail = next;
    return next;
  }

  /// Completes once every entry queued so far has had its write attempt.
  Future<void> flush() => _tail;

  // ---------------------------------------------------------------------------
  // Global hook wiring
  // ---------------------------------------------------------------------------

  FlutterExceptionHandler? _previousFlutterOnError;
  ErrorCallback? _previousPlatformOnError;
  bool _handlingFlutterError = false;

  late final FlutterExceptionHandler _flutterErrorHandler = _onFlutterError;
  late final ErrorCallback _platformErrorHandler = _onPlatformError;

  void _install() {
    _previousFlutterOnError = FlutterError.onError;
    _previousPlatformOnError = PlatformDispatcher.instance.onError;
    FlutterError.onError = _flutterErrorHandler;
    PlatformDispatcher.instance.onError = _platformErrorHandler;
  }

  void _uninstall() {
    if (identical(FlutterError.onError, _flutterErrorHandler)) {
      FlutterError.onError = _previousFlutterOnError;
    }
    if (identical(PlatformDispatcher.instance.onError, _platformErrorHandler)) {
      PlatformDispatcher.instance.onError = _previousPlatformOnError;
    }
  }

  void _scheduleRecord(
    Object error,
    StackTrace? stackTrace, {
    required String source,
  }) {
    try {
      unawaited(record(error, stackTrace, source: source));
    } catch (_) {
      // Logging must never become a new failure.
    }
  }

  void _onFlutterError(FlutterErrorDetails details) {
    // A re-entrant report (e.g. a broken previous handler that itself reports
    // an error) must not loop forever.
    if (_handlingFlutterError) return;
    _handlingFlutterError = true;
    try {
      _scheduleRecord(details.exception, details.stack, source: 'flutter');
      final previous = _previousFlutterOnError;
      try {
        if (previous != null) {
          previous(details);
        } else {
          FlutterError.presentError(details);
        }
      } catch (_) {
        // Preserve output, but never let a presenter failure crash the UI.
      }
    } finally {
      _handlingFlutterError = false;
    }
  }

  bool _onPlatformError(Object error, StackTrace stackTrace) {
    _scheduleRecord(error, stackTrace, source: 'platform');
    final previous = _previousPlatformOnError;
    if (previous != null) {
      try {
        previous(error, stackTrace);
      } catch (_) {
        // A broken previous handler must not let the error escape.
      }
    }
    // Always handled: never rethrow from the root isolate error callback.
    return true;
  }

  // ---------------------------------------------------------------------------
  // Log storage
  // ---------------------------------------------------------------------------

  Future<Directory?> _resolveLogDirectory() async {
    final explicit = _logDirectory;
    if (explicit != null) return explicit;
    final cached = _cachedLogDirectory;
    if (cached != null) return cached;
    try {
      final directory = await _logDirectoryResolver();
      _cachedLogDirectory = directory;
      return directory;
    } catch (_) {
      // e.g. path_provider is unavailable. Retry on the next error; do not
      // fall back to another location because logs must stay app-private.
      return null;
    }
  }

  Future<void> _appendEntry(String line) async {
    try {
      final directory = await _resolveLogDirectory();
      if (directory == null) return;
      await directory.create(recursive: true);

      final logFile = File(p.join(directory.path, logFileName));
      final archiveFile = File(p.join(directory.path, archiveFileName));

      var existingBytes = 0;
      try {
        existingBytes = await logFile.length();
      } on FileSystemException {
        existingBytes = 0;
      }

      final appendedBytes = utf8.encode('$line\n').length;
      if (existingBytes > 0 && existingBytes + appendedBytes > maxLogBytes) {
        if (existingBytes > maxLogBytes) {
          // A pre-existing oversized/corrupt log (e.g. from an older build):
          // never archive it, just discard it so it cannot break the cap.
          try {
            await logFile.writeAsString('', flush: true);
          } catch (_) {}
        } else {
          try {
            if (await archiveFile.exists()) await archiveFile.delete();
            await logFile.rename(archiveFile.path);
          } catch (_) {
            // If rotation is impossible (e.g. a locked file), drop the old
            // content so the size cap still holds.
            try {
              await logFile.writeAsString('', flush: true);
            } catch (_) {}
          }
        }
      }

      await logFile.writeAsString(
        '$line\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Disk full, permission denied, path is a file, etc.: never surface it.
    }
  }

  // ---------------------------------------------------------------------------
  // Entry encoding, clamping and sanitizing
  // ---------------------------------------------------------------------------

  String? _encodeEntry({
    required Object error,
    required StackTrace? stackTrace,
    required String source,
    String? context,
  }) {
    final time = _clock().toUtc().toIso8601String();
    final safeSource = _sanitize(source, maxCodePoints: 32, redactPaths: false);
    final type = _sanitize(
      _safeRuntimeType(error),
      maxCodePoints: 120,
      redactPaths: false,
    );
    final message = _sanitize(_safeRawMessage(error), maxCodePoints: 1000);
    final safeContext = context == null
        ? null
        : _sanitize(context, maxCodePoints: 200);

    String? stack;
    if (stackTrace != null) {
      String rawStack;
      try {
        rawStack = stackTrace.toString();
      } catch (_) {
        rawStack = '<unprintable stack trace>';
      }
      stack = _sanitize(rawStack, maxCodePoints: 6000);
    }

    final full = <String, Object?>{
      'v': 1,
      'time': time,
      'source': safeSource,
      'type': type,
      'message': message,
      if (safeContext != null && safeContext.isNotEmpty) 'context': safeContext,
      if (stack != null && stack.isNotEmpty) 'stack': stack,
    };
    if (_fits(full)) return _encodeJsonLine(full);

    // Oversized entry (huge message/stack or a small [maxLogBytes]): drop the
    // stack and context, mark it truncated, then shrink the message by binary
    // search until the complete JSON line fits the cap.
    final compactMessage = _truncateWithEllipsis(message, 400);
    final base = <String, Object?>{
      'v': 1,
      'time': time,
      'source': safeSource,
      'type': _truncateWithEllipsis(type, 60),
      'message': '',
      'truncated': true,
    };
    var low = 0;
    var high = compactMessage.runes.length;
    String? best;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      final candidate = <String, Object?>{
        ...base,
        'message': _prefixCodePoints(compactMessage, mid),
      };
      if (_fits(candidate)) {
        best = _encodeJsonLine(candidate);
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    if (best != null) return best;

    final minimal = <String, Object?>{
      'v': 1,
      'time': time,
      'type': 'error',
      'message': '',
      'truncated': true,
    };
    return _fits(minimal) ? _encodeJsonLine(minimal) : null;
  }

  bool _fits(Map<String, Object?> entry) {
    final bytes = utf8.encode('${_encodeJsonLine(entry)}\n').length;
    return bytes <= maxLogBytes;
  }

  static String _encodeJsonLine(Map<String, Object?> entry) {
    // JSON already escapes C0 controls and line terminators. U+2028/U+2029
    // are legal in JSON but are line breaks for some viewers, so escape them
    // too and keep every entry on exactly one physical line.
    return jsonEncode(entry)
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
  }

  static String _safeRuntimeType(Object error) {
    try {
      return error.runtimeType.toString();
    } catch (_) {
      return 'Object';
    }
  }

  static String _safeRawMessage(Object error) {
    try {
      return error.toString();
    } catch (_) {
      return '<unprintable ${_safeRuntimeType(error)}>';
    }
  }

  static final RegExp _uriPattern = RegExp(
    r'''(?:file|content)://[^\s"'<>]+''',
  );
  static final RegExp _quotedPathPattern = RegExp(
    r'''path\s*=\s*(?:'[^']*'|"[^"]*")''',
  );
  static final RegExp _quotedAbsolutePathPattern = RegExp(
    r'''(["'])(?:[A-Za-z]:[\\/]|\\\\|/)[^"'\r\n]*\1''',
  );
  static final RegExp _windowsPathPattern = RegExp(
    r'''(?<![A-Za-z0-9_])(?:[A-Za-z]:[\\/]|\\\\)[^\s"'<>|)]+''',
  );
  static final RegExp _posixPathPattern = RegExp(
    r'''(?<![\w:./\\-])/(?:[^\s"'<>)/]+/)*[^\s"'<>)/]+''',
  );

  static String _redactPaths(String input) {
    var output = input.replaceAll(_uriPattern, '<uri>');
    output = output.replaceAll(_quotedPathPattern, "path = '<redacted>'");
    output = output.replaceAll(_quotedAbsolutePathPattern, '<path>');
    output = output.replaceAll(_windowsPathPattern, '<path>');
    output = output.replaceAll(_posixPathPattern, '<path>');
    return output;
  }

  static String _sanitize(
    String input, {
    required int maxCodePoints,
    bool redactPaths = true,
  }) {
    // Bound the raw input before running regexes / normalization so a huge
    // exception message cannot spike memory during error handling.
    var raw = input;
    final hardLimit = maxCodePoints * 8;
    if (raw.length > hardLimit) raw = raw.substring(0, hardLimit);
    var text = _normalizeSurrogates(raw);
    text = _prefixCodePoints(text, maxCodePoints * 4);
    if (redactPaths) text = _redactPaths(text);
    return _truncateWithEllipsis(text, maxCodePoints);
  }

  static String _normalizeSurrogates(String input) {
    final output = StringBuffer();
    for (var i = 0; i < input.length; i++) {
      final unit = input.codeUnitAt(i);
      if (unit >= 0xD800 && unit <= 0xDBFF) {
        if (i + 1 < input.length) {
          final next = input.codeUnitAt(i + 1);
          if (next >= 0xDC00 && next <= 0xDFFF) {
            output
              ..writeCharCode(unit)
              ..writeCharCode(next);
            i++;
            continue;
          }
        }
        output.writeCharCode(0xFFFD);
      } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
        output.writeCharCode(0xFFFD);
      } else {
        output.writeCharCode(unit);
      }
    }
    return output.toString();
  }

  static String _prefixCodePoints(String input, int maxCodePoints) {
    if (maxCodePoints <= 0) return '';
    final runes = input.runes;
    if (runes.length <= maxCodePoints) return input;
    final output = StringBuffer();
    var count = 0;
    for (final rune in runes) {
      if (count >= maxCodePoints) break;
      output.writeCharCode(rune);
      count++;
    }
    return output.toString();
  }

  static String _truncateWithEllipsis(String input, int maxCodePoints) {
    if (maxCodePoints <= 0) return '';
    final runes = input.runes;
    if (runes.length <= maxCodePoints) return input;
    if (maxCodePoints == 1) return _prefixCodePoints(input, 1);
    return '${_prefixCodePoints(input, maxCodePoints - 1)}…';
  }
}
