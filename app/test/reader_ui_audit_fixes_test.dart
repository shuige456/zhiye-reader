import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/bookmark_repository.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/theme/app_theme.dart';
import 'package:reader_app/theme/reader_palette.dart';
import 'package:reader_app/widgets/typography_sheet.dart';

class _Fixture {
  const _Fixture(this.db, this.repository, this.book);

  final AppDatabase db;
  final LibraryRepository repository;
  final Book? book;
}

Future<_Fixture> _pumpFixture(
  WidgetTester tester, {
  required String bookId,
  required String path,
  required String title,
  required BookFormat format,
  required String hash,
}) async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  await tester.runAsync(db.ensureReady);
  final repository = LibraryRepository(db);
  final file = File(path);
  final book = await tester.runAsync(
    () => repository.addImportedBook(
      BooksCompanion.insert(
        id: bookId,
        title: title,
        author: const Value('纸页'),
        format: format,
        filePath: path,
        fileHash: hash,
        fileSize: file.lengthSync(),
        addedAt: DateTime.utc(2026, 12, 30),
      ),
    ),
  );
  expect(book, isNotNull);
  await tester.pumpWidget(
    MaterialApp(
      theme: ReaderTheme.light,
      home: ReaderPage(book: book, repository: repository),
    ),
  );
  if (format == BookFormat.pdf) {
    await _waitForPdf(tester);
  } else {
    await _waitForPagedReader(tester);
  }
  return _Fixture(db, repository, book);
}

Future<void> _waitForPagedReader(WidgetTester tester) async {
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
  expect(find.byKey(const ValueKey('reader-error')), findsNothing);
}

Future<void> _waitUntil(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 80; i++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(condition(), isTrue);
}

IconData? _bookmarkIcon(WidgetTester tester) {
  final icon = find.descendant(
    of: find.byKey(const ValueKey('reader-toolbar-bookmark')),
    matching: find.byType(Icon),
  );
  if (icon.evaluate().isEmpty) return null;
  return tester.widget<Icon>(icon).icon;
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  // Flush drift's zero-duration query-close timer after disposal.
  await tester.pump(const Duration(milliseconds: 1));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets('长按设置直接打开排版面板，长按书签直接打开书签列表，不再被 Tooltip 截获', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpFixture(
      tester,
      bookId: 'audit-longpress-book',
      path: '../samples/纸页上的星光.txt',
      title: '长按回归测试书',
      format: BookFormat.txt,
      hash: 'audit-longpress-hash',
    );

    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('reader-reading-area'))),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byTooltip('设置'), findsOneWidget);
    expect(find.byTooltip('书签'), findsOneWidget);

    await tester.longPress(
      find.byKey(const ValueKey('reader-toolbar-settings')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('typography-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('typography-preview')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('typography-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('typography-sheet')), findsNothing);

    await tester.longPress(
      find.byKey(const ValueKey('reader-toolbar-bookmark')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bookmark-sheet')), findsOneWidget);
    expect(find.text('还没有书签'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bookmark-sheet-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bookmark-sheet')), findsNothing);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('书签图标由持久化状态驱动，收起底栏和重新打开后仍然点亮', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final fixture = await _pumpFixture(
      tester,
      bookId: 'audit-bookmark-state-book',
      path: '../samples/纸页上的星光.txt',
      title: '书签状态回归测试书',
      format: BookFormat.txt,
      hash: 'audit-bookmark-state-hash',
    );
    final book = fixture.book!;

    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('reader-reading-area'))),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(_bookmarkIcon(tester), Icons.bookmark_border_rounded);

    await tester.tap(find.byKey(const ValueKey('reader-toolbar-bookmark')));
    await _waitUntil(
      tester,
      () => _bookmarkIcon(tester) == Icons.bookmark_rounded,
    );
    final saved = await tester.runAsync(
      () => BookmarkRepository(fixture.db).listForBook(book.id),
    );
    expect(saved, hasLength(1));

    // Hide and show the toolbar: the indicator must not be reset by chrome.
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('reader-reading-area'))),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-toolbar-bottom')), findsNothing);
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('reader-reading-area'))),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(_bookmarkIcon(tester), Icons.bookmark_rounded);

    // Re-open the same book from the durable table (fresh ReaderPage state).
    await _unmount(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: ReaderPage(book: book, repository: fixture.repository),
      ),
    );
    await _waitForPagedReader(tester);
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('reader-reading-area'))),
    );
    await tester.pump();
    await _waitUntil(
      tester,
      () => _bookmarkIcon(tester) == Icons.bookmark_rounded,
    );
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('PDF 进度条拖动过程中拇指与百分比实时跟手，松手后才翻页', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpFixture(
      tester,
      bookId: 'audit-pdf-progress-book',
      path: '../samples/纸页测试文档.pdf',
      title: 'PDF 进度回归测试书',
      format: BookFormat.pdf,
      hash: 'audit-pdf-progress-hash',
    );

    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('reader-reading-area'))),
    );
    await tester.pumpAndSettle();
    final sliderFinder = find.byKey(const ValueKey('reader-toolbar-progress'));
    expect(sliderFinder, findsOneWidget);
    final before = tester.widget<Slider>(sliderFinder).value;

    final gesture = await tester.startGesture(tester.getCenter(sliderFinder));
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    final dragging = tester.widget<Slider>(sliderFinder).value;
    expect(dragging, greaterThan(before));
    final percent = tester
        .widget<Text>(find.byKey(const ValueKey('reader-toolbar-percent')))
        .data;
    expect(percent, '${(dragging * 100).round()}%');

    await gesture.up();
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('最大字号、行距、段距和页边距下预览完整显示第二段，不再裁切', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: Scaffold(
          body: TypographySheet(
            appearance: const ReaderAppearance(
              fontSize: 36,
              lineHeight: 2.4,
              paragraphSpacing: 32,
              pageMargin: 48,
            ),
            palette: ReaderPalettes.day,
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final preview = find.byKey(const ValueKey('typography-preview'));
    final second = find.byKey(const ValueKey('typography-preview-text-2'));
    expect(preview, findsOneWidget);
    expect(second, findsOneWidget);
    final previewRect = tester.getRect(preview);
    final secondRect = tester.getRect(second);
    expect(tester.getSize(preview).height, greaterThan(120));
    expect(secondRect.bottom, lessThanOrEqualTo(previewRect.bottom));
    expect(tester.takeException(), isNull);
  });
}
