import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/reading/text_reader_view.dart';
import 'package:reader_app/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repository;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    repository = LibraryRepository(db);
  });

  tearDownAll(() async {
    await db.close();
  });

  Future<Book> addSampleBook() async {
    final path = '../samples/纸页上的星光.txt';
    final file = File(path);
    final book = await repository.addImportedBook(
      BooksCompanion.insert(
        id: 'immersive-toolbar-book',
        title: '沉浸式测试书',
        author: const Value('纸页'),
        format: BookFormat.txt,
        filePath: path,
        fileHash: 'immersive-toolbar-hash',
        fileSize: file.lengthSync(),
        addedAt: DateTime.utc(2026, 12, 30),
      ),
    );
    return book;
  }

  Future<void> waitForTextReader(WidgetTester tester) async {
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
          find.byKey(const ValueKey('reader-error')).evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
  }

  testWidgets('T3.2 默认纯正文，中央轻点同帧呼出单底栏，再次轻点一键收起', (tester) async {
    final book = await tester.runAsync(addSampleBook);
    expect(book, isNotNull);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: ReaderPage(book: book, repository: repository),
      ),
    );
    await waitForTextReader(tester);

    const bottomKey = ValueKey('reader-toolbar-bottom');
    final readingArea = find.byKey(const ValueKey('reader-reading-area'));
    expect(readingArea, findsOneWidget);
    expect(
      find.byKey(const ValueKey('text-reader-paged-view')),
      findsOneWidget,
    );
    expect(find.byKey(bottomKey), findsNothing);
    expect(find.text('书架'), findsNothing);
    expect(find.text('设置'), findsNothing);

    final bodyRectBefore = tester.getRect(
      find.byKey(const ValueKey('text-reader-view')),
    );
    final pageCountBefore = tester
        .widget<TextReaderView>(find.byType(TextReaderView))
        .controller
        .pageCount;
    final areaCenter = tester.getCenter(readingArea);

    // A single tap in the central third opens the single bottom bar. One bare
    // pump proves the controls are in the very next frame.
    await tester.tapAt(areaCenter);
    await tester.pump();
    expect(find.byKey(bottomKey), findsOneWidget);
    expect(
      find.byKey(const ValueKey('reader-toolbar-chapter')),
      findsOneWidget,
    );
    final percent = tester.widget<Text>(
      find.byKey(const ValueKey('reader-toolbar-percent')),
    );
    expect(percent.data, matches(RegExp(r'^\d+%$')));
    expect(find.byTooltip('目录'), findsOneWidget);
    expect(find.byTooltip('书签'), findsOneWidget);
    expect(find.byTooltip('书架'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);

    // Overlays must not resize or re-paginate the text below them.
    expect(
      tester.getRect(find.byKey(const ValueKey('text-reader-view'))),
      bodyRectBefore,
    );
    expect(
      tester
          .widget<TextReaderView>(find.byType(TextReaderView))
          .controller
          .pageCount,
      pageCountBefore,
    );

    // Every button is one-hand sized: at least 44 x 44 logical pixels.
    for (final key in [
      'reader-toolbar-shelf',
      'reader-toolbar-toc',
      'reader-toolbar-previous-chapter',
      'reader-toolbar-next-chapter',
      'reader-toolbar-bookmark',
      'reader-toolbar-settings',
      'reader-toolbar-progress',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, greaterThanOrEqualTo(44), reason: '$key touch width');
      expect(
        size.height,
        greaterThanOrEqualTo(44),
        reason: '$key touch height',
      );
    }

    // A tap anywhere on the reading body closes the chrome and does not also
    // turn the page.
    final pageIndexBefore = tester
        .widget<TextReaderView>(find.byType(TextReaderView))
        .controller
        .currentPageIndex;
    await tester.tapAt(
      Offset(readingArea.evaluate().single.size!.width * 0.1, areaCenter.dy),
    );
    await tester.pump();
    // The bar now slides/fades out; it remains mounted until that short exit
    // motion finishes, but no longer consumes the tap.
    await tester.pumpAndSettle();
    expect(find.byKey(bottomKey), findsNothing);
    expect(
      tester
          .widget<TextReaderView>(find.byType(TextReaderView))
          .controller
          .currentPageIndex,
      pageIndexBefore,
    );

    // Reopening shows the same progress: the closing tap did not leak into
    // the reading layer and flip a page.
    await tester.tapAt(areaCenter);
    await tester.pump();
    expect(find.byKey(bottomKey), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('reader-toolbar-percent')))
          .data,
      percent.data,
    );

    // Tapping the central third again hides everything in one tap.
    await tester.tapAt(areaCenter);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(bottomKey), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    // HighlightController cancels a drift watch stream on dispose; drift
    // schedules a zero-duration cleanup timer that must be flushed before the
    // test binding checks for pending timers.
    await tester.pump(const Duration(milliseconds: 1));
  });
}
