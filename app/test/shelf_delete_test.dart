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
import 'package:reader_app/services/import_service.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('shelf removal repository', () {
    late AppDatabase db;
    late LibraryRepository repository;
    late Directory tempDir;
    late Directory appDocuments;
    late File originalFile;
    late ImportService imports;
    late Book target;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('reader_delete_');
      originalFile = File(p.join(tempDir.path, 'originals', '再读一次.txt'));
      originalFile.parent.createSync(recursive: true);
      originalFile.writeAsStringSync('第一段。\n第二段。');
      appDocuments = Directory(p.join(tempDir.path, 'app-docs'))
        ..createSync(recursive: true);
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = LibraryRepository(db);
      imports = ImportService(
        database: db,
        documentsDirectory: () async => appDocuments,
        pickBooks: () async => [],
      );
      final imported = await imports.importPicked([
        PickedBook(path: originalFile.path, name: '再读一次.txt'),
      ]);
      expect(imported.failures, isEmpty);
      target = imported.imported.single;
      await _seedDerivedData(db, bookId: target.id, prefix: 'target');
      await repository.addImportedBook(
        BooksCompanion.insert(
          id: 'keep-book',
          title: '留下的书',
          author: const Value('另一作者'),
          format: BookFormat.txt,
          filePath: '/books/keep-book.txt',
          fileHash: 'hash-keep-book',
          fileSize: 20,
          addedAt: DateTime.utc(2026, 12, 29),
        ),
      );
      await _seedDerivedData(db, bookId: 'keep-book', prefix: 'keep');
      await db
          .into(db.settings)
          .insert(
            SettingsCompanion.insert(
              key: 'reader.appearance',
              valueJson: '{"theme":"paper"}',
            ),
          );
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('removes database rows and progress only, keeping both files and other books', () async {
      final appCopy = File(target.filePath);
      expect(originalFile.existsSync(), isTrue);
      expect(appCopy.existsSync(), isTrue);
      final originalBytes = originalFile.readAsBytesSync();
      final appCopyBytes = appCopy.readAsBytesSync();

      await repository.removeFromShelf(target.id);

      expect(await repository.findBookById(target.id), isNull);
      expect(await repository.findBookById('keep-book'), isNotNull);
      expect(await _rowsForBook(db, target.id), everyElement(isEmpty));
      expect(
        await repository.readProgressFor([target.id, 'keep-book']),
        containsPair('keep-book', isA<ReadingProgress>()),
      );
      expect(
        (await repository.readProgressFor([target.id, 'keep-book']))
            .containsKey(target.id),
        isFalse,
      );
      expect(await _settingValue(db, 'reader.appearance'), isNotNull);
      expect(
        await _hasSetting(db, LibraryRepository.progressKeyFor(target.id)),
        isFalse,
      );
      expect(
        await _hasSetting(db, LibraryRepository.progressKeyFor('keep-book')),
        isTrue,
      );

      expect(originalFile.existsSync(), isTrue);
      expect(originalFile.readAsBytesSync(), originalBytes);
      expect(appCopy.existsSync(), isTrue);
      expect(appCopy.readAsBytesSync(), appCopyBytes);
      final shelf = await repository.watchShelfEntries().first;
      expect(shelf.map((entry) => entry.book.id), ['keep-book']);
      final keepChapters = await repository.chaptersOf('keep-book');
      expect(keepChapters, hasLength(1));
      expect(
        await (db.select(
          db.bookmarks,
        )..where((t) => t.bookId.equals('keep-book'))).get(),
        isNotEmpty,
      );
      expect(
        await (db.select(
          db.highlights,
        )..where((t) => t.bookId.equals('keep-book'))).get(),
        isNotEmpty,
      );
    });

    test(
      'importing the same file after removal starts again with no progress',
      () async {
        await repository.touchLastOpened(target.id, DateTime.utc(2026, 12, 30));
        await repository.removeFromShelf(target.id);

        final again = await imports.importPicked([
          PickedBook(path: originalFile.path, name: '再读一次.txt'),
        ]);

        expect(again.failures, isEmpty);
        expect(again.duplicates, isEmpty);
        final reimported = again.imported.single;
        expect(reimported.id, target.id);
        expect(reimported.title, target.title);
        expect(reimported.lastOpenedAt, isNull);
        expect(await repository.readProgressFor([reimported.id]), isEmpty);
        expect(await repository.chaptersOf(reimported.id), isEmpty);
        final entries = await repository.watchShelfEntries().first;
        expect(entries.map((entry) => entry.book.id), contains(reimported.id));
        final restored = entries.firstWhere(
          (entry) => entry.book.id == reimported.id,
        );
        expect(restored.progressPercent, 0);
        expect(restored.progress, isNull);
        expect(originalFile.existsSync(), isTrue);
      },
    );
  });

  group('shelf long-press removal interface', () {
    late AppDatabase db;
    late LibraryRepository repository;
    late Directory tempDir;
    late File originalFile;
    late ImportService imports;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('reader_delete_ui_');
      originalFile = File(p.join(tempDir.path, 'originals', '书架上的书.txt'));
      originalFile.parent.createSync(recursive: true);
      originalFile.writeAsStringSync('保留在磁盘上的原文。');
      final appDocuments = Directory(p.join(tempDir.path, 'app-docs'))
        ..createSync(recursive: true);
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = LibraryRepository(db);
      imports = ImportService(
        database: db,
        documentsDirectory: () async => appDocuments,
        pickBooks: () async => [],
      );
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    ImportService scaffoldPicker() => ImportService(
      database: db,
      documentsDirectory: () async =>
          Directory(p.join(tempDir.path, 'app-docs')),
      pickBooks: () async => [],
    );

    Future<Book> seedOneBook() async {
      final result = await imports.importPicked([
        PickedBook(path: originalFile.path, name: '书架上的书.txt'),
      ]);
      final book = result.imported.single;
      await _seedDerivedData(db, bookId: book.id, prefix: 'target');
      await repository.touchLastOpened(book.id, DateTime.now().toUtc());
      return book;
    }

    Future<void> launch(WidgetTester tester) async {
      await tester.pumpWidget(
        ReaderApp(database: db, importService: scaffoldPicker()),
      );
      await tester.pumpAndSettle();
    }

    Future<void> disposeApp(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    }

    testWidgets(
      'one long press opens one confirmation; cancel keeps everything',
      (tester) async {
        final book = (await tester.runAsync(seedOneBook))!;
        await launch(tester);

        await tester.longPress(find.byKey(ValueKey('book-${book.id}')));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          find.byKey(const ValueKey('remove-book-dialog')),
          findsOneWidget,
        );
        expect(find.text('从书架移除？'), findsOneWidget);
        expect(find.textContaining('不会删除原文件'), findsOneWidget);
        expect(find.textContaining('书签、高亮和阅读进度会一并清理'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('remove-cancel')));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(find.byKey(ValueKey('book-${book.id}')), findsOneWidget);
        expect(await repository.findBookById(book.id), isNotNull);
        expect(await repository.chaptersOf(book.id), hasLength(1));
        expect(originalFile.existsSync(), isTrue);
        await disposeApp(tester);
      },
    );

    testWidgets(
      'confirm removes the row, its related data, and leaves the file',
      (tester) async {
        final book = (await tester.runAsync(seedOneBook))!;
        await launch(tester);
        expect(find.byKey(ValueKey('book-${book.id}')), findsOneWidget);

        await tester.longPress(find.byKey(ValueKey('book-${book.id}')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('remove-confirm')));
        await tester.pumpAndSettle();

        expect(find.byKey(ValueKey('book-${book.id}')), findsNothing);
        expect(find.byKey(const ValueKey('shelf-empty')), findsOneWidget);
        expect(find.text('已从书架移除，原文件仍然保留'), findsOneWidget);
        expect(await repository.findBookById(book.id), isNull);
        expect(await _rowsForBook(db, book.id), everyElement(isEmpty));
        expect(await repository.readProgressFor([book.id]), isEmpty);
        expect(originalFile.existsSync(), isTrue);
        expect(originalFile.readAsStringSync(), '保留在磁盘上的原文。');
        expect(File(book.filePath).existsSync(), isTrue);
        await disposeApp(tester);
      },
    );

    testWidgets(
      'long-pressing the continue card opens the same confirmation and cancel keeps it',
      (tester) async {
        final book = (await tester.runAsync(seedOneBook))!;
        await launch(tester);

        final card = find.byKey(const ValueKey('continue-reading-card'));
        expect(card, findsOneWidget);
        await tester.longPress(card);
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.textContaining('《${book.title}》'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('remove-cancel')));
        await tester.pumpAndSettle();
        expect(card, findsOneWidget);
        expect(await repository.findBookById(book.id), isNotNull);
        await disposeApp(tester);
      },
    );
  });
}

