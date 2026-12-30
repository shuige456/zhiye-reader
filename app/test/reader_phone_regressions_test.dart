import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/reading/chapter_layout.dart';
import 'package:reader_app/theme/app_theme.dart';
import 'package:reader_app/theme/reader_palette.dart';
import 'package:reader_app/widgets/document_view.dart';

import 'support/epub_fixtures.dart';

Book _book(String id, BookFormat format, String path) {
  return Book(
    id: id,
    title: '真机回归样本',
    format: format,
    filePath: path,
    fileHash: '$id-hash',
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
    if (find.byKey(const ValueKey('text-reader-view')).evaluate().isNotEmpty ||
        find.byKey(const ValueKey('reader-error')).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

Future<void> _unmountReader(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Flush drift's zero-duration stream-query cleanup timer.
  await tester.pump(const Duration(milliseconds: 1));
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

  testWidgets('body typography keeps measurement and rendering identical', (
    tester,
  ) async {
    final body = readerBodyStyle(const ReaderAppearance(), ReaderPalettes.day);
    expect(body.inherit, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: DefaultTextStyle(
          // The Material body text on a device adds letter spacing. The reader
          // body must not inherit it after it has been measured without it.
          style: const TextStyle(
            inherit: true,
            fontSize: 30,
            letterSpacing: 1,
            wordSpacing: 1,
            color: Color(0xFFAA0000),
          ),
          child: Builder(
            builder: (context) => Text(
              '测量与显示必须使用同一套字形',
              style: body,
              textDirection: TextDirection.ltr,
            ),
          ),
        ),
      ),
    );

    final paragraph = tester.renderObject<RenderParagraph>(
      find.text('测量与显示必须使用同一套字形'),
    );
    expect(paragraph.text.style?.inherit, isFalse);
    expect(paragraph.text.style?.letterSpacing, isNull);
    expect(paragraph.text.style?.wordSpacing, isNull);
    expect(paragraph.text.style?.fontSize, 18);
  });

  testWidgets('reading surface stays below the status bar safe area', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(
            padding: EdgeInsets.only(top: 40, bottom: 24),
          ),
          child: ReaderPage(
            book: _book(
              'safe-area-regression',
              BookFormat.txt,
              '../samples/纸页上的星光.txt',
            ),
            repository: repository,
          ),
        ),
      ),
    );
    await _waitForReader(tester);

    expect(find.byKey(const ValueKey('text-reader-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-error')), findsNothing);
    final top = tester
        .getTopLeft(find.byKey(const ValueKey('text-reader-view')))
        .dy;
    expect(top, greaterThanOrEqualTo(40));
    final safeArea = tester.widget<SafeArea>(
      find
          .ancestor(
            of: find.byType(DocumentView),
            matching: find.byType(SafeArea),
          )
          .first,
    );
    expect(safeArea.top, isTrue);
    expect(safeArea.bottom, isTrue);
    await _unmountReader(tester);
  });

  testWidgets('a fresh EPUB skips a blank leading wrapper chapter', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('reader_blank_leading_');
    addTearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });
    final path = '${temp.path}${Platform.pathSeparator}blank-first.epub';
    File(path)
        .writeAsBytesSync(buildEpubWithBlankLeadingChapter(), flush: true);

    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: ReaderPage(
          book: _book('blank-leading-regression', BookFormat.epub, path),
          repository: repository,
        ),
      ),
    );
    await _waitForReader(tester);

    expect(find.byKey(const ValueKey('reader-error')), findsNothing);
    expect(find.byKey(const ValueKey('text-reader-view')), findsOneWidget);
    expect(find.textContaining('可读正文'), findsWidgets);
    await _unmountReader(tester);
  });
}
