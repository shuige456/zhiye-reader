import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/highlight_repository.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/reading/chapter_layout.dart';
import 'package:reader_app/reading/highlight_controller.dart';
import 'package:reader_app/reading/reader_controller.dart';
import 'package:reader_app/reading/text_reader_view.dart';
import 'package:reader_app/services/pdf_book_source.dart';
import 'package:reader_app/widgets/pdf_reader_view.dart';

import 'support/pdf_fixtures.dart';
import 'support/text_fixtures.dart';

const Size _portrait = Size(360, 640);
const ValueKey<String> _pagedViewKey = ValueKey('text-reader-paged-view');
const ValueKey<String> _scrollViewKey = ValueKey('text-reader-scroll-view');

Finder _page(int index) => find.byKey(ValueKey('text-reader-page-$index'));

PageController _pagedPageController(WidgetTester tester) {
  return tester.widget<PageView>(find.byKey(_pagedViewKey)).controller!;
}

/// Pumps [TextReaderView] in a portrait surface, optionally with a custom
/// system text scale / reduced-motion flags applied through [MediaQuery].
Future<void> _pumpTextReader(
  WidgetTester tester,
  ReaderController controller, {
  HighlightController? highlights,
  TextScaler? systemTextScaler,
  bool disableAnimations = false,
  bool accessibleNavigation = false,
}) async {
  await tester.binding.setSurfaceSize(_portrait);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          final base = MediaQuery.of(context);
          return MediaQuery(
            data: base.copyWith(
              textScaler: systemTextScaler ?? base.textScaler,
              disableAnimations: disableAnimations || base.disableAnimations,
              accessibleNavigation:
                  accessibleNavigation || base.accessibleNavigation,
            ),
            child: Scaffold(
              body: TextReaderView(
                controller: controller,
                highlightController: highlights,
              ),
            ),
          );
        },
      ),
    ),
  );
  for (var i = 0; i < 80; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (controller.layout != null && !controller.isLoading) break;
  }
  expect(controller.layout, isNotNull, reason: '文字章节应在有限帧内完成测量');
  await tester.pumpAndSettle();
  // Let drift watch streams deliver their snapshots when highlights are wired.
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// Line texts the layout assigns to paged [page], in render order. A page may
/// start with a continuation line, so paragraph markers alone are not a
/// reliable fingerprint of a page's content.
List<String> _expectedPagedLines(ChapterLayout layout, int page) {
  return [
    for (final entry in layout.pages[page].entries)
      if (entry.kind == DocumentBlockKind.text) entry.text,
  ];
}

/// Texts currently rendered by the body-line `Text` widgets of paged [page],
/// covering both the plain `Text` branch and the `Text.rich` highlight branch.
List<String> _renderedPagedLines(WidgetTester tester, int page) {
  final finder = find.descendant(
    of: _page(page),
    matching: find.byWidgetPredicate((widget) {
      if (widget is! Text || widget.key is! ValueKey<String>) return false;
      return (widget.key! as ValueKey<String>).value.startsWith(
        'text-reader-paged-line-',
      );
    }),
  );
  return [
    for (final element in finder.evaluate())
      (element.widget as Text).data ??
          (element.widget as Text).textSpan?.toPlainText() ??
          '',
  ];
}

/// Asserts that [page] renders exactly the body lines the pagination measured
/// for it — no stale page, no dropped or duplicated line.
void _expectPageShowsLayout(
  WidgetTester tester,
  ChapterLayout layout,
  int page, {
  String? reason,
}) {
  final expected = _expectedPagedLines(layout, page);
  expect(expected, isNotEmpty, reason: '第 $page 页应有正文');
  expect(
    _renderedPagedLines(tester, page),
    expected,
    reason: reason ?? '第 $page 页渲染的正文应与分页测量结果逐行一致',
  );
}

