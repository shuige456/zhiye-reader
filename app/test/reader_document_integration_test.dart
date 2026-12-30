import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/theme/app_theme.dart';

import 'support/pdf_fixtures.dart';

Book _book(BookFormat format, String path, {String? title}) {
  return Book(
    id: 'reader-integration-${format.name}',
    title: title ?? '统一阅读入口测试',
    format: format,
    filePath: path,
    fileHash: 'reader-integration-${format.name}-hash',
    fileSize: 1,
    addedAt: DateTime.utc(2026, 12, 30),
  );
}

Future<void> _waitForReader(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (find.byKey(const ValueKey('reader-error')).evaluate().isNotEmpty ||
        find
            .byKey(const ValueKey('text-reader-page-0'))
            .evaluate()
            .isNotEmpty ||
        find.byKey(const Key('pdf-page-view')).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  late AppDatabase db;
  late LibraryRepository repository;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    repository = LibraryRepository(db);
  });

  tearDownAll(() => db.close());

  testWidgets('TXT and EPUB use the same format-neutral reader opening path', (
    tester,
  ) async {
    final samples = <(BookFormat, String)>[
      (BookFormat.txt, '../samples/纸页上的星光.txt'),
      (BookFormat.epub, '../samples/纸页测试书_EPUB3.epub'),
    ];
    for (final (format, path) in samples) {
      await tester.pumpWidget(
        MaterialApp(
          theme: ReaderTheme.light,
          home: ReaderPage(
            key: ValueKey('reader-${format.name}'),
            book: _book(format, path),
            repository: repository,
          ),
        ),
      );
      await _waitForReader(tester);

      expect(find.byKey(const ValueKey('text-reader-view')), findsOneWidget);
      expect(find.byKey(const ValueKey('text-reader-page-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-error')), findsNothing);
      expect(find.byKey(const Key('reader-page')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    // Flush drift's zero-duration stream-query cleanup timer.
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets(
    'corrupt TXT, EPUB and PDF files show calm errors without uncaught exceptions',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('reader_ui_abnormal_');
      addTearDown(() {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
      File write(String name, List<int> bytes) {
        final file = File('${temp.path}${Platform.pathSeparator}$name');
        file.writeAsBytesSync(bytes, flush: true);
        return file;
      }

      final samples = <(BookFormat, String, String)>[
        (BookFormat.txt, write('empty.txt', const []).path, 'TXT 文件为空'),
        (
          BookFormat.epub,
          write('corrupt.epub', utf8.encode('not an epub')).path,
          'EPUB 文件损坏或格式不受支持',
        ),
        (
          BookFormat.pdf,
          write('corrupt.pdf', buildCorruptPdfFixture()).path,
          '无法打开这个 PDF：文件可能已损坏',
        ),
      ];
      for (final (format, path, message) in samples) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ReaderTheme.light,
            home: ReaderPage(
              key: ValueKey('abnormal-${format.name}'),
              book: _book(format, path),
              repository: repository,
            ),
          ),
        );
        await _waitForReader(tester);

        expect(find.byKey(const ValueKey('reader-error')), findsOneWidget);
        expect(find.text(message), findsOneWidget);
        expect(find.byKey(const Key('pdf-page-view')), findsNothing);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      // Flush drift's zero-duration stream-query cleanup timer.
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
