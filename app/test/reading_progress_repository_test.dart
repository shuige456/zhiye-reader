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

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('reading progress persistence', () {
    late AppDatabase db;
    late LibraryRepository repository;
    final bookId = 'progress-book';

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = LibraryRepository(db);
      final now = DateTime.utc(2026, 12, 30, 10);
      await repository.addImportedBook(
        BooksCompanion.insert(
          id: bookId,
          title: '进度测试书',
          author: const Value('测试作者'),
          format: BookFormat.pdf,
          filePath: '../samples/纸页测试文档.pdf',
          fileHash: 'progress-hash',
          fileSize: 5417,
          addedAt: now.subtract(const Duration(hours: 1)),
          lastOpenedAt: Value(now.subtract(const Duration(minutes: 2))),
        ),
      );
      await db
          .into(db.settings)
          .insert(
            SettingsCompanion.insert(
              key: 'reader.appearance',
              valueJson: '{"theme":"paper"}',
            ),
          );
    });

    tearDown(() => db.close());

    test(
      'saveReadingProgress upserts one key and the live shelf emits updates',
      () async {
        final snapshots = <List<ShelfEntry>>[];
        final subscription = repository.watchShelfEntries().listen(
          snapshots.add,
        );
        addTearDown(subscription.cancel);

        await _eventually(() async => snapshots.isNotEmpty);
        expect(snapshots.last.single.progress, isNull);
        expect(snapshots.last.single.progressPercent, 0);

        final firstAt = DateTime.utc(2026, 12, 30, 10, 5);
        await repository.saveReadingProgress(
          bookId,
          ReadingProgress(chapterIndex: 1, percent: 0.5, updatedAt: firstAt),
        );
        await _eventually(
          () async => snapshots.last.single.progress?.updatedAt == firstAt,
        );
        expect(snapshots.last.single.progress!.chapterIndex, 1);
        expect(snapshots.last.single.progress!.percent, closeTo(0.5, 1e-9));
        expect(snapshots.last.single.progressPercent, 50);

        final secondAt = DateTime.utc(2026, 12, 30, 10, 6);
        await repository.saveReadingProgress(
          bookId,
          ReadingProgress(chapterIndex: 2, percent: 0.75, updatedAt: secondAt),
        );
        await _eventually(
          () async => snapshots.last.single.progress?.updatedAt == secondAt,
        );
        expect(snapshots.last.single.progress!.chapterIndex, 2);
        expect(snapshots.last.single.progressPercent, 75);

        final allSettingsRows = await db.select(db.settings).get();
        final progressRows = allSettingsRows
            .where(
              (row) => row.key.startsWith(LibraryRepository.progressKeyPrefix),
            )
            .toList();
        expect(progressRows, hasLength(1));
        expect(
          progressRows.single.key,
          LibraryRepository.progressKeyFor(bookId),
        );
        expect(await repository.readProgressFor([bookId]), hasLength(1));
        final appearance = await (db.select(
          db.settings,
        )..where((t) => t.key.equals('reader.appearance'))).getSingle();
        expect(appearance.valueJson, '{"theme":"paper"}');
        await subscription.cancel();
      },
    );

    testWidgets('the mounted shelf refresh reflects newly saved progress', (
      tester,
    ) async {
      final imports = ImportService(
        database: db,
        documentsDirectory: () async => Directory.systemTemp,
        pickBooks: () async => [],
      );
      await tester.pumpWidget(ReaderApp(database: db, importService: imports));
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('continue-reading-card'));
      expect(card, findsOneWidget);
      expect(find.text('0%'), findsOneWidget);

      await tester.runAsync(
        () => repository.saveReadingProgress(
          bookId,
          ReadingProgress(chapterIndex: 1, percent: 0.5),
        ),
      );
      await _waitFor(tester, () => find.text('50%').evaluate().isNotEmpty);
      expect(find.text('50%'), findsOneWidget);
      final row = tester.widget<Text>(
        find.byKey(ValueKey('book-progress-$bookId')),
      );
      expect(row.data, startsWith('进度 50%'));

      await tester.runAsync(
        () => repository.saveReadingProgress(
          bookId,
          ReadingProgress(chapterIndex: 3, percent: 1),
        ),
      );
      await _waitFor(tester, () => find.text('100%').evaluate().isNotEmpty);
      expect(find.text('100%'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      // Cancelling drift query streams hops through async onCancel and
      // zero-duration cleanup timers; let each hop run before teardown.
      for (var i = 0; i < 8; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
    });
  });
}

Future<void> _eventually(
  Future<bool> Function() condition, {
  int attempts = 80,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition was not met after $attempts attempts');
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 60,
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
