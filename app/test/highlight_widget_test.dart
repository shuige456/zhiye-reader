import 'dart:math' as math;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/chapter_catalog_repository.dart';
import 'package:reader_app/data/highlight_repository.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/reading/highlight_controller.dart';
import 'package:reader_app/reading/reader_controller.dart';
import 'package:reader_app/reading/text_reader_view.dart';

import 'support/text_fixtures.dart';

const Size _portrait = Size(360, 640);

/// One reader wired to an in-memory database, a memory book source and a
/// [HighlightController]. The database is seeded with the book row the
/// highlight foreign keys require.
class _Harness {
  _Harness._(
    this.db,
    this.source,
    this.reader,
    this.repository,
    this.highlights,
  );

  final AppDatabase db;
  final MemoryTextSource source;
  final ReaderController reader;
  final HighlightRepository repository;
  final HighlightController highlights;

  static Future<_Harness> create({
    int chapterCount = 3,
    int paragraphsPerChapter = 4,
  }) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    final source = MemoryTextSource(
      chapterCount: chapterCount,
      paragraphsPerChapter: paragraphsPerChapter,
    );
    await db
        .into(db.books)
        .insert(
          BooksCompanion.insert(
            id: source.bookId,
            title: source.title,
            format: BookFormat.txt,
            filePath: '/memory/${source.bookId}.txt',
            fileHash: 'hash-${source.bookId}',
            fileSize: 1024,
            addedAt: DateTime.utc(2026, 12, 30, 10),
          ),
        );
    final reader = ReaderController(source: source);
    final repository = HighlightRepository(db);
    final highlights = HighlightController(
      repository: repository,
      source: source,
    );
    return _Harness._(db, source, reader, repository, highlights);
  }

  Future<void> dispose() async {
    highlights.dispose();
    reader.dispose();
    await db.close();
  }
}

Future<void> _waitForLayout(
  WidgetTester tester,
  ReaderController reader,
) async {
  for (var i = 0; i < 80; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (reader.layout != null && !reader.isLoading) break;
  }
  await tester.pumpAndSettle();
  expect(reader.layout, isNotNull);
}

Future<void> _pumpReader(
  WidgetTester tester,
  _Harness harness, {
  bool withHighlights = true,
}) async {
  await tester.binding.setSurfaceSize(_portrait);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: TextReaderView(
          controller: harness.reader,
          highlightController: withHighlights ? harness.highlights : null,
        ),
      ),
    ),
  );
  await _waitForLayout(tester, harness.reader);
  // Let drift watch streams deliver their snapshots.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String reason,
  int attempts = 150,
}) async {
  for (var i = 0; i < attempts; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (condition()) return;
  }
  fail('condition not met after $attempts pumps: $reason');
}

/// Same whitespace-delimited word rule as the reader: the test derives the
/// expected selection from the rendered paragraph text instead of hard-coding
/// glyph positions.
({int start, int end})? _wordAt(String text, int offset) {
  if (text.isEmpty) return null;
  bool isWord(int index) {
    if (index < 0 || index >= text.length) return false;
    return text[index].trim().isNotEmpty;
  }

  final index = offset.clamp(0, text.length - 1).toInt();
  final int seed;
  if (isWord(index)) {
    seed = index;
  } else if (isWord(index - 1)) {
    seed = index - 1;
  } else if (isWord(index + 1)) {
    seed = index + 1;
  } else {
    return null;
  }
  var start = seed;
  while (start > 0 && isWord(start - 1)) {
    start--;
  }
  var end = seed + 1;
  while (end < text.length && isWord(end)) {
    end++;
  }
  return (start: start, end: end);
}

RenderParagraph _lineRender(WidgetTester tester, Key key) {
  return tester.renderObject<RenderParagraph>(find.byKey(key));
}

/// The laid-out text spans of a reader text widget, in visual order.
List<TextSpan> _textSpans(WidgetTester tester, Key key) {
  final widget = tester.widget<Text>(find.byKey(key));
  final root = widget.textSpan;
  if (root == null) return const <TextSpan>[];
  final spans = <TextSpan>[];
  root.visitChildren((span) {
    if (span is TextSpan && span.text != null) spans.add(span);
    return true;
  });
  return spans;
}

