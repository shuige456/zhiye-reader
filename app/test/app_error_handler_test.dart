import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ErrorCallback;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/services/app_error_handler.dart';

class _HostileToStringError {
  const _HostileToStringError();

  @override
  String toString() => throw StateError('toString exploded');
}

class _HostileRuntimeTypeError {
  @override
  Type get runtimeType => throw StateError('runtimeType exploded');

  @override
  String toString() => 'boom';
}

class _HostileStackTrace implements StackTrace {
  @override
  String toString() => throw StateError('stack trace exploded');
}

final List<AppErrorHandler> _installedHandlers = <AppErrorHandler>[];
late Directory _tmp;

int _double(int value) => value * 2;

File _file(Directory dir, String name) =>
    File('${dir.path}${Platform.pathSeparator}$name');

List<String> _names(Directory dir) {
  final names = dir
      .listSync()
      .map((entity) => entity.path.split(Platform.pathSeparator).last)
      .toList();
  names.sort();
  return names;
}

Future<List<Map<String, dynamic>>> _readEntries(
  Directory dir, {
  String name = AppErrorHandler.logFileName,
}) async {
  final file = _file(dir, name);
  if (!file.existsSync()) return <Map<String, dynamic>>[];
  final lines = await file.readAsLines();
  return lines
      .where((line) => line.isNotEmpty)
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .toList();
}

int _errorIndex(String message) {
  final match = RegExp(r'E(\d{2}) ').firstMatch(message);
  return match == null ? -1 : int.parse(match.group(1)!);
}

AppErrorHandler _installForTest({
  Directory? logDirectory,
  int maxLogBytes = AppErrorHandler.defaultMaxLogBytes,
  DateTime Function()? clock,
}) {
  final handler = AppErrorHandler.install(
    logDirectory: logDirectory ?? _tmp,
    maxLogBytes: maxLogBytes,
    clock: clock,
  );
  _installedHandlers.add(handler);
  return handler;
}