RenderParagraph _paragraphAt(WidgetTester tester, Key key) {
  return tester.renderObject<RenderParagraph>(find.byKey(key));
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('文字翻页过渡', () {
    test('翻页动画参数在 200–260ms 区间并使用缓出曲线', () {
      expect(readerPageTurnDuration, const Duration(milliseconds: 240));
      expect(readerPageTurnDuration.inMilliseconds, inInclusiveRange(200, 260));
      expect(readerPageTurnCurve, Curves.easeOutCubic);
    });

    testWidgets('控制器翻下一页：中间帧确实在两页之间过渡，结束后落到目标页且正文一致', (tester) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      final layout = controller.layout!;
      expect(layout.pageCount, greaterThanOrEqualTo(3));
      expect(controller.currentPageIndex, 0);
      final pageController = _pagedPageController(tester);
      expect(pageController.page, 0.0);

      unawaited(controller.nextPage());
      await tester.pump();

      // The controller already reports the new page (buttons / progress react
      // immediately), but the viewport must not have jumped.

      expect(controller.currentPageIndex, 1);
      expect(controller.anchor, layout.anchorForPage(1));
      expect(pageController.page, 0.0, reason: '重建帧只安排翻页，不应在构建阶段瞬跳');
      expect(_page(0), findsOneWidget);
      expect(_page(1), findsNothing);

      // The first tick after the post-frame request only anchors the ticker.
      await tester.pump(const Duration(milliseconds: 16));
      expect(pageController.page, 0.0);

      // 96 / 240ms → Flutter's easeOutCubic(0.4) ≈ 0.79568: visibly between
      // the pages (its cubic-bezier easing is not the 1-(1-t)^3 formula).
      await tester.pump(const Duration(milliseconds: 96));
      final mid = pageController.page!;
      final easedMid = Curves.easeOutCubic.transform(96 / 240);
      expect(easedMid, closeTo(0.7957, 0.001));
      expect(mid, closeTo(easedMid, 0.005));
      expect(mid, greaterThan(0.05));
      expect(mid, lessThan(0.95));

      final oldPage = _page(0);
      final newPage = _page(1);
      expect(oldPage, findsOneWidget, reason: '过渡中旧页仍在视口内');
      expect(newPage, findsOneWidget, reason: '过渡中新页同时入场');
      final oldRect = tester.getRect(oldPage);
      final newRect = tester.getRect(newPage);
      expect(oldRect.left, lessThan(0));
      expect(oldRect.right, greaterThan(0));
      expect(oldRect.right, closeTo(newRect.left, 0.01));
      expect(newRect.left, greaterThan(0));
      expect(newRect.left, lessThan(_portrait.width));
      expect(oldRect.width, closeTo(_portrait.width, 0.01));
      expect(newRect.width, closeTo(_portrait.width, 0.01));
      expect(
        _expectedPagedLines(layout, 0),
        isNot(_expectedPagedLines(layout, 1)),
      );
      _expectPageShowsLayout(tester, layout, 0, reason: '过渡中旧页仍显示它自己那一页的正文');
      _expectPageShowsLayout(tester, layout, 1, reason: '过渡中新页已按新页的排版渲染');

      // 216 / 240ms: still gliding, not snapped early.
      await tester.pump(const Duration(milliseconds: 120));
      expect(pageController.page!, lessThan(1.0));
      expect(oldPage, findsOneWidget);

      await tester.pumpAndSettle();
      expect(pageController.page, 1.0);
      expect(controller.currentPageIndex, 1);
      expect(controller.anchor, layout.anchorForPage(1));
      expect(oldPage, findsNothing);
      expect(newPage, findsOneWidget);
      _expectPageShowsLayout(tester, layout, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('控制器翻上一页同样播放过渡，并落回上一页', (tester) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      final layout = controller.layout!;
      expect(layout.pageCount, greaterThanOrEqualTo(3));

      // Land on page 1 first via a normal animated turn.
      unawaited(controller.nextPage());
      await tester.pumpAndSettle();
      expect(controller.currentPageIndex, 1);
      final pageController = _pagedPageController(tester);
      expect(pageController.page, 1.0);

      unawaited(controller.previousPage());
      await tester.pump();
      expect(controller.currentPageIndex, 0);
      expect(controller.anchor, layout.anchorForPage(0));
      expect(pageController.page, 1.0, reason: '上一页请求同样不能在同一帧瞬跳');

      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 96));
      final mid = pageController.page!;
      expect(mid, closeTo(1 - Curves.easeOutCubic.transform(96 / 240), 0.005));
      expect(mid, greaterThan(0.05));
      expect(mid, lessThan(0.5), reason: '往回翻时中间帧应停在两页之间，且仍靠近上一页');
      expect(_page(0), findsOneWidget);
      expect(_page(1), findsOneWidget);
      expect(tester.getRect(_page(0)).left, lessThan(0));
      expect(tester.getRect(_page(0)).right, greaterThan(0));
      expect(tester.getRect(_page(1)).left, greaterThan(0));

      await tester.pumpAndSettle();
      expect(pageController.page, 0.0);
      expect(controller.currentPageIndex, 0);
      expect(controller.anchor, layout.anchorForPage(0));
      expect(_page(0), findsOneWidget);
      expect(_page(1), findsNothing);
      _expectPageShowsLayout(tester, layout, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('快速连续翻页：第二次请求重定向同一段过渡，最终落到最后一次的目标页', (tester) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      final layout = controller.layout!;
      expect(layout.pageCount, greaterThanOrEqualTo(3));
      final pageController = _pagedPageController(tester);

      unawaited(controller.nextPage()); // 0 -> 1
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      final beforeSecond = pageController.page!;
      // 60 / 240ms → easeOutCubic(0.25) ≈ 0.600.
      expect(
        beforeSecond,
        closeTo(Curves.easeOutCubic.transform(60 / 240), 0.005),
      );
      expect(beforeSecond, greaterThan(0.55));
      expect(beforeSecond, lessThan(0.7));

      unawaited(controller.nextPage()); // 1 -> 2 while the first glide runs.
      expect(controller.currentPageIndex, 2);
      await tester.pump();
      // The new request re-targets the same PageController from its current
      // scroll offset instead of jumping to page 2 in this frame.
      expect(pageController.page, closeTo(beforeSecond, 0.001));
      expect(pageController.page, lessThan(1.5));

      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 96));
      final mid = pageController.page!;
      expect(
        mid,
        closeTo(
          beforeSecond +
              (2 - beforeSecond) * Curves.easeOutCubic.transform(96 / 240),
          0.02,
        ),
        reason: '重定向后的过渡应从当时的位置出发，而不是从第 1 页重新起步',
      );
      expect(mid, greaterThan(1.0), reason: '重定向后的过渡应越过第 1 页继续走向第 2 页');
      expect(mid, lessThan(1.99));
      final targetPage = _page(2);
      expect(targetPage, findsOneWidget);
      expect(tester.getRect(targetPage).left, greaterThan(0));

      await tester.pumpAndSettle();
      expect(pageController.page, 2.0);
      expect(controller.currentPageIndex, 2);
      expect(controller.anchor, layout.anchorForPage(2));
      expect(_page(1), findsNothing);
      expect(targetPage, findsOneWidget);
      _expectPageShowsLayout(tester, layout, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('同章大跳保持瞬跳；章末翻入下一章从新章节第 0 页安全起步', (tester) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      final layout = controller.layout!;
      final lastPage = layout.pageCount - 1;
      expect(lastPage, greaterThanOrEqualTo(2));
      final pageController = _pagedPageController(tester);

      // TOC / bookmark / progress style jump inside one chapter (|Δ| > 1):
      // keeps the instant-jump contract.
      unawaited(controller.goToAnchor(layout.anchorForPage(lastPage)));
      await tester.pump();
      expect(controller.currentPageIndex, lastPage);
      expect(pageController.page, lastPage.toDouble());
      await tester.pump();
      final lastPageFinder = _page(lastPage);
      expect(lastPageFinder, findsOneWidget);
      expect(_page(0), findsNothing);
      _expectPageShowsLayout(tester, layout, lastPage);

      // nextPage() at the end of a chapter loads the next chapter; the new
      // _PagedReader starts from page 0 with its own PageController.
      unawaited(controller.nextPage());
      for (var i = 0; i < 80; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (!controller.isLoading &&
            controller.chapterIndex == 1 &&
            controller.layout != null) {
          break;
        }
      }
      expect(controller.chapterIndex, 1);
      expect(controller.currentPageIndex, 0);
      await tester.pumpAndSettle();
      final freshPageController = _pagedPageController(tester);
      expect(freshPageController.page, 0.0);
      expect(_page(0), findsOneWidget);
      _expectPageShowsLayout(tester, controller.layout!, 0);
      expect(
        find.descendant(
          of: _page(0),
          matching: find.textContaining(paragraphMarker(1, 0)),
        ),
        findsWidgets,
      );
      expect(find.textContaining(paragraphMarker(0, 0)), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('翻页请求还在路上时发生重排（应用内字号变大）：不触碰已释放的控制器，仍显示完整一致的一页', (tester) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      final revisionBefore = controller.layoutRevision;

      // Request the turn, then re-paginate in the same frame: the paged view
      // is rebuilt with a fresh PageController for the new layout.
      unawaited(controller.nextPage());
      controller.updateAppearance(controller.appearance.copyWith(fontSize: 22));
      await tester.pump();
      await tester.pumpAndSettle();

      final layout = controller.layout!;
      expect(controller.layoutRevision, greaterThan(revisionBefore));
      expect(layout.pageCount, greaterThanOrEqualTo(2));
      final pageIndex = controller.currentPageIndex;
      expect(pageIndex, inInclusiveRange(0, layout.pageCount - 1));
      final current = _page(pageIndex);
      expect(current, findsOneWidget);
      _expectPageShowsLayout(tester, layout, pageIndex);
      // In-app font size still flows into the rendered body style.
      final firstLine = find.descendant(
        of: current,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'text-reader-paged-line-',
              ),
        ),
      );
      expect(firstLine, findsWidgets);
      expect(tester.widget<Text>(firstLine.first).style?.fontSize, 22);
      expect(_pagedPageController(tester).page, pageIndex.toDouble());
      expect(tester.takeException(), isNull);
    });

    testWidgets('过渡进行到一半时重排（应用内字号变化）：旧控制器被安全释放，新排版仍显示完整一页', (tester) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);

      unawaited(controller.nextPage());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      final glidingController = _pagedPageController(tester);
      expect(glidingController.page, greaterThan(0.0));
      expect(glidingController.page, lessThan(1.0));

      // Re-paginate while the glide is mid-flight: the paged view is rebuilt
      // with a fresh PageController and the old one is disposed while its
      // scroll activity is still running.
      controller.updateAppearance(controller.appearance.copyWith(fontSize: 22));
      await tester.pump();
      await tester.pumpAndSettle();

      final layout = controller.layout!;
      final pageIndex = controller.currentPageIndex.clamp(
        0,
        layout.pageCount - 1,
      );
      final rebuiltController = _pagedPageController(tester);
      expect(rebuiltController, isNot(same(glidingController)));
      expect(rebuiltController.page, pageIndex.toDouble());
      expect(_page(pageIndex), findsOneWidget);
      _expectPageShowsLayout(tester, layout, pageIndex);
      expect(tester.takeException(), isNull);
    });
  });

  group('减少动效', () {
    for (final flag in <(String, bool, bool)>[
      ('disableAnimations', true, false),
      ('accessibleNavigation', false, true),
    ]) {
      final (label, disableAnimations, accessibleNavigation) = flag;
      testWidgets('系统开启 $label 时，文字翻页瞬跳且落到目标页', (tester) async {
        final source = MemoryTextSource();
        final controller = ReaderController(source: source);
        addTearDown(controller.dispose);
        await _pumpTextReader(
          tester,
          controller,
          disableAnimations: disableAnimations,
          accessibleNavigation: accessibleNavigation,
        );
        final context = tester.element(find.byKey(_pagedViewKey));
        final media = MediaQuery.of(context);
        expect(media.disableAnimations || media.accessibleNavigation, isTrue);
        final pageController = _pagedPageController(tester);
        expect(pageController.page, 0.0);

        unawaited(controller.nextPage());
        await tester.pump();
        // No intermediate frame: the post-frame sync jumps straight to page 1.
        expect(controller.currentPageIndex, 1);
        expect(pageController.page, 1.0, reason: '减少动效时不应播放过渡动画');
        await tester.pump();
        expect(_page(1), findsOneWidget);
        expect(_page(0), findsNothing);
        _expectPageShowsLayout(tester, controller.layout!, 1);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('未开启减少动效的对照：同一时刻仍停在原页并开始过渡', (tester) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      final pageController = _pagedPageController(tester);
      unawaited(controller.nextPage());
      await tester.pump();
      expect(controller.currentPageIndex, 1);
      expect(pageController.page, 0.0);
      await tester.pumpAndSettle();
      expect(pageController.page, 1.0);
    });
  });

  group('系统字号放大时的正文渲染', () {
    testWidgets('系统 2 倍字号下，分页正文每行固定 noScaling：不截行尾、不溢出正文区，应用内字号仍生效', (
      tester,
    ) async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await _pumpTextReader(
        tester,
        controller,
        systemTextScaler: const TextScaler.linear(2.0),
      );
      final layout = controller.layout!;
      final context = tester.element(_page(0));
      // Guard that the test really simulates a large system font.
      expect(MediaQuery.textScalerOf(context).scale(10), closeTo(20.0, 0.001));

      final contentBottomLimit =
          _portrait.height - controller.appearance.pageMargin + 0.5;
      final pageEntries = layout.pages.first.entries
          .where((entry) => entry.kind == DocumentBlockKind.text)
          .toList();
      expect(pageEntries, isNotEmpty);
      for (final entry in pageEntries) {
        final key = ValueKey<String>(
          'text-reader-paged-line-${entry.paragraphIndex}-${entry.lineStart}',
        );
        final lineFinder = find.byKey(key);
        expect(lineFinder, findsOneWidget);
        final textWidget = tester.widget<Text>(lineFinder);
        expect(
          textWidget.textScaler,
          TextScaler.noScaling,
          reason: '行 $key 的 Text 应忽略系统字体缩放',
        );
        expect(
          textWidget.style?.fontSize,
          controller.appearance.fontSize,
          reason: '应用内字号设置仍应作用在正文样式上',
        );
        final paragraph = _paragraphAt(tester, key);
        expect(paragraph.textScaler, TextScaler.noScaling);
        expect(
          paragraph.didExceedMaxLines,
          isFalse,
          reason: '行 $key 不应因系统字号放大而在行尾被截断',
        );
        final rect = tester.getRect(lineFinder);
        expect(rect.width, lessThanOrEqualTo(layout.contentWidth + 0.5));
        expect(rect.height, closeTo(entry.height, 0.01));
        expect(
          rect.bottom,
          lessThanOrEqualTo(contentBottomLimit),
          reason: '行 $key 不应溢出正文区域',
        );
        // The full single line is painted, not clipped to the fixed box.
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: entry.text.length),
        );
        expect(boxes, isNotEmpty);
        expect(
          boxes.last.right,
          lessThanOrEqualTo(layout.contentWidth + 0.5),
          reason: '单行文本应完整排在正文宽度内（未被放大后裁掉行尾）',
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统 2 倍字号下，滚动模式正文同样固定 noScaling，且应用内字号变化仍会驱动排版', (
      tester,
    ) async {
      final source = MemoryTextSource();
      final controller = ReaderController(
        source: source,
        appearance: const ReaderAppearance(mode: ReaderViewMode.scroll),
      );
      addTearDown(controller.dispose);
      await _pumpTextReader(
        tester,
        controller,
        systemTextScaler: const TextScaler.linear(2.0),
      );
      expect(find.byKey(_scrollViewKey), findsOneWidget);
      expect(find.byKey(_pagedViewKey), findsNothing);
      final layout = controller.layout!;
      final checked = <String>[];
      for (var i = 0; i < layout.chapter.blocks.length; i++) {
        final key = ValueKey<String>('text-reader-scroll-block-$i');
        final finder = find.byKey(key);
        if (finder.evaluate().isEmpty) continue;
        final textWidget = tester.widget<Text>(finder);
        expect(textWidget.data, isNotNull, reason: '无标记的滚动正文保持纯 Text');
        expect(textWidget.textScaler, TextScaler.noScaling);
        expect(textWidget.style?.fontSize, controller.appearance.fontSize);
        final paragraph = _paragraphAt(tester, key);
        expect(paragraph.textScaler, TextScaler.noScaling);
        expect(paragraph.didExceedMaxLines, isFalse);
        final rect = tester.getRect(finder);
        expect(rect.width, lessThanOrEqualTo(layout.contentWidth + 0.5));
        checked.add(key.value);
      }
      expect(checked, isNotEmpty, reason: 'ListView 至少应构建首屏正文块');

      controller.updateAppearance(controller.appearance.copyWith(fontSize: 24));
      await tester.pumpAndSettle();
      final resizedKey = ValueKey<String>('text-reader-scroll-block-0');
      expect(tester.widget<Text>(find.byKey(resizedKey)).style?.fontSize, 24);
      expect(_paragraphAt(tester, resizedKey).textScaler, TextScaler.noScaling);
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统 2 倍字号下，长按产生选区后走 Text.rich 高亮分支的正文也固定 noScaling 且不截字', (
      tester,
    ) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      final source = MemoryTextSource();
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
      final controller = ReaderController(source: source);
      final highlights = HighlightController(
        repository: HighlightRepository(db),
        source: source,
      );
      addTearDown(() async {
        highlights.dispose();
        controller.dispose();
        await db.close();
      });
      await _pumpTextReader(
        tester,
        controller,
        highlights: highlights,
        systemTextScaler: const TextScaler.linear(2.0),
      );

      const lineKey = ValueKey<String>('text-reader-paged-line-0-0');
      expect(find.byKey(lineKey), findsOneWidget);
      final plainRender = _paragraphAt(tester, lineKey);
      expect(plainRender.textScaler, TextScaler.noScaling);
      final plainText = plainRender.text.toPlainText();
      final plainHeight = plainRender.size.height;

      // Long press inside the CJK run after the short "C0P0 " marker.
      await tester.longPressAt(
        plainRender.localToGlobal(
          Offset(plainRender.size.width * 0.5, plainRender.size.height / 2),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 20));

      final richWidget = tester.widget<Text>(find.byKey(lineKey));
      expect(richWidget.data, isNull, reason: '选区命中后应改走 Text.rich 渲染分支');
      expect(richWidget.textSpan, isNotNull);
      expect(richWidget.textScaler, TextScaler.noScaling);
      final richRender = _paragraphAt(tester, lineKey);
      expect(richRender.textScaler, TextScaler.noScaling);
      expect(
        richRender.didExceedMaxLines,
        isFalse,
        reason: '高亮后的行尾同样不应被系统字号放大截断',
      );
      expect(richRender.text.toPlainText(), plainText);
      expect(richRender.size.height, closeTo(plainHeight, 0.01));
      expect(tester.takeException(), isNull);
    });
  });

  group('PDF 翻页动效', () {
    late PdfBookSource source;
    late GlobalKey<PdfReaderViewState> viewKey;
    late List<int> reported;

    setUp(() {
      source = PdfBookSource.fromBytes(
        bytes: buildSamplePdf(),
        bookId: 'pdf-motion',
      );
      viewKey = GlobalKey<PdfReaderViewState>();
      reported = <int>[];
      expect(source.pageCount, samplePdfPageCount);
    });

    tearDown(() => source.dispose());

    Future<PdfReaderViewState> pumpView(
      WidgetTester tester, {
      bool disableAnimations = false,
      bool accessibleNavigation = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              final base = MediaQuery.of(context);
              return MediaQuery(
                data: base.copyWith(
                  disableAnimations:
                      disableAnimations || base.disableAnimations,
                  accessibleNavigation:
                      accessibleNavigation || base.accessibleNavigation,
                ),
                child: Scaffold(
                  body: PdfReaderView(
                    key: viewKey,
                    source: source,
                    onPageChanged: reported.add,
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = viewKey.currentState;
      expect(state, isNotNull);
      return state!;
    }

    PageController pdfController(WidgetTester tester) {
      return tester
          .widget<PageView>(find.byKey(const Key('pdf-page-view')))
          .controller!;
    }

    testWidgets('turnPage 使用统一时长/缓出曲线过渡，结束后落到目标页并只上报一次', (tester) async {
      final state = await pumpView(tester);
      final controller = pdfController(tester);
      expect(controller.page, 0.0);

      unawaited(state.turnPage(1));
      await tester.pump();
      expect(controller.page, 0.0, reason: '第一帧只锚定动画起点');

      // 96 / 240ms of Flutter's easeOutCubic → ≈ 0.79568.
      await tester.pump(const Duration(milliseconds: 96));
      final mid = controller.page!;
      final easedMid = Curves.easeOutCubic.transform(96 / 240);
      expect(easedMid, closeTo(0.7957, 0.001));
      expect(mid, closeTo(easedMid, 0.005));
      expect(mid, greaterThan(0.5));
      expect(mid, lessThan(1.0));
      expect(find.byKey(const Key('pdf-page-0')), findsOneWidget);
      expect(find.byKey(const Key('pdf-page-1')), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 120));
      expect(controller.page!, lessThan(1.0));

      await tester.pumpAndSettle();
      expect(controller.page, 1.0);
      expect(state.currentPage, 1);
      expect(reported, <int>[1]);
      expect(find.byKey(const Key('pdf-page-1')), findsOneWidget);
      expect(find.byKey(const Key('pdf-page-0')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    for (final flag in <(String, bool, bool)>[
      ('disableAnimations', true, false),
      ('accessibleNavigation', false, true),
    ]) {
      final (label, disableAnimations, accessibleNavigation) = flag;
      testWidgets('$label 开启时 turnPage 瞬跳到目标页并上报一次', (tester) async {
        final state = await pumpView(
          tester,
          disableAnimations: disableAnimations,
          accessibleNavigation: accessibleNavigation,
        );
        final controller = pdfController(tester);

        unawaited(state.turnPage(1));
        expect(state.currentPage, 1, reason: '减少动效时应在同一调用内落到目标页');
        expect(reported, <int>[1]);
        expect(controller.page, 1.0);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pdf-page-1')), findsOneWidget);
        expect(find.byKey(const Key('pdf-page-0')), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('goToPage 目录跳转仍保持瞬跳契约（不播放过渡动画）', (tester) async {
      final state = await pumpView(tester);
      final controller = pdfController(tester);

      unawaited(state.goToPage(2));
      expect(state.currentPage, 2);
      expect(reported, <int>[2]);
      expect(controller.page, 2.0, reason: 'goToPage 不应走 turnPage 的动画分支');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pdf-page-2')), findsOneWidget);
      expect(find.byKey(const Key('pdf-page-0')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