/// All background-painted text of [key] in visual order.
String _paintedText(WidgetTester tester, Key key, Color background) {
  final buffer = StringBuffer();
  for (final span in _textSpans(tester, key)) {
    if (span.style?.backgroundColor == background) {
      buffer.write(span.text ?? '');
    }
  }
  return buffer.toString();
}

List<Key> _pagedLineKeys(_Harness harness, int paragraphIndex) {
  final layout = harness.reader.layout!;
  final pageIndex = harness.reader.currentPageIndex.clamp(
    0,
    layout.pageCount - 1,
  );
  return <Key>[
    for (final entry in layout.pages[pageIndex].entries)
      if (entry.kind == DocumentBlockKind.text &&
          entry.paragraphIndex == paragraphIndex)
        ValueKey(
          'text-reader-paged-line-${entry.paragraphIndex}-${entry.lineStart}',
        ),
  ];
}

/// Concatenated original-text slices of [paragraphIndex] that the current
/// page lays out and that fall inside [startOffset, endOffset).
String _expectedPagedPaint(
  _Harness harness,
  int paragraphIndex,
  String paragraphText,
  int startOffset,
  int endOffset,
) {
  final layout = harness.reader.layout!;
  final pageIndex = harness.reader.currentPageIndex.clamp(
    0,
    layout.pageCount - 1,
  );
  final buffer = StringBuffer();
  for (final entry in layout.pages[pageIndex].entries) {
    if (entry.kind != DocumentBlockKind.text ||
        entry.paragraphIndex != paragraphIndex) {
      continue;
    }
    final start = math.max(entry.lineStart, startOffset);
    final end = math.min(entry.lineEnd, endOffset);
    if (end > start) buffer.write(paragraphText.substring(start, end));
  }
  return buffer.toString();
}

Future<void> _longPressAt(WidgetTester tester, Offset globalPosition) async {
  await tester.longPressAt(globalPosition);
  // onLongPressEnd schedules _syncBubbleAnchor post-frame, which setStates the
  // anchor; the bubble is built on the pump after that.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
  await tester.pump(const Duration(milliseconds: 20));
}