void main() {
  setUp(() async {
    _installedHandlers.clear();
    AppErrorHandler.uninstall();
    _tmp = await Directory.systemTemp.createTemp('reader_error_handler_test_');
  });

  tearDown(() async {
    for (final handler in _installedHandlers) {
      await handler.flush();
    }
    _installedHandlers.clear();
    AppErrorHandler.uninstall();
    if (_tmp.existsSync()) await _tmp.delete(recursive: true);
  });

  test('defaults and argument validation', () {
    expect(AppErrorHandler.defaultMaxLogBytes, 256 * 1024);
    expect(AppErrorHandler.minMaxLogBytes, 1024);
    expect(AppErrorHandler.logFileName, 'app-errors.log');
    expect(AppErrorHandler.archiveFileName, 'app-errors.log.1');
    expect(AppErrorHandler.defaultLogSubdirectory, 'logs');
    expect(AppErrorHandler.isInstalled, isFalse);
    expect(
      () => AppErrorHandler(logDirectory: _tmp, maxLogBytes: 512),
      throwsArgumentError,
    );
    expect(
      () => AppErrorHandler(
        logDirectory: _tmp,
        logDirectoryResolver: () async => _tmp,
      ),
      throwsArgumentError,
    );
    expect(
      AppErrorHandler(logDirectory: _tmp).maxLogBytes,
      AppErrorHandler.defaultMaxLogBytes,
    );
    expect(
      AppErrorHandler(logDirectory: _tmp, maxLogBytes: 2048).maxLogBytes,
      2048,
    );
  });

  test(
    'static recordError before install is a no-op and never throws',
    () async {
      expect(AppErrorHandler.isInstalled, isFalse);
      await expectLater(
        AppErrorHandler.recordError(
          StateError('before install'),
          StackTrace.current,
        ),
        completes,
      );
      await expectLater(
        AppErrorHandler.recordError(
          StateError('no stack'),
          null,
          context: 'ctx',
        ),
        completes,
      );
      await expectLater(
        AppErrorHandler.recordError(
          const _HostileToStringError(),
          _HostileStackTrace(),
        ),
        completes,
      );
      expect(_names(_tmp), isEmpty);
    },
  );

  test('record writes one JSON line with type, message, context, stack and UTC time', () async {
    final fixed = DateTime.utc(2026, 1, 2, 3, 4, 5, 6);
    final handler = AppErrorHandler(logDirectory: _tmp, clock: () => fixed);
    late StackTrace trace;
    try {
      throw StateError('reader parse failed');
    } catch (error, stack) {
      trace = stack;
      await handler.record(error, trace, source: 'parser', context: 'item 3');
    }

    await handler.flush();
    final file = _file(_tmp, AppErrorHandler.logFileName);
    expect(file.existsSync(), isTrue);
    final raw = await file.readAsString();
    expect(raw.endsWith('\n'), isTrue);
    expect('\n'.allMatches(raw).length, 1);

    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    final entry = entries.single;
    expect(entry['v'], 1);
    expect(entry['time'], '2026-01-02T03:04:05.006Z');
    expect(entry['source'], 'parser');
    expect(entry['type'], 'StateError');
    expect(entry['message'], contains('reader parse failed'));
    expect(entry['context'], 'item 3');
    // Runtime frames are file URIs in `flutter test`, so their path is
    // redacted to `<uri>`; only the frame structure must survive.
    expect(entry['stack'], contains('#0'));
    expect(entry.containsKey('truncated'), isFalse);
    expect(_names(_tmp), [AppErrorHandler.logFileName]);
  });

  test('record calls are serialized, flush awaits all writes, absent fields are omitted', () async {
    final handler = AppErrorHandler(logDirectory: _tmp);
    for (var i = 0; i < 25; i++) {
      unawaited(
        handler.record(FormatException('msg $i'), null, source: 'burst'),
      );
    }
    await handler.flush();

    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(25));
    for (var i = 0; i < 25; i++) {
      expect(entries[i]['message'], contains('msg $i'));
      expect(entries[i]['source'], 'burst');
      expect(entries[i].containsKey('context'), isFalse);
      expect(entries[i].containsKey('stack'), isFalse);
      expect(entries[i].containsKey('truncated'), isFalse);
    }
    expect(_file(_tmp, AppErrorHandler.archiveFileName).existsSync(), isFalse);
  });

  test(
    'rotates into a single archive and keeps both files within the cap',
    () async {
      const cap = 2048;
      final handler = AppErrorHandler(logDirectory: _tmp, maxLogBytes: cap);
      final padding = 'x' * 400;
      for (var i = 0; i < 60; i++) {
        unawaited(
          handler.record(
            StateError('E${i.toString().padLeft(2, '0')} $padding'),
            null,
          ),
        );
      }
      await handler.flush();

      final primary = _file(_tmp, AppErrorHandler.logFileName);
      final archive = _file(_tmp, AppErrorHandler.archiveFileName);
      expect(primary.existsSync(), isTrue);
      expect(archive.existsSync(), isTrue);
      expect(primary.lengthSync(), lessThanOrEqualTo(cap));
      expect(archive.lengthSync(), lessThanOrEqualTo(cap));
      expect(primary.lengthSync(), greaterThan(0));
      expect(archive.lengthSync(), greaterThan(0));
      expect(
        _names(_tmp),
        [AppErrorHandler.archiveFileName, AppErrorHandler.logFileName]..sort(),
      );

      final primaryEntries = await _readEntries(_tmp);
      final archiveEntries = await _readEntries(
        _tmp,
        name: AppErrorHandler.archiveFileName,
      );
      expect(primaryEntries, isNotEmpty);
      expect(archiveEntries, isNotEmpty);
      final primaryIndices = primaryEntries
          .map((entry) => _errorIndex(entry['message'] as String))
          .toList();
      final archiveIndices = archiveEntries
          .map((entry) => _errorIndex(entry['message'] as String))
          .toList();
      expect(primaryIndices, isNot(contains(-1)));
      expect(archiveIndices, isNot(contains(-1)));
      final combined = [...archiveIndices, ...primaryIndices];
      expect(combined.first, greaterThan(0));
      expect(combined.last, 59);
      expect(
        combined,
        List<int>.generate(60, (i) => i).sublist(combined.first),
      );
      expect(primaryEntries.last['message'], contains('E59'));
      expect(
        primaryEntries.every((entry) => entry['truncated'] == null),
        isTrue,
      );
      expect(
        archiveEntries.every((entry) => entry['truncated'] == null),
        isTrue,
      );
    },
  );

  test('a huge error message is clamped, marked truncated, and tail content is never logged', () async {
    const cap = AppErrorHandler.minMaxLogBytes;
    final handler = AppErrorHandler(logDirectory: _tmp, maxLogBytes: cap);
    final huge = '${'A' * 200000}SECRET_TAIL_MARKER';
    await handler.record(
      StateError(huge),
      StackTrace.current,
      context: 'c' * 5000,
      source: 'parser',
    );
    await handler.flush();

    final file = _file(_tmp, AppErrorHandler.logFileName);
    final bytes = file.readAsBytesSync();
    expect(bytes.length, lessThanOrEqualTo(cap));
    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    final entry = entries.single;
    expect(entry['truncated'], isTrue);
    expect(entry['source'], 'parser');
    expect(entry['type'], 'StateError');
    expect(entry['message'], isA<String>());
    expect((entry['message'] as String).length, lessThanOrEqualTo(400));
    expect(entry.containsKey('stack'), isFalse);
    expect(entry.containsKey('context'), isFalse);
    expect(file.readAsStringSync(), isNot(contains('SECRET_TAIL_MARKER')));
    expect(_file(_tmp, AppErrorHandler.archiveFileName).existsSync(), isFalse);
  });

  test(
    'at the default cap an enormous message is shortened while the stack stays',
    () async {
      final handler = AppErrorHandler(logDirectory: _tmp);
      final huge = '${'B' * 300000}SECRET_TAIL_MARKER';
      await handler.record(
        StateError(huge),
        StackTrace.current,
        context: 'c' * 5000,
        source: 'parser',
      );
      await handler.flush();

      final file = _file(_tmp, AppErrorHandler.logFileName);
      expect(file.lengthSync(), lessThan(AppErrorHandler.defaultMaxLogBytes));
      final entries = await _readEntries(_tmp);
      expect(entries, hasLength(1));
      final entry = entries.single;
      expect(entry['truncated'], isNull);
      expect(entry['source'], 'parser');
      final message = entry['message'] as String;
      expect(message.length, 1000);
      expect(message, endsWith('…'));
      expect(entry['stack'], contains('#0'));
      expect((entry['context'] as String).length, 200);
      expect(file.readAsStringSync(), isNot(contains('SECRET_TAIL_MARKER')));
    },
  );

  test('minimum cap clamps a huge unicode entry into one valid line', () async {
    final handler = AppErrorHandler(
      logDirectory: _tmp,
      maxLogBytes: AppErrorHandler.minMaxLogBytes,
    );
    await handler.record(
      StateError('${'😀' * 3000}END'),
      StackTrace.current,
      source: 's' * 500,
      context: '${'背' * 500}\n{"fake":true}',
    );
    await handler.flush();

    final file = _file(_tmp, AppErrorHandler.logFileName);
    final bytes = file.readAsBytesSync();
    expect(bytes.length, lessThanOrEqualTo(AppErrorHandler.minMaxLogBytes));
    final text = utf8.decode(bytes);
    expect('\n'.allMatches(text).length, 1);
    expect(text.endsWith('\n'), isTrue);
    final entry = jsonDecode(text.trim()) as Map<String, dynamic>;
    expect(entry['truncated'], isTrue);
    expect(entry['type'], 'StateError');
    expect(entry['source'], '${'s' * 31}…');
    expect((entry['source'] as String).runes.length, 32);
    expect(entry.containsKey('stack'), isFalse);
    expect(entry.containsKey('context'), isFalse);
    final message = entry['message'] as String;
    expect(message, isNotEmpty);
    expect(message.runes.length, lessThanOrEqualTo(400));
    for (var i = 0; i < message.length; i++) {
      final unit = message.codeUnitAt(i);
      if (unit >= 0xD800 && unit <= 0xDBFF) {
        expect(i + 1, lessThan(message.length));
        final next = message.codeUnitAt(i + 1);
        expect(next >= 0xDC00 && next <= 0xDFFF, isTrue);
        i++;
      } else {
        expect(unit >= 0xDC00 && unit <= 0xDFFF, isFalse);
      }
    }
  });

  test('newlines, forged JSON, separators and control characters stay inside one JSON line', () async {
    final handler = AppErrorHandler(logDirectory: _tmp);
    const hostile =
        'line1\nline2\r\n{"v":1,"time":"forged","message":"fake"}\u2028sep\u2029'
        '"quote"\\back\u0000nul\u001b[31mred\uFEFFbom';
    await handler.record(
      Exception(hostile),
      StackTrace.current,
      context: 'ctx\n{"fake":true}\u2028',
    );
    await handler.flush();

    final file = _file(_tmp, AppErrorHandler.logFileName);
    final text = file.readAsStringSync();
    final lines = text.split('\n');
    expect(lines.last, isEmpty);
    final physical = lines.sublist(0, lines.length - 1);
    expect(physical, hasLength(1));
    expect(text.contains('\r'), isFalse);
    expect(text.contains('\u2028'), isFalse);
    expect(text.contains('\u2029'), isFalse);
    final rawLine = physical.single;
    expect(rawLine.contains('\u001b'), isFalse);
    expect(rawLine.contains('\u0000'), isFalse);
    expect(rawLine, contains(r'\u2028'));

    final decoded = jsonDecode(rawLine) as Map<String, dynamic>;
    expect(decoded['v'], 1);
    expect(decoded['time'], isNot('forged'));
    expect(decoded['message'], 'Exception: $hostile');
    expect(decoded['context'], 'ctx\n{"fake":true}\u2028');
    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
  });

  test('errors whose toString, runtimeType or stack trace throw are still recorded', () async {
    final handler = AppErrorHandler(logDirectory: _tmp);
    await handler.record(
      const _HostileToStringError(),
      _HostileStackTrace(),
      context: 'ctx',
    );
    await handler.record(_HostileRuntimeTypeError(), StackTrace.current);
    await handler.flush();

    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(2));
    expect(entries[0]['type'], '_HostileToStringError');
    expect(entries[0]['message'], '<unprintable _HostileToStringError>');
    expect(entries[0]['stack'], '<unprintable stack trace>');
    expect(entries[0]['context'], 'ctx');
    expect(entries[1]['type'], 'Object');
    expect(entries[1]['message'], 'boom');
  });

  test('absolute paths, quoted paths and file/content URIs are redacted while code locations stay', () async {
    final handler = AppErrorHandler(logDirectory: _tmp);
    final winUnquoted = r'C:\Users\Alice\Books\PrivateNovel.epub';
    const winQuoted = "'C:\\Users\\Alice\\My Books\\Secret Title.epub'";
    const uri = 'file:///Users/alice/Documents/secret-book.epub';
    const contentUri = 'content://com.example.reader/books/secret%20book.epub';
    const posix = '/home/alice/private/novel.epub';
    const single = '/tmp/private.log';
    final message =
        'cannot read $winUnquoted or $winQuoted or $uri or $contentUri or '
        '$posix or $single '
        "path = '/home/alice/keys/token.txt' "
        'url https://example.com/a/b and package:reader_app/main.dart:12:3';
    final stack = StackTrace.fromString(
      '#0      Parser.parse (file:///home/alice/app/lib/parser.dart:10:5)\n'
      '#1      main (C:\\Users\\Alice\\app\\lib\\main.dart:3:3)\n'
      '#2      package:reader_app/main.dart 12:3',
    );
    await handler.record(StateError(message), stack);
    await handler.flush();

    final text = _file(_tmp, AppErrorHandler.logFileName).readAsStringSync();
    for (final secret in [
      'Alice',
      'alice',
      'PrivateNovel',
      'My Books',
      'Secret Title',
      'secret-book',
      'secret%20book',
      'novel.epub',
      'private.log',
      'token.txt',
      'parser.dart',
      'main.dart:3',
      'Documents',
    ]) {
      expect(text, isNot(contains(secret)), reason: 'leaked "$secret"');
    }
    final entry = (await _readEntries(_tmp)).single;
    final logged = entry['message'] as String;
    expect(logged, contains('<path>'));
    expect(logged, contains('<uri>'));
    expect(logged, contains("path = '<redacted>'"));
    expect(logged, contains('https://example.com/a/b'));
    expect(logged, contains('package:reader_app/main.dart:12:3'));
    expect(entry['stack'], contains('package:reader_app/main.dart 12:3'));
    expect(entry['stack'], contains('#2'));
    expect(entry['stack'], isNot(contains('file:///')));
  });

  test(
    'unwritable, unavailable or corrupt log locations never throw',
    () async {
      // (1) The log directory path is actually a regular file.
      final blocker = File(
        '${_tmp.path}${Platform.pathSeparator}not_a_directory',
      )..writeAsStringSync('x');
      final handler = AppErrorHandler(logDirectory: Directory(blocker.path));
      await expectLater(
        handler.record(StateError('cannot write here'), null),
        completes,
      );
      await handler.record(StateError('second failure'), StackTrace.current);
      await expectLater(handler.flush(), completes);
      expect(blocker.lengthSync(), 1);
      expect(blocker.readAsStringSync(), 'x');

      // (2) The resolver fails asynchronously (e.g. path_provider unavailable).
      final noPlugin = AppErrorHandler(
        logDirectoryResolver: () async =>
            throw StateError('path_provider unavailable'),
      );
      await expectLater(
        noPlugin.record(StateError('no private dir yet'), StackTrace.current),
        completes,
      );
      await expectLater(noPlugin.flush(), completes);

      // (3) A synchronous throw from the resolver is handled the same way.
      final syncThrow = AppErrorHandler(
        logDirectoryResolver: () => throw StateError('sync resolver failure'),
      );
      await expectLater(syncThrow.flush(), completes);
      await expectLater(
        syncThrow.record(StateError('sync resolver'), null),
        completes,
      );

      // (4) The log file path is occupied by a directory.
      final occupied = await Directory(
        '${_tmp.path}${Platform.pathSeparator}${AppErrorHandler.logFileName}',
      ).create();
      final handler2 = AppErrorHandler(logDirectory: _tmp);
      await expectLater(
        handler2.record(StateError('log path is a directory'), null),
        completes,
      );
      await expectLater(handler2.flush(), completes);
      expect(occupied.existsSync(), isTrue);
    },
  );

  test(
    'a pre-existing oversized primary log is discarded instead of archived',
    () async {
      const cap = 2048;
      final primary = _file(_tmp, AppErrorHandler.logFileName);
      primary.writeAsStringSync('LEGACY_GARBAGE ' * 500);
      expect(primary.lengthSync(), greaterThan(cap));
      final handler = AppErrorHandler(logDirectory: _tmp, maxLogBytes: cap);
      await handler.record(StateError('fresh error'), null);
      await handler.flush();

      expect(
        _file(_tmp, AppErrorHandler.archiveFileName).existsSync(),
        isFalse,
      );
      expect(primary.lengthSync(), lessThanOrEqualTo(cap));
      final text = primary.readAsStringSync();
      expect(text, isNot(contains('LEGACY_GARBAGE')));
      final entries = await _readEntries(_tmp);
      expect(entries, hasLength(1));
      expect(entries.single['message'], contains('fresh error'));
    },
  );

  test('normal returns, caught exceptions and successful async work are unaffected', () async {
    final handler = _installForTest();
    expect(AppErrorHandler.isInstalled, isTrue);
    expect(() => _double(21), returnsNormally);
    expect(_double(21), 42);

    var caughtSync = false;
    try {
      throw StateError('application handled this itself');
    } catch (_) {
      caughtSync = true;
    }
    expect(caughtSync, isTrue);

    var caughtAsync = false;
    try {
      await Future<void>.error(StateError('application caught async error'));
    } catch (_) {
      caughtAsync = true;
    }
    expect(caughtAsync, isTrue);
    expect(
      await Future<int>.delayed(const Duration(milliseconds: 5), () => 7),
      7,
    );

    await handler.flush();
    expect(_names(_tmp), isEmpty);
    await handler.record(StateError('manually recorded'), null);
    await handler.flush();
    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    expect(entries.single['message'], contains('manually recorded'));
  });

  test('runZonedGuarded + recordError captures uncaught async errors and still returns the result', () async {
    final handler = _installForTest();
    Object? capturedError;
    StackTrace? capturedStack;
    final result = await runZonedGuarded<Future<int>>(
      () async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        unawaited(
          Future<void>.delayed(const Duration(milliseconds: 5), () {
            throw StateError('zone async failure');
          }),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return 42;
      },
      (Object error, StackTrace stack) {
        capturedError = error;
        capturedStack = stack;
        unawaited(AppErrorHandler.recordError(error, stack, source: 'zone'));
      },
    );
    expect(result, 42);
    expect(capturedError, isA<StateError>());
    expect(capturedError.toString(), contains('zone async failure'));
    expect(capturedStack, isNotNull);
    await handler.flush();

    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    expect(entries.single['source'], 'zone');
    expect(entries.single['type'], 'StateError');
    expect(entries.single['message'], contains('zone async failure'));
    expect(entries.single['stack'], contains('#0'));
  });

  test('install keeps default FlutterError.presentError logging output and captures the error', () async {
    final originalOnError = FlutterError.onError;
    final originalDebugPrint = debugPrint;
    FlutterError.onError = null;
    final printed = <String>[];
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) printed.add(message);
    };
    addTearDown(() {
      FlutterError.onError = originalOnError;
      debugPrint = originalDebugPrint;
    });

    final handler = _installForTest();
    final details = FlutterErrorDetails(
      exception: StateError('default presenter failure'),
      stack: StackTrace.current,
      library: 'reader test',
    );
    expect(() => FlutterError.reportError(details), returnsNormally);
    await handler.flush();
    AppErrorHandler.uninstall();
    expect(FlutterError.onError, isNull);
    expect(printed.join(), contains('default presenter failure'));

    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    expect(entries.single['source'], 'flutter');
    expect(entries.single['type'], 'StateError');
    expect(entries.single['message'], contains('default presenter failure'));
    expect(entries.single['stack'], contains('#0'));
    expect(entries.single['library'], isNull);
  });

  test('install preserves a custom FlutterError handler, is idempotent and uninstall restores it', () async {
    final originalOnError = FlutterError.onError;
    final calls = <FlutterErrorDetails>[];
    void previousPresenter(FlutterErrorDetails details) => calls.add(details);
    FlutterError.onError = previousPresenter;
    addTearDown(() => FlutterError.onError = originalOnError);

    final handler = _installForTest();
    expect(AppErrorHandler.isInstalled, isTrue);
    final ignoredDir = Directory(
      '${_tmp.path}${Platform.pathSeparator}ignored',
    );
    final second = AppErrorHandler.install(logDirectory: ignoredDir);
    expect(identical(second, handler), isTrue);
    expect(ignoredDir.existsSync(), isFalse);

    final details = FlutterErrorDetails(
      exception: StateError('widget blew up in build'),
      stack: StackTrace.current,
      library: 'reader test',
    );
    expect(() => FlutterError.reportError(details), returnsNormally);
    await handler.flush();
    expect(calls, hasLength(1));
    expect(identical(calls.single, details), isTrue);
    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    expect(entries.single['source'], 'flutter');
    expect(entries.single['message'], contains('widget blew up in build'));
    expect(entries.single['stack'], contains('#0'));

    AppErrorHandler.uninstall();
    expect(AppErrorHandler.isInstalled, isFalse);
    expect(() => FlutterError.reportError(details), returnsNormally);
    expect(calls, hasLength(2));
    await handler.flush();
    expect(await _readEntries(_tmp), hasLength(1));
    expect(ignoredDir.existsSync(), isFalse);
  });

  test('a throwing or re-entrant previous FlutterError handler cannot crash or recurse', () async {
    final originalOnError = FlutterError.onError;
    var previousCalls = 0;
    void broken(FlutterErrorDetails details) {
      previousCalls++;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError('nested error'),
          library: 'nested',
        ),
      );
      throw StateError('presenter exploded');
    }

    FlutterError.onError = broken;
    addTearDown(() => FlutterError.onError = originalOnError);

    final handler = _installForTest();
    expect(
      () => FlutterError.reportError(
        FlutterErrorDetails(
          exception: StateError('top-level error'),
          stack: StackTrace.current,
        ),
      ),
      returnsNormally,
    );
    await handler.flush();
    expect(previousCalls, 1);
    final entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    expect(entries.single['message'], contains('top-level error'));
  });

  test('installed handler with a failing log directory still swallows framework errors', () async {
    final originalOnError = FlutterError.onError;
    addTearDown(() => FlutterError.onError = originalOnError);
    var previousCalls = 0;
    void previous(FlutterErrorDetails details) {
      previousCalls++;
    }

    FlutterError.onError = previous;

    final handler = AppErrorHandler.install(
      logDirectoryResolver: () async =>
          throw FileSystemException('private dir unavailable'),
    );
    _installedHandlers.add(handler);
    expect(
      () => FlutterError.reportError(
        FlutterErrorDetails(exception: StateError('unwritable dir failure')),
      ),
      returnsNormally,
    );
    await handler.flush();
    expect(previousCalls, 1);
    expect(_names(_tmp), isEmpty);
  });

  test('install captures PlatformDispatcher errors, calls the previous handler and always reports handled', () async {
    final dispatcher = PlatformDispatcher.instance;
    final originalPlatformOnError = dispatcher.onError;
    final originalFlutterOnError = FlutterError.onError;
    addTearDown(() {
      dispatcher.onError = originalPlatformOnError;
      FlutterError.onError = originalFlutterOnError;
    });

    var previousCalls = 0;
    bool previousReturnsFalse(Object error, StackTrace stack) {
      previousCalls++;
      return false;
    }

    dispatcher.onError = previousReturnsFalse;

    final handler = _installForTest();
    final error = StateError('root isolate unhandled error');
    final stack = StackTrace.current;
    expect(dispatcher.onError!(error, stack), isTrue);
    expect(previousCalls, 1);
    await handler.flush();
    var entries = await _readEntries(_tmp);
    expect(entries, hasLength(1));
    expect(entries.single['source'], 'platform');
    expect(entries.single['type'], 'StateError');
    expect(entries.single['message'], contains('root isolate unhandled error'));
    expect(entries.single['stack'], contains('#0'));

    AppErrorHandler.uninstall();
    expect(AppErrorHandler.isInstalled, isFalse);
    // The previous (returning false) handler is back in place.
    final ErrorCallback? restored = dispatcher.onError;
    expect(restored, isNotNull);
    expect(restored!(error, stack), isFalse);
    expect(previousCalls, 2);
    await handler.flush();
    expect(await _readEntries(_tmp), hasLength(1));

    bool previousThrows(Object error, StackTrace stack) {
      previousCalls++;
      throw StateError('previous platform handler exploded');
    }

    dispatcher.onError = previousThrows;
    final secondHandler = _installForTest();
    expect(identical(secondHandler, handler), isFalse);
    expect(dispatcher.onError!(StateError('second root error'), stack), isTrue);
    expect(previousCalls, 3);
    await secondHandler.flush();
    entries = await _readEntries(_tmp);
    expect(entries, hasLength(2));
    expect(entries.last['source'], 'platform');
    expect(entries.last['message'], contains('second root error'));

    AppErrorHandler.uninstall();
    // The throwing previous handler is restored and is no longer wrapped.
    expect(() => dispatcher.onError!(error, stack), throwsStateError);
    expect(previousCalls, 4);
    await secondHandler.flush();
    expect(await _readEntries(_tmp), hasLength(2));
  });
}
