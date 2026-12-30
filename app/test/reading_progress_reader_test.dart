import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:reader_app/app.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/reading_progress.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/services/import_service.dart';
import 'package:reader_app/theme/app_theme.dart';
import 'package:reader_app/widgets/pdf_reader_view.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('reader progress writeback', () {
    late AppDatabase db;
    late LibraryRepository repository;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = LibraryRepository(db);
    });

    tearDown(() => db.close());

    testWidgets('page turns write the newest chapter and percentage', (
      tester,
    ) async {
      final book = await _seedPdf(repository, 'turn-book');
      await _pumpReader(tester, book, repository);
      await _waitForPdf(tester);
      expect(await _readProgress(tester, repository, book.id), isNull);

      await tester.fling(
        find.byKey(const Key('pdf-page-0')),
        const Offset(-500, 0),
        1200,
      );
      await tester.pumpAndSettle();
      await _waitUntilSaved(
        tester,
        repository,
        book.id,
        (progress) => progress?.chapterIndex == 1,
      );
      var saved = await _readProgress(tester, repository, book.id);
      expect(saved!.percent, closeTo(0.5, 1e-9));
      expect(saved.paragraphIndex, 0);
      expect(saved.charOffset, 0);
      expect(saved.updatedAt, isNotNull);
      expect(saved.updatedAt!.isUtc, isTrue);

      await tester.fling(
        find.byKey(const Key('pdf-page-1')),
        const Offset(-500, 0),
        1200,
      );
      await tester.pumpAndSettle();
      await _waitUntilSaved(
        tester,
        repository,
        book.id,
        (progress) => progress?.chapterIndex == 2,
      );
      saved = await _readProgress(tester, repository, book.id);
      expect(saved!.percent, closeTo(0.75, 1e-9));
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    });

    testWidgets('backgrounding writes the restored page without a page turn', (
      tester,
    ) async {
      final book = await _seedPdf(repository, 'background-book');
      await _pumpReader(tester, book, repository, initialPage: 2);
      await _waitForPdf(tester);
      expect(await _readProgress(tester, repository, book.id), isNull);

      for (final state in <AppLifecycleState>[
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.pump();
      }
      await _waitUntilSaved(
        tester,
        repository,
        book.id,
        (progress) => progress?.chapterIndex == 2,
      );
      final saved = await _readProgress(tester, repository, book.id);
      expect(saved!.percent, closeTo(0.75, 1e-9));
      expect(saved.chapterIndex, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await _unmount(tester);
    });

    testWidgets('leaving the reader flushes the restored page', (tester) async {
      final book = await _seedPdf(repository, 'exit-book');
      await _pumpReader(tester, book, repository, initialPage: 1);
      await _waitForPdf(tester);
      expect(await _readProgress(tester, repository, book.id), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
      await _waitUntilSaved(
        tester,
        repository,
        book.id,
        (progress) => progress?.chapterIndex == 1,
      );
      final saved = await _readProgress(tester, repository, book.id);
      expect(saved!.percent, closeTo(0.5, 1e-9));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('three abrupt reopens restore the last page from the file', (
    tester,
  ) async {
    for (final targetPage in <int>[1, 2, 3]) {
      final dir = Directory.systemTemp.createTempSync(
        'reader_progress_reopen_',
      );
      final file = File(p.join(dir.path, 'reader.sqlite'));
      AppDatabase? openDb;
      try {
        openDb = AppDatabase.forTesting(NativeDatabase(file));
        await tester.runAsync(openDb.ensureReady);
        final firstRepository = LibraryRepository(openDb);
        final now = DateTime.now().toUtc();
        final book = await tester.runAsync(
          () => firstRepository.addImportedBook(
            BooksCompanion.insert(
              id: 'reopen-$targetPage',
              title: '重开测试书$targetPage',
              author: const Value('测试作者'),
              format: BookFormat.pdf,
              filePath: '../samples/纸页测试文档.pdf',
              fileHash: 'reopen-hash-$targetPage',
              fileSize: 5417,
              addedAt: now.subtract(const Duration(hours: 1)),
              lastOpenedAt: Value(now.subtract(const Duration(minutes: 1))),
            ),
          ),
        );
        await _pumpReader(tester, book!, firstRepository);
        await _waitForPdf(tester);
        for (var page = 0; page < targetPage; page++) {
          await tester.fling(
            find.byKey(Key('pdf-page-$page')),
            const Offset(-500, 0),
            1200,
          );
          await tester.pumpAndSettle();
        }
        await _waitUntilSaved(
          tester,
          firstRepository,
          book.id,
          (progress) => progress?.chapterIndex == targetPage,
        );

        // Close the database while the reader is still alive: this is the
        // abrupt-reopen simulation (no dispose/lifecycle save is awaited).
        final closing = openDb;
        openDb = null;
        await tester.runAsync(closing.close);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();

        openDb = AppDatabase.forTesting(NativeDatabase(file));
        await tester.runAsync(openDb.ensureReady);
        final reopened = openDb;
        final imports = ImportService(
          database: reopened,
          documentsDirectory: () async => Directory.systemTemp,
          pickBooks: () async => [],
        );
        await tester.pumpWidget(
          ReaderApp(database: reopened, importService: imports),
        );
        await _waitFor(
          tester,
          () => find
              .byKey(const ValueKey('continue-reading-card'))
              .evaluate()
              .isNotEmpty,
        );
        final expectedPercent = ((targetPage + 1) / 4 * 100).round();
        await _waitFor(
          tester,
          () => find.text('$expectedPercent%').evaluate().isNotEmpty,
        );
        expect(find.text('$expectedPercent%'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('continue-reading-card')));
        await tester.pump();
        await _waitForPdf(tester);
        final view = tester.widget<PdfReaderView>(find.byType(PdfReaderView));
        expect(view.initialPage, targetPage);
        expect(find.byKey(Key('pdf-page-$targetPage')), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _unmount(tester);
      } finally {
        if (openDb != null) {
          final closing = openDb;
          openDb = null;
          await tester.runAsync(closing.close);
        }
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      }
    }
  });
}

Future<Book> _seedPdf(LibraryRepository repository, String id) async {
  final now = DateTime.now().toUtc();
  return repository.addImportedBook(
    BooksCompanion.insert(
      id: id,
      title: '进度测试书',
      author: const Value('测试作者'),
      format: BookFormat.pdf,
      filePath: '../samples/纸页测试文档.pdf',
      fileHash: 'hash-$id',
      fileSize: 5417,
      addedAt: now.subtract(const Duration(hours: 1)),
      lastOpenedAt: Value(now.subtract(const Duration(minutes: 1))),
    ),
  );
}

Future<void> _pumpReader(
  WidgetTester tester,
  Book book,
  LibraryRepository repository, {
  int initialPage = 0,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: ReaderTheme.light,
      home: ReaderPage(
        book: book,
        initialPage: initialPage,
        repository: repository,
      ),
    ),
  );
}

Future<void> _waitForPdf(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (find.byKey(const Key('pdf-page-view')).evaluate().isNotEmpty ||
        find.byKey(const ValueKey('reader-error')).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

Future<ReadingProgress?> _readProgress(
  WidgetTester tester,
  LibraryRepository repository,
  String bookId,
) async {
  final values = await tester.runAsync<Map<String, ReadingProgress>>(
    () => repository.readProgressFor([bookId]),
  );
  return values?[bookId];
}

Future<void> _waitUntilSaved(
  WidgetTester tester,
  LibraryRepository repository,
  String bookId,
  bool Function(ReadingProgress?) condition, {
  int attempts = 80,
}) async {
  ReadingProgress? latest;
  for (var i = 0; i < attempts; i++) {
    latest = await _readProgress(tester, repository, bookId);
    if (condition(latest)) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail(
    'saved progress did not reach the expected value after $attempts attempts '
    '(latest: chapter=${latest?.chapterIndex}, percent=${latest?.percent})',
  );
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 80,
}) async {
  for (var i = 0; i < attempts; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (condition()) return;
  }
  fail('condition was not met after $attempts attempts');
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 8; i++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
}
