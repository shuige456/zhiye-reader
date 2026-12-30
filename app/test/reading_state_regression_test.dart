import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/models/reading_anchor.dart';
import 'package:reader_app/models/reading_progress.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/reading/chapter_layout.dart';
import 'package:reader_app/reading/reader_controller.dart';
import 'package:reader_app/reading/text_reader_view.dart';
import 'package:reader_app/theme/app_theme.dart';

import 'support/text_fixtures.dart';

const Size _surface = Size(360, 640);
const ReadingAnchor _target = ReadingAnchor(
  chapterIndex: 4,
  paragraphIndex: 2,
  charOffset: 26,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets('B1/B2 字号、行距、段距、页边距分别修改后 paged 与 scroll 都锚定同一段同一文字范围', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(_surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const baseline = ReaderAppearance(fontSize: 18);
    final variants = <String, ReaderAppearance>{
      '字号 18→24': baseline.copyWith(fontSize: 24),
      '行距 1.7→2.1': baseline.copyWith(lineHeight: 2.1),
      '段距 12→28': baseline.copyWith(paragraphSpacing: 28),
      '页边距 24→36': baseline.copyWith(pageMargin: 36),
    };

    for (final mode in ReaderViewMode.values) {
      final source = MemoryTextSource();
      final controller = ReaderController(
        source: source,
        appearance: baseline.copyWith(mode: mode),
        initialAnchor: _target,
      );
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      await _expectAnchorInViewport(
        tester,
        controller,
        source,
        _target,
        reason: '${mode.name} baseline',
      );
      final baselineLayout = controller.layout!;
      final baselineSignature = _layoutSignature(baselineLayout);
      final baselineAnchor = controller.anchor;
      final baselinePage = controller.currentPageIndex;
      final baselinePageCount = controller.pageCount;

      for (final entry in variants.entries) {
        final label = '${mode.name}: ${entry.key}';
        final variant = entry.value.copyWith(mode: mode);
        final revisionBefore = controller.layoutRevision;

        controller.updateAppearance(variant);
        await tester.pumpAndSettle();

        expect(controller.appearance, variant, reason: '$label 未生效');
        expect(
          controller.layoutRevision,
          greaterThan(revisionBefore),
          reason: '$label 应产生一次新的排版',
        );
        expect(
          _layoutSignature(controller.layout!),
          isNot(baselineSignature),
          reason: '$label 没有改变几何结果，用例未真正触发重排',
        );
        expect(
          controller.anchor,
          baselineAnchor,
          reason: '$label 改变了 anchor 坐标',
        );
        await _expectAnchorInViewport(
          tester,
          controller,
          source,
          baselineAnchor,
          reason: label,
        );

        // 回到基准排版后，同一段仍在当前页/视口内，页码也回到原值。
        controller.updateAppearance(baseline.copyWith(mode: mode));
        await tester.pumpAndSettle();
        expect(
          _layoutSignature(controller.layout!),
          baselineSignature,
          reason: '$label 回到基准后排版未还原',
        );
        expect(
          controller.pageCount,
          baselinePageCount,
          reason: '$label 回到基准后页数未还原',
        );
        expect(
          controller.currentPageIndex,
          baselinePage,
          reason: '$label 回到基准后页码未还原',
        );
        await _expectAnchorInViewport(
          tester,
          controller,
          source,
          baselineAnchor,
          reason: '$label → baseline',
        );
      }
    }
  });

  testWidgets('B3 日/夜/护眼多次来回切换，paged 与 scroll 都保持锚点、页码与滚动位置', (tester) async {
    await tester.binding.setSurfaceSize(_surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const baseline = ReaderAppearance(fontSize: 20);
    const sequence = <ReaderPaletteChoice>[
      ReaderPaletteChoice.night,
      ReaderPaletteChoice.eyeCare,
      ReaderPaletteChoice.day,
      ReaderPaletteChoice.night,
      ReaderPaletteChoice.eyeCare,
      ReaderPaletteChoice.day,
      ReaderPaletteChoice.night,
      ReaderPaletteChoice.eyeCare,
      ReaderPaletteChoice.day,
    ];

    for (final mode in ReaderViewMode.values) {
      final source = MemoryTextSource();
      final controller = ReaderController(
        source: source,
        appearance: baseline.copyWith(mode: mode),
        initialAnchor: _target,
      );
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      await _expectAnchorInViewport(
        tester,
        controller,
        source,
        _target,
        reason: '${mode.name} baseline',
      );
      final pageCount = controller.pageCount;
      final pageIndex = controller.currentPageIndex;
      final blockIndex = _blockIndexForParagraph(
        controller.layout!,
        _target.paragraphIndex,
      );
      final scrollBlockKey = ValueKey('text-reader-scroll-block-$blockIndex');
      final initialBlockRect = mode == ReaderViewMode.scroll
          ? tester.getRect(find.byKey(scrollBlockKey))
          : null;

      for (var i = 0; i < sequence.length; i++) {
        final palette = sequence[i];
        final label = '${mode.name} 第 ${i + 1} 次换肤 → ${palette.name}';
        controller.updateAppearance(
          controller.appearance.copyWith(palette: palette),
        );
        await tester.pumpAndSettle();

        expect(controller.appearance.palette, palette, reason: '$label 未应用');
        expect(controller.pageCount, pageCount, reason: '$label 仅换肤不应改变分页');
        expect(
          controller.currentPageIndex,
          pageIndex,
          reason: '$label 仅换肤不应改变当前页',
        );
        await _expectAnchorInViewport(
          tester,
          controller,
          source,
          _target,
          reason: label,
        );
        if (initialBlockRect != null) {
          final rect = tester.getRect(find.byKey(scrollBlockKey));
          expect(
            rect.top,
            closeTo(initialBlockRect.top, 0.01),
            reason: '$label 后滚动位置发生漂移',
          );
          expect(
            rect.height,
            closeTo(initialBlockRect.height, 0.01),
            reason: '$label 后段落高度发生变化',
          );
        }
      }
    }
  });

  testWidgets('B4 paged↔scroll 互切保留同一文字锚点，滚动到新段后切回 paged 落在该段所在页', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(_surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final source = MemoryTextSource();
    const appearance = ReaderAppearance(fontSize: 20);
    final controller = ReaderController(
      source: source,
      appearance: appearance,
      initialAnchor: _target,
    );
    addTearDown(controller.dispose);
    await _pumpTextReader(tester, controller);
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      _target,
      reason: 'initial paged',
    );
    final pagedPage = controller.currentPageIndex;
    final pagedRevision = controller.layoutRevision;

    // paged → scroll：不丢段内字符偏移，且滚动视图从锚定段落顶部进入。
    controller.updateAppearance(
      controller.appearance.copyWith(mode: ReaderViewMode.scroll),
    );
    await tester.pumpAndSettle();
    expect(controller.appearance.mode, ReaderViewMode.scroll);
    expect(controller.anchor, _target, reason: 'paged → scroll 改变了锚点坐标');
    expect(
      controller.currentPageIndex,
      pagedPage,
      reason: 'paged → scroll 后由锚点派生的页码应保持不变',
    );
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      _target,
      reason: 'paged → scroll',
    );
    final scrollLayout = controller.layout!;
    final scrollBlockIndex = _blockIndexForParagraph(
      scrollLayout,
      _target.paragraphIndex,
    );
    final scrollBlockKey = ValueKey(
      'text-reader-scroll-block-$scrollBlockIndex',
    );
    final entryRect = tester.getRect(find.byKey(scrollBlockKey));
    expect(
      entryRect.top - appearance.paragraphSpacing,
      closeTo(appearance.pageMargin, 1.0),
      reason:
          '进入 scroll 后，锚定段落的第一行应贴近内容区顶部（margin + 段距），'
          '而不是沿用 paged 的页内像素位置',
    );
    expect(
      _scrollPosition(tester).pixels,
      closeTo(scrollLayout.scrollOffsetForAnchor(_target), 0.01),
      reason: '进入 scroll 的初始像素应是 layout.scrollOffsetForAnchor(anchor)',
    );

    // scroll → paged（未滚动）：回到同一页、同一字符范围。
    controller.updateAppearance(
      controller.appearance.copyWith(mode: ReaderViewMode.paged),
    );
    await tester.pumpAndSettle();
    expect(controller.appearance.mode, ReaderViewMode.paged);
    expect(
      controller.currentPageIndex,
      pagedPage,
      reason: 'scroll → paged 后同一锚点应回到原页',
    );
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      _target,
      reason: 'scroll → paged 往返',
    );

    // 在 scroll 中滚到后一段的中部；无论是否把 margin 计入 offset，该位置的顶段都应相同。
    controller.updateAppearance(
      controller.appearance.copyWith(mode: ReaderViewMode.scroll),
    );
    await tester.pumpAndSettle();
    final scrolledLayout = controller.layout!;
    const nextParagraph = 5;
    final nextBlockIndex = _blockIndexForParagraph(
      scrolledLayout,
      nextParagraph,
    );
    expect(nextBlockIndex, greaterThan(scrollBlockIndex));
    final blockStart = scrolledLayout.blockOffsets[nextBlockIndex];
    final blockEnd = nextBlockIndex + 1 < scrolledLayout.blockOffsets.length
        ? scrolledLayout.blockOffsets[nextBlockIndex + 1]
        : blockStart + scrolledLayout.blockExtents[nextBlockIndex];
    final middle = blockStart + (blockEnd - blockStart) / 2;
    final position = _scrollPosition(tester);
    position.jumpTo(appearance.pageMargin + middle);
    await tester.pump();

    const expectedNext = ReadingAnchor(
      chapterIndex: 4,
      paragraphIndex: nextParagraph,
    );
    expect(
      controller.anchor,
      expectedNext,
      reason: '滚动后，内容区顶部所在段落应成为新的 scroll 锚点（段内偏移从头开始）',
    );
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      expectedNext,
      reason: 'scrolled scroll mode',
    );

    controller.updateAppearance(
      controller.appearance.copyWith(mode: ReaderViewMode.paged),
    );
    await tester.pumpAndSettle();
    expect(controller.appearance.mode, ReaderViewMode.paged);
    expect(
      controller.anchor,
      expectedNext,
      reason: 'scroll → paged 必须保留滚动时报告的新段落锚点',
    );
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      expectedNext,
      reason: 'paged after scrolling to paragraph $nextParagraph',
    );
    expect(
      controller.currentPageIndex,
      controller.layout!.pageIndexForAnchor(expectedNext),
    );
    expect(
      controller.currentPageIndex,
      isNot(pagedPage),
      reason: '滚动到后续段落后，paged 应显示该段所在的新页，而不是出发页',
    );
    expect(controller.layoutRevision, greaterThan(pagedRevision));
  });

  testWidgets('B5 横竖屏/分屏尺寸变化后，paged 与 scroll 都仍渲染锚定段落而不落在旧页或旧偏移', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(_surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const sizes = <Size>[
      Size(640, 360), // 横屏
      Size(360, 320), // 上下分屏的矮视口
      Size(320, 560), // 窄视口
      Size(400, 500), // 任意中间尺寸
    ];

    for (final mode in ReaderViewMode.values) {
      final source = MemoryTextSource();
      final controller = ReaderController(
        source: source,
        appearance: ReaderAppearance(fontSize: 20, mode: mode),
        initialAnchor: _target,
      );
      addTearDown(controller.dispose);
      await _pumpTextReader(tester, controller);
      await _expectAnchorInViewport(
        tester,
        controller,
        source,
        _target,
        reason: '${mode.name} initial',
      );

      for (final size in sizes) {
        final label =
            '${mode.name} resize → ${size.width.toInt()}x${size.height.toInt()}';
        final revisionBefore = controller.layoutRevision;
        await _resizeReader(tester, controller, size);
        expect(
          controller.layoutRevision,
          greaterThan(revisionBefore),
          reason: '$label 应触发一次新排版',
        );
        expect(controller.anchor, _target, reason: '$label 丢失了锚点坐标');
        await _expectAnchorInViewport(
          tester,
          controller,
          source,
          _target,
          reason: label,
        );
      }
    }
  });

  testWidgets('scroll 锚点不变量：滚过段落起点 1px 仍保留该段及段内偏移，段落对齐到内容区顶部后报告新段', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(_surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final source = MemoryTextSource();
    const appearance = ReaderAppearance(
      mode: ReaderViewMode.scroll,
      pageMargin: 32,
      fontSize: 18,
    );
    final controller = ReaderController(
      source: source,
      appearance: appearance,
      initialAnchor: _target,
    );
    addTearDown(controller.dispose);
    await _pumpTextReader(tester, controller);
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      _target,
      reason: 'aligned entry',
    );
    final layout = controller.layout!;
    final position = _scrollPosition(tester);
    final blockIndex = _blockIndexForParagraph(layout, 2);
    final aligned = layout.blockOffsets[blockIndex];
    expect(
      position.pixels,
      closeTo(aligned, 0.01),
      reason: '前提：scroll 入口应将第 2 段对齐到内容区顶部（layout offset $aligned）',
    );

    // 回归：旧实现用 offset - pageMargin 找顶段，滑过段落起点 1px 就倒退一段。
    position.jumpTo(aligned + 1.0);
    await tester.pump();
    expect(
      controller.anchor,
      _target,
      reason:
          '滚动到 ${aligned + 1.0}px 时第 2 段仍从内容区顶部开始，'
          'anchor 必须仍是 (章 4, 段 2, 偏移 26)，不能回退到第 1 段',
    );
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      _target,
      reason: '1px past paragraph 2 start',
    );

    // 下一段对齐到内容区顶部的像素位置就是它的 blockOffset。
    final nextBlockIndex = _blockIndexForParagraph(layout, 3);
    final nextAligned = layout.blockOffsets[nextBlockIndex];
    position.jumpTo(nextAligned + 1.0);
    await tester.pump();
    const expectedNext = ReadingAnchor(chapterIndex: 4, paragraphIndex: 3);
    expect(
      controller.anchor,
      expectedNext,
      reason:
          '滚动到 ${nextAligned + 1.0}px 时第 3 段占据内容区顶部，'
          'anchor 必须报告段 3（不能仍停留在段 2）',
    );
    await _expectAnchorInViewport(
      tester,
      controller,
      source,
      expectedNext,
      reason: '1px past paragraph 3 start',
    );
  });

  testWidgets('阅读进度不抢跑且串行：位置未变不保存，连续翻页时后一快照等待前一写入，卸载补存当前锚点', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() async {
      await tester.runAsync(db.close);
    });
    await tester.runAsync(db.ensureReady);
    final repository = _GatedProgressRepository(db);

    final tempDirectory = await tester.runAsync(
      () => Directory.systemTemp.createTemp('reader_state_progress_'),
    );
    expect(tempDirectory, isNotNull);
    final fixtureFile = File(
      '${tempDirectory!.path}${Platform.pathSeparator}progress_fixture.txt',
    );
    final paragraphs = List.generate(
      16,
      (index) => '第${index + 1}个清晨。${'纸页安静地翻过一页，让目光慢下来。' * 4}',
    ).join('\n\n');
    final fixtureText = List.generate(
      2,
      (index) => '第${index + 1}章 夜色中的书页\n\n$paragraphs',
    ).join('\n\n');
    final fixtureBytes = utf8.encode(fixtureText);
    await tester.runAsync(
      () => fixtureFile.writeAsBytes(fixtureBytes, flush: true),
    );
    addTearDown(() async {
      // Windows 上最后一个文件句柄可能尚未释放，重试清理临时目录。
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
          id: 'reading-state-progress-book',
          title: '阅读状态进度测试',
          author: const Value('测试作者'),
          format: BookFormat.txt,
          filePath: fixtureFile.path,
          fileHash: 'reading-state-progress-hash',
          fileSize: fixtureBytes.length,
          addedAt: DateTime.utc(2026, 12, 30),
        ),
      ),
    );
    expect(book, isNotNull);

    await tester.binding.setSurfaceSize(_surface);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: ReaderPage(book: book, repository: repository),
      ),
    );
    await _waitForPagedReader(tester);
    expect(find.byKey(const ValueKey('reader-error')), findsNothing);
    expect(
      find.byKey(const ValueKey('text-reader-paged-view')),
      findsOneWidget,
    );
    final controller = tester
        .widget<TextReaderView>(find.byType(TextReaderView))
        .controller;
    expect(
      controller.pageCount,
      greaterThanOrEqualTo(4),
      reason: '进度夹具每章至少要有 4 页，三次翻页才能都留在同一章内',
    );

    // 抢跑检查 1：仅打开文档不能写入。
    expect(repository.started, isEmpty, reason: '打开阅读器、尚未发生任何位置变化时不得保存进度');
    // 抢跑检查 2：重排但锚点未变也不能写入。
    final anchorAtOpen = controller.anchor;
    controller.updateAppearance(controller.appearance.copyWith(fontSize: 19));
    await tester.pumpAndSettle();
    expect(controller.anchor, anchorAtOpen, reason: '仅改字号的重排必须保持 anchor');
    expect(
      controller.pageCount,
      greaterThanOrEqualTo(4),
      reason: '重排后的夹具仍应至少 4 页',
    );
    expect(
      repository.started,
      isEmpty,
      reason: '重排没有改变阅读位置，不得借 controller 通知提前保存进度',
    );
    expect(repository.maxInFlight, 0);

    // 连续翻三页；每次位置变化立即捕获快照，但写入只能一个接一个执行。
    final anchors = <ReadingAnchor>[controller.anchor];
    for (var turn = 0; turn < 3; turn++) {
      await controller.nextPage();
      await tester.pump();
      anchors.add(controller.anchor);
    }
    await tester.pump();
    expect(
      anchors.toSet(),
      hasLength(4),
      reason: '三次翻页应到达 4 个不同锚点，实际：$anchors',
    );
    expect(
      repository.started,
      hasLength(1),
      reason: '首笔写入被挂起时，后两次翻页的快照必须排队，不能并发写入或覆盖',
    );
    expect(repository.maxInFlight, 1, reason: '同一本书的进度写入必须串行');
    expect(
      _anchorOfProgress(repository.started[0]),
      anchors[1],
      reason: '在途的第一笔写入必须携带第一次翻页当时的快照，而不是最新锚点',
    );

    repository.releaseOldestPending();
    await tester.pump();
    expect(repository.started, hasLength(2), reason: '第一笔完成后，第二笔排队快照才应开始');
    expect(repository.maxInFlight, 1);
    expect(
      _anchorOfProgress(repository.started[1]),
      anchors[2],
      reason: '第二笔必须按事件顺序携带第二次翻页的快照',
    );

    repository.releaseOldestPending();
    await tester.pump();
    expect(repository.started, hasLength(3));
    expect(repository.maxInFlight, 1);
    expect(_anchorOfProgress(repository.started[2]), anchors[3]);
    expect(controller.anchor, anchors[3]);

    repository.releaseOldestPending();
    await tester.pump();
    expect(repository.started, hasLength(3), reason: '队列排空后，没有新的位置变化就不应再多写快照');

    // 卸载时补存当前锚点，同样排在已有写入链之后。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    // Let drift's 0ms stream-cleanup timer fire before tearDown closes db.
    await tester.pump(const Duration(milliseconds: 1));
    expect(repository.started, hasLength(4), reason: '离开阅读器应追加一笔当前锚点快照');
    expect(repository.maxInFlight, 1, reason: '离开时的最后一笔写入也不能与之前的写入重叠');
    expect(_anchorOfProgress(repository.started[3]), anchors[3]);
    repository.releaseOldestPending();
    await tester.pump();
    expect(repository.started, hasLength(4), reason: '卸载只应追加一笔收尾快照');
  });

  testWidgets('新单底栏：6 个按钮与进度条热区均 ≥44，开关底栏不重建阅读布局、不翻页', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(() async {
      await tester.runAsync(db.close);
    });
    await tester.runAsync(db.ensureReady);
    final repository = LibraryRepository(db);
    const path = '../samples/纸页上的星光.txt';
    final file = File(path);
    final book = await tester.runAsync(
      () => repository.addImportedBook(
        BooksCompanion.insert(
          id: 'reading-state-toolbar-book',
          title: '底栏热区回归测试书',
          author: const Value('纸页'),
          format: BookFormat.txt,
          filePath: path,
          fileHash: 'reading-state-toolbar-hash',
          fileSize: file.lengthSync(),
          addedAt: DateTime.utc(2026, 12, 30),
        ),
      ),
    );
    expect(book, isNotNull);

    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: ReaderPage(book: book, repository: repository),
      ),
    );
    await _waitForPagedReader(tester);
    expect(find.byKey(const ValueKey('reader-error')), findsNothing);
    expect(
      find.byKey(const ValueKey('text-reader-paged-view')),
      findsOneWidget,
    );

    final controller = tester
        .widget<TextReaderView>(find.byType(TextReaderView))
        .controller;
    const bottomKey = ValueKey('reader-toolbar-bottom');
    const buttonKeys = <String>[
      'reader-toolbar-shelf',
      'reader-toolbar-toc',
      'reader-toolbar-previous-chapter',
      'reader-toolbar-next-chapter',
      'reader-toolbar-bookmark',
      'reader-toolbar-settings',
    ];
    const removedKeys = <String>[
      'reader-toolbar-top',
      'reader-toolbar-back',
      'reader-font-decrease',
      'reader-font-increase',
      'reader-toolbar-theme',
    ];
    expect(find.byKey(bottomKey), findsNothing, reason: '纯正文初始应隐藏底栏');
    for (final key in removedKeys) {
      expect(
        find.byKey(ValueKey(key)),
        findsNothing,
        reason: '旧双栏/字号/主题控件 $key 不应存在',
      );
    }

    final layoutBefore = controller.layout;
    final layoutRevisionBefore = controller.layoutRevision;
    final navigationRevisionBefore = controller.navigationRevision;
    final anchorBefore = controller.anchor;
    final pageIndexBefore = controller.currentPageIndex;
    final pageCountBefore = controller.pageCount;
    final readerFinder = find.byKey(const ValueKey('text-reader-view'));
    final readerRectBefore = tester.getRect(readerFinder);
    final pagedFinder = find.byKey(
      ValueKey('reader-paged-${controller.chapterIndex}-$layoutRevisionBefore'),
    );
    expect(pagedFinder, findsOneWidget);
    final pagedStateBefore = tester.state(pagedFinder);
    final readingArea = find.byKey(const ValueKey('reader-reading-area'));
    expect(readingArea, findsOneWidget);
    final areaCenter = tester.getCenter(readingArea);

    // 单次中央轻点：下一帧即出现唯一底栏。
    await tester.tapAt(areaCenter);
    await tester.pump();
    expect(
      find.byKey(bottomKey),
      findsOneWidget,
      reason: '中央轻点后应在下一帧呼出唯一定位在底部的工具栏',
    );
    for (final key in buttonKeys) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: '底栏缺少按钮 $key');
    }
    expect(
      find.byKey(const ValueKey('reader-toolbar-progress')),
      findsOneWidget,
      reason: '底栏缺少进度滑条 reader-toolbar-progress',
    );
    for (final key in removedKeys) {
      expect(
        find.byKey(ValueKey(key)),
        findsNothing,
        reason: '新单底栏中不应再出现 $key',
      );
    }

    // 热区：底栏 6 个按钮 + 进度条，宽高均不小于 44 逻辑像素。
    for (final key in [...buttonKeys, 'reader-toolbar-progress']) {
      final finder = find.byKey(ValueKey(key));
      expect(finder, findsOneWidget);
      final size = tester.getSize(finder);
      expect(
        size.width,
        greaterThanOrEqualTo(44.0),
        reason: '$key 热区宽度 ${size.width} < 44',
      );
      expect(
        size.height,
        greaterThanOrEqualTo(44.0),
        reason: '$key 热区高度 ${size.height} < 44',
      );
    }

    // 开启底栏只是覆盖层：不重排、不导航、不改变阅读区尺寸，也不重建 paged 渲染状态。
    expect(
      controller.layoutRevision,
      layoutRevisionBefore,
      reason: '呼出底栏不得重新排版',
    );
    expect(
      controller.navigationRevision,
      navigationRevisionBefore,
      reason: '呼出底栏不得触发导航',
    );
    expect(controller.anchor, anchorBefore);
    expect(controller.currentPageIndex, pageIndexBefore);
    expect(controller.pageCount, pageCountBefore);
    expect(
      identical(controller.layout, layoutBefore),
      isTrue,
      reason: '呼出底栏后应复用同一个 ChapterLayout 对象',
    );
    expect(
      tester.getRect(readerFinder),
      readerRectBefore,
      reason: '覆盖层不得挤压阅读区尺寸',
    );
    expect(
      pagedFinder,
      findsOneWidget,
      reason: 'layoutRevision 不变时 paged reader 的 key 应保持不变',
    );
    expect(
      identical(tester.state(pagedFinder), pagedStateBefore),
      isTrue,
      reason: '呼出底栏不得重建 paged reader 状态/管线',
    );

    // 底栏打开时点击正文任意位置：只收起底栏，不翻页。
    final areaRect = tester.getRect(readingArea);
    await tester.tapAt(
      Offset(areaRect.left + areaRect.width * 0.1, areaCenter.dy),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(bottomKey), findsNothing, reason: '再次轻点阅读区应收起底栏');
    expect(
      controller.currentPageIndex,
      pageIndexBefore,
      reason: '收起底栏的那次点击不能穿透成翻页',
    );
    expect(controller.anchor, anchorBefore);
    expect(controller.layoutRevision, layoutRevisionBefore);
    expect(controller.navigationRevision, navigationRevisionBefore);
    expect(
      identical(controller.layout, layoutBefore),
      isTrue,
      reason: '收起底栏不得重排',
    );
    expect(
      identical(tester.state(pagedFinder), pagedStateBefore),
      isTrue,
      reason: '收起底栏不得重建 paged reader 状态/管线',
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    // Same drift cleanup timer as the unmount case above.
    await tester.pump(const Duration(milliseconds: 1));
  });
}

