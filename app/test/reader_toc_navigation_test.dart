import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/reading/text_reader_view.dart';
import 'package:reader_app/services/document_loader.dart';
import 'package:reader_app/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repository;

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    repository = LibraryRepository(db);
  });

  tearDown(() => db.close());

  testWidgets('T3.3 TXT 目录高亮当前章，随机跳 5 次且底栏上一章下一章可用', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = '../samples/纸页上的星光.txt';
    final book = await tester.runAsync(
      () => repository.addImportedBook(
        BooksCompanion.insert(
          id: 'toc-txt-book',
          title: '纸页上的星光',
          author: const Value('纸页'),
          format: BookFormat.txt,
          filePath: path,
          fileHash: 'toc-txt-hash',
          fileSize: File(path).lengthSync(),
          addedAt: DateTime.utc(2026, 12, 30),
        ),
      ),
    );
    final toc = await tester.runAsync(() async {
      final source = await DocumentLoader.openBook(book!);
      final entries = List.of(source.toc);
      await source.dispose();
      return entries;
    });
    expect(toc, isNotNull);
    expect(toc!.length, greaterThanOrEqualTo(4));

    await _pumpReader(tester, book!, repository);
    await _waitForTextReader(tester);
    TextReaderView reader() =>
        tester.widget<TextReaderView>(find.byType(TextReaderView));
    expect(reader().controller.anchor.chapterIndex, 0);

    // Five chapter jumps through the drawer. The toolbar disappears so the
    // destination is judged by rendered text/controller state, not the sheet.
    for (final target in <int>[2, 0, 3, 1, 2]) {
      await _openToolbar(tester);
      await tester.tap(find.byKey(const ValueKey('reader-toolbar-toc')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-toc-sheet')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(
            ValueKey('reader-toc-entry-${reader().controller.chapterIndex}'),
          ),
          matching: find.byKey(const ValueKey('reader-toc-active-marker')),
        ),
        findsOneWidget,
        reason: 'current chapter must be highlighted before choosing',
      );
      await tester.tap(find.byKey(ValueKey('reader-toc-entry-$target')));
      await tester.pump();
      await _waitForChapter(tester, target);
      expect(reader().controller.anchor.chapterIndex, target);
      expect(reader().controller.chapter?.title, toc[target].title);
      expect(find.byKey(const ValueKey('reader-toc-sheet')), findsNothing);
    }

    // The bottom bar arrows move exactly one chapter and are disabled at the
    // ends.
    await _openToolbar(tester);
    final previous = find.byKey(
      const ValueKey('reader-toolbar-previous-chapter'),
    );
    final next = find.byKey(const ValueKey('reader-toolbar-next-chapter'));
    expect(previous, findsOneWidget);
    expect(next, findsOneWidget);
    expect(tester.getSize(previous).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(previous).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(next).width, greaterThanOrEqualTo(44));
    expect(tester.getSize(next).height, greaterThanOrEqualTo(44));
    expect(tester.widget<IconButton>(next).onPressed, isNotNull);

    await tester.tap(next);
    await tester.pump();
    await _waitForChapter(tester, 3);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('reader-toolbar-chapter')))
          .data,
      toc[3].title,
    );
    if (toc.last.chapterIndex > 3) {
      await tester.tap(next);
      await tester.pump();
      await _waitForChapter(tester, toc.last.chapterIndex);
    }
    expect(tester.widget<IconButton>(next).onPressed, isNull);
    expect(tester.widget<IconButton>(previous).onPressed, isNotNull);

    await tester.tap(previous);
    await tester.pump();
    await _waitForChapter(tester, toc.last.chapterIndex - 1);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('reader-toolbar-chapter')))
          .data,
      toc[toc.last.chapterIndex - 1].title,
    );

    // Jump to chapter 0 via the drawer, then verify the previous arrow is
    // disabled on the first chapter.
    await tester.tap(find.byKey(const ValueKey('reader-toolbar-toc')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-toc-entry-0')));
    await tester.pump();
    await _waitForChapter(tester, 0);
    await _openToolbar(tester);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-toolbar-previous-chapter')),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('T3.3 EPUB 目录用真实嵌套目录并跳转到目录目标章节', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final path = '../samples/纸页测试书_EPUB3.epub';
    final book = await tester.runAsync(
      () => repository.addImportedBook(
        BooksCompanion.insert(
          id: 'toc-epub-book',
          title: '纸页测试书',
          author: const Value('纸页'),
          format: BookFormat.epub,
          filePath: path,
          fileHash: 'toc-epub-hash',
          fileSize: File(path).lengthSync(),
          addedAt: DateTime.utc(2026, 12, 30),
        ),
      ),
    );
    final toc = await tester.runAsync(() async {
      final source = await DocumentLoader.openBook(book!);
      final entries = List.of(source.toc);
      await source.dispose();
      return entries;
    });
    expect(toc, isNotNull);
    final targetIndex = toc!.length > 1 ? toc.length - 1 : 0;
    final target = toc[targetIndex];

    await _pumpReader(tester, book!, repository);
    await _waitForTextReader(tester);
    await _openToolbar(tester);
    await tester.tap(find.byKey(const ValueKey('reader-toolbar-toc')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('reader-toc-entry-$targetIndex')),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(ValueKey('reader-toc-entry-$targetIndex')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('reader-toc-entry-$targetIndex')));
    await tester.pump();
    final reader = tester.widget<TextReaderView>(find.byType(TextReaderView));
    await _waitForChapter(tester, target.chapterIndex);
    expect(reader.controller.anchor.chapterIndex, target.chapterIndex);
    if (target.anchor != null) {
      final paragraph =
          reader.controller.chapter?.anchorParagraphs[target.anchor];
      if (paragraph != null) {
        expect(reader.controller.anchor.paragraphIndex, paragraph);
      }
    }
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('T3.3 PDF 书签目录可跳页并高亮当前书签，箭头按书签目标切章', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final book = await _seedPdf(
      repository,
      id: 'toc-pdf-book',
      path: '../samples/纸页测试文档.pdf',
      title: '纸页测试文档',
    );
    await _pumpReader(tester, book, repository);
    await _waitForPdf(tester);
    expect(find.byKey(const ValueKey('pdf-page-0')), findsOneWidget);

    await _openToolbar(tester);
    await tester.tap(find.byKey(const ValueKey('reader-toolbar-toc')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-toc-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-toc-entry-0')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reader-toc-entry-0')),
        matching: find.byKey(const ValueKey('reader-toc-active-marker')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('reader-toc-entry-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pdf-page-2')), findsOneWidget);

    // Reopen: the destination page's outline target is highlighted.
    await _openToolbar(tester);
    await tester.tap(find.byKey(const ValueKey('reader-toolbar-toc')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reader-toc-entry-2')),
        matching: find.byKey(const ValueKey('reader-toc-active-marker')),
      ),
      findsOneWidget,
    );
    // Dismiss the sheet without choosing; the toolbar stays available, and
    // the next/previous arrows operate on the PDF outline targets.
    Navigator.of(tester.element(find.byKey(const ValueKey('reader-toc-sheet'))))
        .pop();
    await tester.pumpAndSettle();
    final next = find.byKey(const ValueKey('reader-toolbar-next-chapter'));
    final previous = find.byKey(
      const ValueKey('reader-toolbar-previous-chapter'),
    );
    expect(tester.widget<IconButton>(next).onPressed, isNotNull);
    await tester.tap(next);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pdf-page-3')), findsOneWidget);
    expect(tester.widget<IconButton>(next).onPressed, isNull);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pdf-page-2')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('T3.3 无大纲 PDF 显示空目录态与页码进度，不伪造页码列表', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final book = await _seedPdf(
      repository,
      id: 'toc-pdf-no-outline',
      path: '../samples/无大纲样例.pdf',
      title: '无大纲样例',
    );
    await _pumpReader(tester, book, repository);
    await _waitForPdf(tester);
    expect(find.byKey(const ValueKey('pdf-page-0')), findsOneWidget);

    await _openToolbar(tester);
    await tester.tap(find.byKey(const ValueKey('reader-toolbar-toc')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-toc-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-toc-empty')), findsOneWidget);
    expect(find.text('这本 PDF 没有书签目录'), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('reader-toc-empty-detail')))
          .data,
      contains('第 1 / 2 页 · 50%'),
    );
    expect(find.byKey(const ValueKey('reader-toc-entry-0')), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reader-toc-sheet')),
        matching: find.byType(ListView),
      ),
      findsNothing,
    );
    Navigator.of(tester.element(find.byKey(const ValueKey('reader-toc-sheet'))))
        .pop();
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-toolbar-previous-chapter')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-toolbar-next-chapter')),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });
}