Future<void> _seedDerivedData(
  AppDatabase db, {
  required String bookId,
  required String prefix,
}) async {
  final chapterId = 'chapter-$prefix';
  final at = DateTime.utc(2026, 12, 30, 9);
  await db
      .into(db.chapters)
      .insert(
        ChaptersCompanion.insert(
          id: chapterId,
          bookId: bookId,
          chapterIndex: 0,
          title: '第一章',
          content: '第一段。\n第二段。',
          charCount: 9,
        ),
      );
  await db
      .into(db.positions)
      .insert(
        PositionsCompanion.insert(
          bookId: bookId,
          chapterId: chapterId,
          paragraphIndex: 1,
          charOffset: 2,
          updatedAt: at,
        ),
      );
  await db
      .into(db.bookmarks)
      .insert(
        BookmarksCompanion.insert(
          id: 'bookmark-$prefix',
          bookId: bookId,
          chapterId: chapterId,
          paragraphIndex: 1,
          charOffset: 0,
          excerpt: '第二段',
          createdAt: at,
        ),
      );
  await db
      .into(db.highlights)
      .insert(
        HighlightsCompanion.insert(
          id: 'highlight-$prefix',
          bookId: bookId,
          chapterId: chapterId,
          startParagraph: 0,
          startOffset: 0,
          endParagraph: 0,
          endOffset: 4,
          excerpt: '第一段',
          style: HighlightStyle.highlight,
          createdAt: at,
        ),
      );
  await db
      .into(db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: LibraryRepository.progressKeyFor(bookId),
          valueJson: ReadingProgress(
            chapterIndex: 0,
            paragraphIndex: 1,
            charOffset: 2,
            percent: 0.42,
            updatedAt: at,
          ).toJsonString(),
        ),
      );
}

Future<List<List<Object>>> _rowsForBook(AppDatabase db, String bookId) async {
  return [
    await (db.select(db.chapters)..where((t) => t.bookId.equals(bookId))).get(),
    await (db.select(
      db.positions,
    )..where((t) => t.bookId.equals(bookId))).get(),
    await (db.select(
      db.bookmarks,
    )..where((t) => t.bookId.equals(bookId))).get(),
    await (db.select(
      db.highlights,
    )..where((t) => t.bookId.equals(bookId))).get(),
  ];
}

Future<bool> _hasSetting(AppDatabase db, String key) async {
  final row = await (db.select(
    db.settings,
  )..where((t) => t.key.equals(key))).getSingleOrNull();
  return row != null;
}

Future<String?> _settingValue(AppDatabase db, String key) async {
  final row = await (db.select(
    db.settings,
  )..where((t) => t.key.equals(key))).getSingleOrNull();
  return row?.valueJson;
}