ReadingAnchor _anchorOfProgress(ReadingProgress progress) {
  return ReadingAnchor(
    chapterIndex: progress.chapterIndex,
    paragraphIndex: progress.paragraphIndex,
    charOffset: progress.charOffset,
  );
}

int _blockIndexForParagraph(ChapterLayout layout, int paragraphIndex) {
  return layout.chapter.blocks.indexWhere(
    (block) =>
        block.kind == DocumentBlockKind.text &&
        block.paragraphIndex == paragraphIndex,
  );
}

String _layoutSignature(ChapterLayout layout) {
  final buffer = StringBuffer()
    ..write('${layout.contentWidth}/${layout.contentHeight}/')
    ..write('${layout.pages.length}/')
    ..write(layout.blockOffsets.join(','))
    ..write('/')
    ..write(layout.blockExtents.join(','));
  for (final page in layout.pages) {
    buffer.write('|');
    for (final entry in page.entries) {
      buffer.write(
        '${entry.paragraphIndex}:${entry.lineStart}-${entry.lineEnd}'
        '@${entry.gapBefore};',
      );
    }
  }
  return buffer.toString();
}

Future<void> _pumpTextReader(
  WidgetTester tester,
  ReaderController controller,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ReaderTheme.light,
      home: Scaffold(body: TextReaderView(controller: controller)),
    ),
  );
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (controller.layout != null && !controller.isLoading) break;
  }
  await tester.pumpAndSettle();
  expect(controller.error, isNull, reason: 'TextReaderView loaded with error');
  expect(
    controller.layout,
    isNotNull,
    reason: 'TextReaderView did not lay out',
  );
  expect(
    controller.layout!.viewport,
    controller.viewport,
    reason: 'layout viewport is stale',
  );
}

