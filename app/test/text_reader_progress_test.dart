import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/reading_anchor.dart';
import 'package:reader_app/models/reading_progress.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/reading/text_reader_view.dart';
import 'package:reader_app/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets(
    'text page turns persist paragraph offsets and reopening restores the anchor',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        await tester.runAsync(db.close);
      });
      await tester.runAsync(db.ensureReady);
      final repository = LibraryRepository(db);
      final tempDirectory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('reader_t3_1_progress_'),
      );
      expect(tempDirectory, isNotNull);
      final fixtureFile = File(
        '${tempDirectory!.path}${Platform.pathSeparator}progress_fixture.txt',
      );
      final paragraphs = List.generate(
        12,
        (index) => '第${index + 1}个清晨。${'纸页安静地翻过一页，让目光慢下来。' * 4}',
      ).join('\n\n');
      final fixtureText = List.generate(
        3,
        (index) => '第${index + 1}章 夜色中的书页\n\n$paragraphs',
      ).join('\n\n');
      final fixtureBytes = utf8.encode(fixtureText);
      await tester.runAsync(
        () => fixtureFile.writeAsBytes(fixtureBytes, flush: true),
      );
      addTearDown(() async {
        // A prefetch started just before unmount can still be closing its
        // RandomAccessFile on Windows. Give it a moment, then clean up.
        for (var attempt = 0; attempt < 20; attempt++) {
          try {
            if (await tempDirectory.exists()) {
              await tempDirectory.delete(recursive: true);
            }
            return;
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
        }
      });
      final book = await tester.runAsync(
        () => repository.addImportedBook(
          BooksCompanion.insert(
            id: 'txt-progress-reader',
            title: '纸页上的星光',
            author: const Value('测试作者'),
            format: BookFormat.txt,
            filePath: fixtureFile.path,
            fileHash: 'txt-progress-reader-hash',
            fileSize: fixtureBytes.length,
            addedAt: DateTime.utc(2026, 12, 30),
          ),
        ),
      );
      expect(book, isNotNull);

      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Future<void> waitForTextReader() async {
        await tester.pump();
        for (var i = 0; i < 60; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
          if (find
                  .byKey(const ValueKey('text-reader-paged-view'))
                  .evaluate()
                  .isNotEmpty ||
              find
                  .byKey(const ValueKey('reader-error'))
                  .evaluate()
                  .isNotEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();
      }

      Future<ReadingProgress?> readProgress() async =>
          tester.runAsync<ReadingProgress?>(
            () async => (await repository.readProgressFor([book!.id]))[book.id],
          );

      await tester.pumpWidget(
        MaterialApp(
          theme: ReaderTheme.light,
          home: ReaderPage(book: book, repository: repository),
        ),
      );
      await waitForTextReader();
      expect(
        find.byKey(const ValueKey('text-reader-paged-view')),
        findsOneWidget,
      );
      final initialView = tester.widget<TextReaderView>(
        find.byType(TextReaderView),
      );
      expect(
        initialView.controller.pageCount,
        greaterThan(1),
        reason: 'the persistence fixture must span more than one page',
      );
      expect(await readProgress(), isNull);

      // Tap the right third of the reading area once. No toolbar is visible,
      // so this asks the controller for the next page.
      final controller = initialView.controller;
      final pageBeforeTap = controller.currentPageIndex;
      await tester.tapAt(const Offset(350, 320));
      await tester.pump();
      expect(
        controller.currentPageIndex,
        greaterThan(pageBeforeTap),
        reason: 'a right-third tap should turn to the next page',
      );

      ReadingProgress? saved;
      for (var i = 0; i < 100; i++) {
        saved = await readProgress();
        if (saved != null) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(saved, isNotNull);
      expect(saved!.chapterIndex, 0);
      expect(saved.paragraphIndex, greaterThan(0));
      expect(saved.charOffset, greaterThanOrEqualTo(0));
      expect(saved.percent, greaterThan(0));
      expect(saved.updatedAt, isNotNull);
      expect(saved.updatedAt!.isUtc, isTrue);

      // Unmount the reader, then reopen with the saved anchor to prove the
      // paragraph-level position is restored through the public ReaderPage API.
      await tester.pumpWidget(const SizedBox.shrink());
      // Flush drift's zero-duration stream-query cleanup timer.
      await tester.pump(const Duration(milliseconds: 1));
      final savedAnchor = ReadingAnchor(
        chapterIndex: saved.chapterIndex,
        paragraphIndex: saved.paragraphIndex,
        charOffset: saved.charOffset,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ReaderTheme.light,
          home: ReaderPage(
            key: const ValueKey('txt-progress-reopened'),
            book: book,
            initialPage: saved.chapterIndex,
            initialParagraphIndex: saved.paragraphIndex,
            initialCharOffset: saved.charOffset,
            repository: repository,
          ),
        ),
      );
      await waitForTextReader();
      final view = tester.widget<TextReaderView>(find.byType(TextReaderView));
      expect(view.controller.anchor, savedAnchor);
      expect(find.byKey(const ValueKey('reader-error')), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