Future<void> _pumpReader(
  WidgetTester tester,
  Book book,
  LibraryRepository repository,
) {
  return tester.pumpWidget(
    MaterialApp(
      theme: ReaderTheme.light,
      home: ReaderPage(book: book, repository: repository),
    ),
  );
}

Future<void> _openToolbar(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('reader-reading-area')));
  await tester.pump();
  expect(find.byKey(const ValueKey('reader-toolbar-bottom')), findsOneWidget);
  // Let the slide/fade summon motion finish before reaching for a control.
  await tester.pumpAndSettle();
}

Future<void> _waitForTextReader(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 80; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (find
            .byKey(const ValueKey('text-reader-paged-view'))
            .evaluate()
            .isNotEmpty ||
        find.byKey(const ValueKey('reader-error')).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('reader-error')), findsNothing);
}

Future<void> _waitForPdf(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 80; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    if (find.byKey(const Key('pdf-page-view')).evaluate().isNotEmpty ||
        find.byKey(const ValueKey('reader-error')).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('reader-error')), findsNothing);
}

Future<void> _waitForChapter(WidgetTester tester, int chapterIndex) async {
  for (var i = 0; i < 100; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
    final views = find.byType(TextReaderView).evaluate();
    if (views.isEmpty) break;
    final view = views.single.widget as TextReaderView;
    if (view.controller.chapterIndex == chapterIndex &&
        view.controller.anchor.chapterIndex == chapterIndex &&
        !view.controller.isLoading) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

Future<Book> _seedPdf(
  LibraryRepository repository, {
  required String id,
  required String path,
  required String title,
}) {
  return repository.addImportedBook(
    BooksCompanion.insert(
      id: id,
      title: title,
      author: const Value('纸页'),
      format: BookFormat.pdf,
      filePath: path,
      fileHash: 'hash-$id',
      fileSize: File(path).lengthSync(),
      addedAt: DateTime.utc(2026, 12, 30),
    ),
  );
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
  await tester.pump();
}