Future<void> _resizeReader(
  WidgetTester tester,
  ReaderController controller,
  Size size,
) async {
  await tester.binding.setSurfaceSize(size);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 16));
    if (controller.viewport == size &&
        controller.layout?.viewport == size &&
        !controller.isLoading) {
      break;
    }
  }
  await tester.pumpAndSettle();
  expect(
    controller.viewport,
    size,
    reason: 'viewport did not follow surface $size',
  );
  expect(
    controller.layout?.viewport,
    size,
    reason: 'layout was not rebuilt for surface $size',
  );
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
}

ScrollPosition _scrollPosition(WidgetTester tester) {
  final scrollable = find.descendant(
    of: find.byKey(const ValueKey('text-reader-scroll-view')),
    matching: find.byType(Scrollable),
  );
  expect(
    scrollable,
    findsOneWidget,
    reason: 'scroll reader should expose exactly one Scrollable',
  );
  return tester.state<ScrollableState>(scrollable).position;
}

/// Asserts that the text coordinate [expected] is unchanged AND that the
/// rendered output really shows that exact paragraph/character in view:
/// - paged: the current page's built line covers the anchor character and lies
///   inside the page's content viewport;
/// - scroll: the anchored paragraph's rendered block is inside the scroll
///   content viewport with at least one full line visible.
Future<void> _expectAnchorInViewport(
  WidgetTester tester,
  ReaderController controller,
  MemoryTextSource source,
  ReadingAnchor expected, {
  required String reason,
}) async {
  final layout = controller.layout;
  expect(layout, isNotNull, reason: '$reason: layout missing');
  expect(
    controller.anchor,
    expected,
    reason: '$reason: anchor coordinate moved',
  );
  expect(
    layout!.chapterIndex,
    expected.chapterIndex,
    reason: '$reason: laid-out chapter changed',
  );
  final chapter = source.chapterAt(expected.chapterIndex);
  expect(
    expected.paragraphIndex,
    inInclusiveRange(0, chapter.blocks.length - 1),
    reason: '$reason: paragraph index out of range',
  );
  final block = chapter.blocks[expected.paragraphIndex];
  expect(
    block.kind,
    DocumentBlockKind.text,
    reason: '$reason: anchor paragraph is not text',
  );
  final text = readerDisplayText(block);
  expect(
    expected.charOffset,
    inInclusiveRange(0, text.length - 1),
    reason: '$reason: charOffset is not inside the paragraph text',
  );
  expect(
    text.startsWith(
      paragraphMarker(expected.chapterIndex, expected.paragraphIndex),
    ),
    isTrue,
    reason: '$reason: source paragraph lost its chapter/paragraph marker',
  );
  expect(
    layout.chapter.blocks.length,
    chapter.blocks.length,
    reason: '$reason: layout block count differs from source',
  );
  final laidOutBlock = layout.chapter.blocks[expected.paragraphIndex];
  expect(
    readerDisplayText(laidOutBlock),
    text,
    reason:
        '$reason: laid-out paragraph text is not the anchored source paragraph',
  );
  final appearance = controller.appearance;
  final viewport = layout.viewport;

  if (appearance.mode == ReaderViewMode.paged) {
    expect(
      layout.viewport,
      controller.viewport,
      reason: '$reason: paged layout viewport is stale',
    );
    expect(
      controller.currentPageIndex,
      layout.pageIndexForAnchor(expected),
      reason:
          '$reason: current page ${controller.currentPageIndex} is not the page '
          'containing anchor ${expected.paragraphIndex}:${expected.charOffset}',
    );
    ReaderPageEntry? covering;
    var coveringPage = -1;
    for (var p = 0; p < layout.pages.length; p++) {
      for (final entry in layout.pages[p].entries) {
        if (entry.kind != DocumentBlockKind.text ||
            entry.paragraphIndex != expected.paragraphIndex) {
          continue;
        }
        if (expected.charOffset >= entry.lineStart &&
            expected.charOffset < entry.lineEnd) {
          covering = entry;
          coveringPage = p;
        }
      }
    }
    expect(
      covering,
      isNotNull,
      reason:
          '$reason: no laid-out line covers paragraph ${expected.paragraphIndex} '
          'offset ${expected.charOffset}',
    );
    expect(
      coveringPage,
      controller.currentPageIndex,
      reason:
          '$reason: the line covering the anchor is on page $coveringPage '
          'but current page is ${controller.currentPageIndex}',
    );
    expect(
      covering!.text,
      text.substring(covering.lineStart, covering.lineEnd),
      reason: '$reason: laid-out line text is not the source paragraph slice',
    );
    final anchorChar = text[expected.charOffset];
    expect(
      covering.text[expected.charOffset - covering.lineStart],
      anchorChar,
      reason:
          '$reason: the anchor character is not at the laid-out line position',
    );

    final pageFinder = find.byKey(ValueKey('text-reader-page-$coveringPage'));
    expect(
      pageFinder,
      findsOneWidget,
      reason: '$reason: current page widget $coveringPage is not built',
    );
    final lineFinder = find.descendant(
      of: pageFinder,
      matching: find.byKey(
        ValueKey(
          'text-reader-paged-line-${covering.paragraphIndex}-${covering.lineStart}',
        ),
      ),
    );
    expect(
      lineFinder,
      findsOneWidget,
      reason:
          '$reason: paragraph ${covering.paragraphIndex} line '
          '${covering.lineStart} is not rendered inside page $coveringPage',
    );
    final rendered = tester.widget<Text>(lineFinder);
    expect(
      rendered.data ?? rendered.textSpan?.toPlainText(),
      covering.text,
      reason: '$reason: rendered line text differs from layout',
    );
    final rect = tester.getRect(lineFinder);
    expect(
      rect.top,
      greaterThanOrEqualTo(appearance.pageMargin - 1.0),
      reason:
          '$reason: anchored line $rect is above the paged content viewport',
    );
    expect(
      rect.bottom,
      lessThanOrEqualTo(viewport.height - appearance.pageMargin + 1.0),
      reason:
          '$reason: anchored line $rect is below the paged content viewport',
    );
    expect(
      rect.left,
      greaterThanOrEqualTo(appearance.pageMargin - 1.0),
      reason:
          '$reason: anchored line $rect is left of the paged content viewport',
    );
    expect(
      rect.right,
      lessThanOrEqualTo(viewport.width - appearance.pageMargin + 1.0),
      reason:
          '$reason: anchored line $rect is right of the paged content viewport',
    );
    return;
  }

  // Scroll mode.
  final blockIndex = _blockIndexForParagraph(layout, expected.paragraphIndex);
  expect(
    blockIndex,
    greaterThanOrEqualTo(0),
    reason: '$reason: anchored paragraph has no scroll block index',
  );
  final blockFinder = find.byKey(
    ValueKey('text-reader-scroll-block-$blockIndex'),
  );
  expect(
    blockFinder,
    findsOneWidget,
    reason:
        '$reason: anchored paragraph block $blockIndex is not built/visible in '
        'the scroll viewport',
  );
  final rendered = tester.widget<Text>(blockFinder);
  expect(
    rendered.data ?? rendered.textSpan?.toPlainText(),
    text,
    reason: '$reason: rendered scroll block is not the anchored paragraph text',
  );
  final rect = tester.getRect(blockFinder);
  final contentTop = appearance.pageMargin;
  final contentBottom = viewport.height - appearance.pageMargin;
  final visibleTop = math.max(rect.top, contentTop);
  final visibleBottom = math.min(rect.bottom, contentBottom);
  final lineHeight = appearance.fontSize * appearance.lineHeight;
  expect(
    visibleBottom - visibleTop,
    greaterThanOrEqualTo(lineHeight - 0.5),
    reason:
        '$reason: anchored paragraph ${expected.paragraphIndex} is not visible in '
        'the scroll content viewport [${contentTop.toStringAsFixed(1)}, '
        '${contentBottom.toStringAsFixed(1)}]; text rect is $rect',
  );
}

/// A repository whose progress writes stay pending until the test releases
/// them individually. It records how many writes were ever started at once.
class _GatedProgressRepository extends LibraryRepository {
  _GatedProgressRepository(super.db);

  final List<ReadingProgress> started = <ReadingProgress>[];
  final List<Completer<void>> _gates = <Completer<void>>[];
  int _inFlight = 0;
  int maxInFlight = 0;

  @override
  Future<void> saveReadingProgress(
    String bookId,
    ReadingProgress progress,
  ) async {
    _inFlight++;
    if (_inFlight > maxInFlight) maxInFlight = _inFlight;
    started.add(progress);
    final gate = Completer<void>();
    _gates.add(gate);
    try {
      await gate.future;
    } finally {
      _inFlight--;
    }
  }

  void releaseOldestPending() {
    for (final gate in _gates) {
      if (!gate.isCompleted) {
        gate.complete();
        return;
      }
    }
    fail('No pending progress save to release.');
  }
}
