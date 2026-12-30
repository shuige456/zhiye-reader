import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/app.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/reading_progress.dart';
import 'package:reader_app/models/shelf_entry.dart';
import 'package:reader_app/services/import_service.dart';
import 'package:reader_app/widgets/pdf_reader_view.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('ReadingProgress snapshot', () {
    test('round-trips the fields needed by the card and shelf', () {
      final parsed = ReadingProgress.tryParse(
        '{"chapterIndex":2,"paragraphIndex":3,"charOffset":10,'
        '"percent":0.426,"updatedAt":"2026-12-30T08:00:00.000Z"}',
      );
      expect(parsed, isNotNull);
      expect(parsed!.chapterIndex, 2);
      expect(parsed.paragraphIndex, 3);
      expect(parsed.charOffset, 10);
      expect(parsed.percent, closeTo(0.426, 1e-9));
      expect(parsed.updatedAt, DateTime.utc(2026, 12, 30, 8));

      final roundTrip = ReadingProgress.tryParse(parsed.toJsonString());
      expect(roundTrip, isNotNull);
      expect(roundTrip!.chapterIndex, 2);
      expect(roundTrip.percent, closeTo(0.426, 1e-9));
    });

    test('clamps percentages and rejects malformed or unsafe values', () {
      expect(
        ReadingProgress.tryParse('{"chapterIndex":0,"percent":1.7}')!.percent,
        1.0,
      );
      expect(
        ReadingProgress.tryParse('{"chapterIndex":0,"percent":-0.2}')!.percent,
        0.0,
      );
      for (final bad in <String>[
        'not-json',
        '[]',
        '{"chapterIndex":-1,"percent":0.2}',
        '{"chapterIndex":"1","percent":0.2}',
        '{"chapterIndex":1,"percent":"many"}',
        '{"chapterIndex":1,"percent":0.2,"updatedAt":"yesterday"}',
      ]) {
        expect(ReadingProgress.tryParse(bad), isNull, reason: bad);
      }
    });
  });

  test('last-read labels are local, readable, and stable across days', () {
    final now = DateTime(2026, 12, 30, 10, 0);
    expect(formatShelfLastRead(null, now: now), '尚未阅读');
    expect(
      formatShelfLastRead(DateTime(2026, 12, 30, 9, 5), now: now),
      '今天 09:05',
    );
    expect(
      formatShelfLastRead(DateTime(2026, 12, 29, 23, 10), now: now),
      '昨天 23:10',
    );
    expect(
      formatShelfLastRead(DateTime(2026, 12, 28, 9, 5), now: now),
      '12月28日 09:05',
    );
    expect(
      formatShelfLastRead(DateTime(2025, 12, 30, 9, 5), now: now),
      '2025年12月30日 09:05',
    );
    expect(shelfAuthorLabel(_book(id: 'a', addedAt: now)), '作者未知');
  });

  group('recent shelf repository', () {
    late AppDatabase db;
    late LibraryRepository repository;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = LibraryRepository(db);
      final now = DateTime(2026, 12, 30, 10);
      await repository.addImportedBook(
        BooksCompanion.insert(
          id: 'book-c',
          title: '最近的书',
          author: const Value('林白'),
          format: BookFormat.epub,
          filePath: '/books/c.epub',
          fileHash: 'hash-c',
          fileSize: 100,
          addedAt: now.subtract(const Duration(days: 3)),
          lastOpenedAt: Value(now.subtract(const Duration(minutes: 5))),
        ),
      );
      await repository.addImportedBook(
        BooksCompanion.insert(
          id: 'book-b',
          title: '更早读的书',
          author: const Value('周舟'),
          format: BookFormat.txt,
          filePath: '/books/b.txt',
          fileHash: 'hash-b',
          fileSize: 100,
          addedAt: now.subtract(const Duration(days: 2)),
          lastOpenedAt: Value(now.subtract(const Duration(minutes: 30))),
        ),
      );
      await repository.addImportedBook(
        BooksCompanion.insert(
          id: 'book-a',
          title: '还没读的书',
          format: BookFormat.pdf,
          filePath: '/books/a.pdf',
          fileHash: 'hash-a',
          fileSize: 100,
          addedAt: now.subtract(const Duration(days: 1)),
        ),
      );
      await _seedProgress(db, 'book-c', percent: 0.42, chapterIndex: 2);
      await _seedProgress(db, 'book-b', percent: 0.25, chapterIndex: 1);
    });

    tearDown(() => db.close());

    test(
      'orders by last read, keeps unread reachable, and reads progress',
      () async {
        final entries = await repository.watchShelfEntries().first;
        expect(entries.map((entry) => entry.book.id), [
          'book-c',
          'book-b',
          'book-a',
        ]);
        expect(entries[0].progressPercent, 42);
        expect(entries[0].progress!.chapterIndex, 2);
        expect(entries[1].progressPercent, 25);
        expect(entries[2].progressPercent, 0);
        expect(entries[2].progress, isNull);
        expect(entries[2].hasBeenRead, isFalse);
      },
    );

    test('opening a book re-emits a newly ordered shelf', () async {
      final next = repository.watchShelfEntries().firstWhere(
        (entries) => entries.first.book.id == 'book-a',
      );
      await repository.touchLastOpened(
        'book-a',
        DateTime.utc(2026, 12, 30, 10, 1),
      );
      final entries = await next;
      expect(entries.map((entry) => entry.book.id), [
        'book-a',
        'book-c',
        'book-b',
      ]);
      expect(entries.first.hasBeenRead, isTrue);
      expect(entries.first.progressPercent, 0);
    });
  });

  group('shelf interface', () {
    late AppDatabase db;
    late Directory tempDir;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      tempDir = Directory.systemTemp.createTempSync('reader_shelf_');
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    ImportService cancelPicker() => ImportService(
      database: db,
      documentsDirectory: () async => tempDir,
      pickBooks: () async => [],
    );

    Future<void> seedThreeBooks() async {
      final now = DateTime.now().toUtc();
      final repo = LibraryRepository(db);
      await repo.addImportedBook(
        BooksCompanion.insert(
          id: 'c',
          title: '最近的书',
          author: const Value('林白'),
          format: BookFormat.epub,
          filePath: '/books/c.epub',
          fileHash: 'hash-c',
          fileSize: 100,
          addedAt: now.subtract(const Duration(days: 3)),
          lastOpenedAt: Value(now.subtract(const Duration(minutes: 5))),
        ),
      );
      await repo.addImportedBook(
        BooksCompanion.insert(
          id: 'b',
          title: '更早读的书',
          author: const Value('周舟'),
          format: BookFormat.txt,
          filePath: '/books/b.txt',
          fileHash: 'hash-b',
          fileSize: 100,
          addedAt: now.subtract(const Duration(days: 2)),
          lastOpenedAt: Value(now.subtract(const Duration(minutes: 30))),
        ),
      );
      await repo.addImportedBook(
        BooksCompanion.insert(
          id: 'a',
          title: '还没读的书',
          format: BookFormat.pdf,
          filePath: '/books/a.pdf',
          fileHash: 'hash-a',
          fileSize: 100,
          addedAt: now.subtract(const Duration(days: 1)),
        ),
      );
      await _seedProgress(db, 'c', percent: 0.42, chapterIndex: 2);
      await _seedProgress(db, 'b', percent: 0.25, chapterIndex: 1);
    }

    Future<void> launch(WidgetTester tester) async {
      await tester.pumpWidget(
        ReaderApp(database: db, importService: cancelPicker()),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'continue card sits on top and rows show author, progress, time',
      (tester) async {
        // The redesigned continue card and rows are taller than the old
        // 800x600 default; give the lazy list enough room to lay out all
        // three books so the full ordering can be asserted.
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await seedThreeBooks();
        await launch(tester);

        final card = find.byKey(const ValueKey('continue-reading-card'));
        expect(card, findsOneWidget);
        expect(find.text('继续阅读'), findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('最近的书')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.text('42%')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: card, matching: find.textContaining('林白')),
          findsOneWidget,
        );
        expect(find.text('最近阅读'), findsOneWidget);
        expect(
          tester.getTopLeft(card).dy,
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('book-c'))).dy),
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('book-c'))).dy,
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('book-b'))).dy),
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('book-b'))).dy,
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('book-a'))).dy),
        );
        final rowB = tester.widget<Text>(
          find.byKey(const ValueKey('book-progress-b')),
        );
        expect(rowB.data, contains('进度 25%'));
        final rowA = tester.widget<Text>(
          find.byKey(const ValueKey('book-progress-a')),
        );
        expect(rowA.data, contains('进度 0%'));
        expect(rowA.data, contains('尚未阅读'));
        expect(find.text('作者未知'), findsOneWidget);
        expect(find.textContaining('推荐'), findsNothing);
        expect(find.textContaining('广告'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      },
    );

    testWidgets(
      'opening an unread row makes it the continue card after return',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await seedThreeBooks();
        await launch(tester);

        await tester.tap(find.byKey(const ValueKey('book-a')));
        await tester.pump();
        for (var i = 0; i < 30; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find
              .byKey(const ValueKey('reader-error'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('reader-page')), findsOneWidget);
        expect(find.byKey(const ValueKey('reader-error')), findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        final card = find.byKey(const ValueKey('continue-reading-card'));
        expect(card, findsOneWidget);
        expect(
          find.descendant(of: card, matching: find.text('还没读的书')),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(find.byKey(const ValueKey('book-a'))).dy,
          lessThan(tester.getTopLeft(find.byKey(const ValueKey('book-c'))).dy),
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 1));
      },
    );

    testWidgets('one tap on the continue card restores the saved PDF page', (
      tester,
    ) async {
      final now = DateTime.now().toUtc();
      await LibraryRepository(db).addImportedBook(
        BooksCompanion.insert(
          id: 'pdf-continue',
          title: '继续读的 PDF',
          author: const Value('纸页作者'),
          format: BookFormat.pdf,
          filePath: '../samples/纸页测试文档.pdf',
          fileHash: 'hash-pdf-continue',
          fileSize: 5417,
          addedAt: now.subtract(const Duration(hours: 1)),
          lastOpenedAt: Value(now.subtract(const Duration(minutes: 3))),
        ),
      );
      await db
          .into(db.settings)
          .insertOnConflictUpdate(
            SettingsCompanion.insert(
              key: LibraryRepository.progressKeyFor('pdf-continue'),
              valueJson: ReadingProgress(
                chapterIndex: 2,
                percent: 0.5,
                updatedAt: now.subtract(const Duration(minutes: 3)),
              ).toJsonString(),
            ),
          );
      await launch(tester);

      final card = find.byKey(const ValueKey('continue-reading-card'));
      expect(card, findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      await tester.tap(card);
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        if (find.byType(PdfReaderView).evaluate().isNotEmpty) break;
      }
      await tester.pumpAndSettle();
      expect(find.byType(PdfReaderView), findsOneWidget);
      expect(
        tester.widget<PdfReaderView>(find.byType(PdfReaderView)).initialPage,
        2,
      );
      expect(find.byKey(const ValueKey('shelf-page')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  });
}

Book _book({required String id, required DateTime addedAt}) {
  return Book(
    id: id,
    title: '无作者的书',
    format: BookFormat.txt,
    filePath: '/books/$id.txt',
    fileHash: 'hash-$id',
    fileSize: 10,
    addedAt: addedAt,
  );
}

Future<void> _seedProgress(
  AppDatabase db,
  String bookId, {
  required double percent,
  required int chapterIndex,
}) {
  return db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: LibraryRepository.progressKeyFor(bookId),
          valueJson: ReadingProgress(
            chapterIndex: chapterIndex,
            percent: percent,
          ).toJsonString(),
        ),
      );
}