Finder get _popover => find.byKey(const ValueKey('highlight-popover'));
Finder get _popoverLabel =>
    find.byKey(const ValueKey('highlight-action-label'));

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets('paged: 长按选词只弹出「高亮」气泡，点按写库并在逐行 Text 上用主题底色渲染', (tester) async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    await _pumpReader(tester, harness);

    final paragraph0 = harness.source.chapterAt(0).textBlocks.first.text;
    const lineKey = ValueKey('text-reader-paged-line-0-0');
    expect(
      harness.reader.layout!.pages[0].entries.first.lineStart,
      0,
      reason: '第一行从段首开始，行内偏移与段内偏移一致',
    );
    final lineRender = _lineRender(tester, lineKey);
    final plainBefore = lineRender.text.toPlainText();
    // The test font is monospace (Ahem): every code unit is one fontSize
    // wide. Half-way across the first line lands inside the CJK run that
    // follows the short "C0P0 " marker.
    final local = Offset(
      lineRender.size.width * 0.5,
      lineRender.size.height / 2,
    );
    final hitOffset = lineRender.getPositionForOffset(local).offset;
    final word = _wordAt(paragraph0, hitOffset)!;
    expect(word.start, greaterThan(0), reason: '应落在标记之后的正文词内');
    expect(word.end, paragraph0.length);

    await _longPressAt(tester, lineRender.localToGlobal(local));

    // 气泡只含一个动作；没有批注输入框、颜色选择器或笔记体系。
    expect(_popover, findsOneWidget);
    expect(tester.widget<Text>(_popoverLabel).data, '高亮');
    expect(
      find.descendant(of: _popover, matching: find.byType(Text)),
      findsOneWidget,
    );
    expect(find.byType(EditableText), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(
      await harness.repository.listForBook(harness.source.bookId),
      isEmpty,
    );
    expect(find.byKey(lineKey), findsOneWidget);
    // 未保存前只是临时选区（accent 42% 底色），不含已保存高亮的主题色。
    expect(
      _paintedText(tester, lineKey, harness.reader.palette.selection),
      isEmpty,
    );

    await tester.tap(find.byKey(const ValueKey('highlight-action')));
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isNotEmpty,
      reason: 'toggleAt 应在点按气泡后写库并经 watch 流回到控制器',
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(_popover, findsNothing);

    final rows = await harness.repository.listForBook(harness.source.bookId);
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.bookId, harness.source.bookId);
    expect(row.chapterId, 'chapter-0');
    expect(row.startParagraph, 0);
    expect(row.startOffset, word.start);
    expect(row.endParagraph, 0);
    expect(row.endOffset, word.end);
    expect(row.style, HighlightStyle.highlight);
    expect(row.excerpt, paragraph0.substring(word.start, word.end));
    final toc = await harness.db.select(harness.db.chapters).get();
    expect(toc.map((c) => c.id), contains(row.chapterId));

    // 渲染：已保存高亮使用主题半透明底色，未选中的前缀保持无底色。
    final textWidget = tester.widget<Text>(find.byKey(lineKey));
    expect(textWidget.textSpan, isNotNull, reason: '有高亮时改用 Text.rich 分段着色');
    expect(textWidget.textSpan!.toPlainText(), plainBefore);
    final spans = _textSpans(tester, lineKey);
    expect(spans.first.text, 'C0P0 ', reason: '未被选中的 ASCII 标记不应着色');
    expect(spans.first.style?.backgroundColor, isNull);
    final expectedPaint = _expectedPagedPaint(
      harness,
      0,
      paragraph0,
      word.start,
      word.end,
    );
    final firstLineEnd = harness.reader.layout!.pages[0].entries.first.lineEnd;
    expect(
      _paintedText(tester, lineKey, harness.reader.palette.selection),
      paragraph0.substring(word.start, firstLineEnd),
      reason: '首行 Text 只给它自己那一段原文着色（选区继续跨到后续行）',
    );
    expect(
      expectedPaint,
      paragraph0.substring(word.start, word.end),
      reason: '段落 0 完整位于首屏，布局里的所有行片段合起来等于原文选区',
    );
    // 跨行的后半段也使用同一主题底色、同一段内偏移。
    final allLinePaint = <String>[
      for (final key in _pagedLineKeys(harness, 0))
        _paintedText(tester, key, harness.reader.palette.selection),
    ].join();
    expect(allLinePaint, expectedPaint);
  });

  testWidgets('paged: 已高亮文字再长按显示「取消高亮」，点按后删除记录并恢复普通文本 (G3)', (tester) async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final chapterId = await ChapterCatalogRepository(harness.db)
        .ensureChapter(harness.source.bookId, harness.source.chapters[0]);
    await harness.repository.add(
      HighlightDraft(
        bookId: harness.source.bookId,
        chapterId: chapterId,
        range: const HighlightRange(
          startParagraph: 0,
          startOffset: 0,
          endParagraph: 0,
          endOffset: 4,
        ),
        excerpt: 'C0P0',
      ),
    );
    await _pumpReader(tester, harness);
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isNotEmpty,
      reason: '预置高亮应进入控制器',
    );

    const lineKey = ValueKey('text-reader-paged-line-0-0');
    expect(
      _paintedText(tester, lineKey, harness.reader.palette.selection),
      'C0P0',
    );
    final lineRender = _lineRender(tester, lineKey);
    final caret = lineRender.getOffsetForCaret(
      const TextPosition(offset: 1),
      Rect.zero,
    );
    final local = Offset(caret.dx + 1, lineRender.size.height / 2);

    await _longPressAt(tester, lineRender.localToGlobal(local));
    expect(_popover, findsOneWidget);
    expect(tester.widget<Text>(_popoverLabel).data, '取消高亮');

    await tester.tap(find.byKey(const ValueKey('highlight-action')));
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isEmpty,
      reason: '取消高亮应经 watch 流回到控制器',
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(_popover, findsNothing);
    expect(
      await harness.repository.listForBook(harness.source.bookId),
      isEmpty,
    );
    final restored = tester.widget<Text>(find.byKey(lineKey));
    expect(restored.textSpan, isNull, reason: '无高亮时回到普通 Text，旧树与旧测试不变');
    expect(restored.data, startsWith('C0P0 '));
  });

  testWidgets('paged: 字号/行距重排后高亮仍锚在段落偏移，重排后新行仍可长按取消 (G4)', (tester) async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final chapterId = await ChapterCatalogRepository(harness.db)
        .ensureChapter(harness.source.bookId, harness.source.chapters[0]);
    const range = HighlightRange(
      startParagraph: 0,
      startOffset: 5,
      endParagraph: 0,
      endOffset: 15,
    );
    await harness.repository.add(
      HighlightDraft(
        bookId: harness.source.bookId,
        chapterId: chapterId,
        range: range,
        excerpt: '高亮原文片段',
      ),
    );
    await _pumpReader(tester, harness);
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isNotEmpty,
      reason: '预置高亮应进入控制器',
    );
    final paragraph0 = harness.source.chapterAt(0).textBlocks.first.text;
    final expected = paragraph0.substring(5, 15);
    final layoutRevisionBefore = harness.reader.layoutRevision;
    final geometryBefore = <Key, Size>{
      for (final key in _pagedLineKeys(harness, 0))
        key: _lineRender(tester, key).size,
    };

    harness.reader.updateAppearance(
      harness.reader.appearance.copyWith(fontSize: 25, lineHeight: 2.05),
    );
    await tester.pumpAndSettle();
    expect(harness.reader.layout, isNotNull);
    expect(harness.reader.layoutRevision, greaterThan(layoutRevisionBefore));
    expect(harness.reader.layout!.chapterIndex, 0);

    // 重排改变几何（行宽/行高/断行），但同一段内 [5,15) 的原文仍被着色。
    final geometryAfter = <Key, Size>{
      for (final key in _pagedLineKeys(harness, 0))
        key: _lineRender(tester, key).size,
    };
    expect(
      geometryAfter,
      isNot(equals(geometryBefore)),
      reason: '字号/行距变化应真正改变逐行布局',
    );
    final paintedAfter = <String>[
      for (final key in _pagedLineKeys(harness, 0))
        _paintedText(tester, key, harness.reader.palette.selection),
    ].join();
    expect(paintedAfter, expected);
    expect(_expectedPagedPaint(harness, 0, paragraph0, 5, 15), paintedAfter);

    // 重排后新的段落 0 首行必须仍在长按注册表里：旧 state 的 dispose 不能
    // 把同 key 的新行删掉，否则这里 hitTest 返回 null，气泡不会出现。
    const firstLineKey = ValueKey('text-reader-paged-line-0-0');
    final lineRender = _lineRender(tester, firstLineKey);
    final local = Offset(
      lineRender.size.width * 0.5,
      lineRender.size.height / 2,
    );
    await _longPressAt(tester, lineRender.localToGlobal(local));
    expect(_popover, findsOneWidget, reason: '重排后首行仍能命中长按');
    expect(tester.widget<Text>(_popoverLabel).data, '取消高亮');

    // 在重排后的布局上点按取消，存储里的原段落偏移记录被移除。
    await tester.tap(find.byKey(const ValueKey('highlight-action')));
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isEmpty,
      reason: '重排后点按取消高亮应删除记录',
    );
    expect(
      await harness.repository.listForBook(harness.source.bookId),
      isEmpty,
    );
    final spansAfterCancel = [
      for (final key in _pagedLineKeys(harness, 0)) ..._textSpans(tester, key),
    ];
    expect(
      spansAfterCancel.where(
        (span) =>
            span.style?.backgroundColor == harness.reader.palette.selection,
      ),
      isEmpty,
    );
  });

  testWidgets('scroll: 长按跨行整段选词写库，滚动模式整段 Text 用主题底色渲染', (tester) async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    await _pumpReader(tester, harness);
    harness.reader.updateAppearance(
      harness.reader.appearance.copyWith(mode: ReaderViewMode.scroll),
    );
    await tester.pumpAndSettle();
    expect(harness.reader.appearance.mode, ReaderViewMode.scroll);
    expect(harness.reader.layout!.chapterIndex, 0);
    expect(find.byKey(const ValueKey('text-reader-paged-view')), findsNothing);

    final paragraph1 = harness.source.chapterAt(0).textBlocks.elementAt(1).text;
    const blockKey = ValueKey('text-reader-scroll-block-1');
    final blockRender = _lineRender(tester, blockKey);
    final local = Offset(
      blockRender.size.width * 0.4,
      math.min(12.0, blockRender.size.height / 2),
    );
    final hitOffset = blockRender.getPositionForOffset(local).offset;
    final word = _wordAt(paragraph1, hitOffset)!;
    expect(word.end, paragraph1.length, reason: '中文连续正文是该行/段的整词');
    expect(word.start, greaterThan(0));
    final rect = blockRender.localToGlobal(local);
    expect(rect.dy, inInclusiveRange(0, _portrait.height));

    await _longPressAt(tester, rect);
    expect(_popover, findsOneWidget);
    expect(tester.widget<Text>(_popoverLabel).data, '高亮');

    await tester.tap(find.byKey(const ValueKey('highlight-action')));
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isNotEmpty,
      reason: 'scroll 模式点按高亮应写库',
    );
    await tester.pump(const Duration(milliseconds: 20));
    expect(_popover, findsNothing);

    final rows = await harness.repository.listForBook(harness.source.bookId);
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.chapterId, 'chapter-0');
    expect(row.startParagraph, 1);
    expect(row.startOffset, word.start);
    expect(row.endParagraph, 1);
    expect(row.endOffset, word.end);
    expect(row.excerpt, paragraph1.substring(word.start, word.end));

    final textWidget = tester.widget<Text>(find.byKey(blockKey));
    expect(textWidget.textSpan, isNotNull);
    expect(textWidget.textSpan!.toPlainText(), paragraph1);
    expect(
      _paintedText(tester, blockKey, harness.reader.palette.selection),
      paragraph1.substring(word.start, word.end),
    );
    final spans = _textSpans(tester, blockKey);
    expect(spans.first.text, 'C0P1 ');
    expect(spans.first.style?.backgroundColor, isNull);
    // 整段跨多行也仍被同一高亮区间覆盖。
    expect(blockRender.size.height, greaterThan(40));
  });

  testWidgets('paged: 长按后拖到下一段，气泡保存跨段原文范围并分别给两段着色', (tester) async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    await _pumpReader(tester, harness);

    final chapter = harness.source.chapterAt(0);
    final blocks = chapter.textBlocks.toList();
    final paragraph0 = blocks[0].text;
    final paragraph1 = blocks[1].text;
    final layout = harness.reader.layout!;
    final pageEntries = layout.pages[harness.reader.currentPageIndex].entries;
    final p1Entries = pageEntries
        .where(
          (entry) =>
              entry.kind == DocumentBlockKind.text && entry.paragraphIndex == 1,
        )
        .toList();
    expect(
      p1Entries.length,
      greaterThanOrEqualTo(2),
      reason: '默认竖屏下第二段应完整落在首屏并跨多行',
    );
    final targetEntry = p1Entries[1];

    const startKey = ValueKey('text-reader-paged-line-0-0');
    final startRender = _lineRender(tester, startKey);
    final startLocal = Offset(
      startRender.size.width * 0.5,
      startRender.size.height / 2,
    );
    final word = _wordAt(
      paragraph0,
      startRender.getPositionForOffset(startLocal).offset,
    )!;
    final targetKey = ValueKey(
      'text-reader-paged-line-1-${targetEntry.lineStart}',
    );
    final targetRender = _lineRender(tester, targetKey);
    final targetLocal = Offset(
      targetRender.size.width * 0.25,
      targetRender.size.height / 2,
    );
    final targetOffset =
        targetEntry.lineStart +
        targetRender.getPositionForOffset(targetLocal).offset;
    expect(targetOffset, greaterThan(targetEntry.lineStart));

    final gesture = await tester.startGesture(
      startRender.localToGlobal(startLocal),
    );
    await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await gesture.moveTo(targetRender.localToGlobal(targetLocal));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));

    expect(_popover, findsOneWidget);
    expect(tester.widget<Text>(_popoverLabel).data, '高亮');
    await tester.tap(find.byKey(const ValueKey('highlight-action')));
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isNotEmpty,
      reason: '跨段选区点按高亮应写库',
    );
    await tester.pump(const Duration(milliseconds: 20));

    final rows = await harness.repository.listForBook(harness.source.bookId);
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.startParagraph, 0);
    expect(row.startOffset, word.start);
    expect(row.endParagraph, 1);
    expect(row.endOffset, targetOffset);
    expect(
      row.excerpt,
      '${paragraph0.substring(word.start)}\n${paragraph1.substring(0, targetOffset)}',
    );

    final painted0 = <String>[
      for (final key in _pagedLineKeys(harness, 0))
        _paintedText(tester, key, harness.reader.palette.selection),
    ].join();
    expect(painted0, paragraph0.substring(word.start));
    final painted1 = <String>[
      for (final key in _pagedLineKeys(harness, 1))
        _paintedText(tester, key, harness.reader.palette.selection),
    ].join();
    expect(
      painted1,
      _expectedPagedPaint(harness, 1, paragraph1, 0, targetOffset),
    );
    expect(painted1, paragraph1.substring(0, targetOffset));
  });

  testWidgets('underline 样式用主题强调色下划线渲染，不填充背景', (tester) async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final chapterId = await ChapterCatalogRepository(harness.db)
        .ensureChapter(harness.source.bookId, harness.source.chapters[0]);
    await harness.repository.add(
      HighlightDraft(
        bookId: harness.source.bookId,
        chapterId: chapterId,
        range: const HighlightRange(
          startParagraph: 0,
          startOffset: 5,
          endParagraph: 0,
          endOffset: 9,
        ),
        excerpt: '纸页安静',
        style: HighlightStyle.underline,
      ),
    );
    await _pumpReader(tester, harness);
    await _pumpUntil(
      tester,
      () => harness.highlights.highlightsForChapter(0).isNotEmpty,
      reason: '预置下划线应进入控制器',
    );
    const lineKey = ValueKey('text-reader-paged-line-0-0');
    final spans = _textSpans(tester, lineKey);
    final underlined = spans
        .where((span) => span.style?.decoration == TextDecoration.underline)
        .toList();
    expect(underlined, isNotEmpty);
    expect(underlined.map((span) => span.text).join(), '纸页安静');
    for (final span in underlined) {
      expect(span.style?.backgroundColor, isNull);
      expect(span.style?.decorationColor, harness.reader.palette.accent);
      expect(span.style?.decorationThickness, 2);
    }
    expect(
      _paintedText(tester, lineKey, harness.reader.palette.selection),
      isEmpty,
    );
  });

  testWidgets('不传 highlightController 时旧行为不变：普通 Text、无高亮、无长按气泡', (
    tester,
  ) async {
    final harness = await _Harness.create();
    addTearDown(harness.dispose);
    final chapterId = await ChapterCatalogRepository(harness.db)
        .ensureChapter(harness.source.bookId, harness.source.chapters[0]);
    await harness.repository.add(
      HighlightDraft(
        bookId: harness.source.bookId,
        chapterId: chapterId,
        range: const HighlightRange(
          startParagraph: 0,
          startOffset: 0,
          endParagraph: 0,
          endOffset: 4,
        ),
        excerpt: 'C0P0',
      ),
    );
    await _pumpReader(tester, harness, withHighlights: false);
    const lineKey = ValueKey('text-reader-paged-line-0-0');
    final before = tester.widget<Text>(find.byKey(lineKey));
    expect(before.textSpan, isNull, reason: '旧调用方不传高亮控制器时仍是普通 Text');
    expect(before.data, startsWith('C0P0 '));

    final lineRender = _lineRender(tester, lineKey);
    final local = Offset(
      lineRender.size.width * 0.25,
      lineRender.size.height / 2,
    );
    await _longPressAt(tester, lineRender.localToGlobal(local));
    expect(_popover, findsNothing);
    final after = tester.widget<Text>(find.byKey(lineKey));
    expect(after.textSpan, isNull);
    expect(after.data, startsWith('C0P0 '));
    expect(
      await harness.repository.listForBook(harness.source.bookId),
      hasLength(1),
      reason: '未接线的视图不应写入或删除高亮',
    );
  });
}
