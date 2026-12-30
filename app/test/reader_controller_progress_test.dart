import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/models/reading_anchor.dart';
import 'package:reader_app/reading/reader_controller.dart';

const Size _viewport = Size(360, 640);

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

class _ChapterSpec {
  const _ChapterSpec(this.title, this.paragraphs);

  final String title;
  final int paragraphs;
}

const List<_ChapterSpec> _unevenSpecs = <_ChapterSpec>[
  _ChapterSpec('序章·很短', 1),
  _ChapterSpec('第一章·也短', 2),
  _ChapterSpec('第二章·中等', 10),
  _ChapterSpec('第三章·很长', 46),
];

/// A lazy, deterministic four-chapter book whose chapters differ wildly in
/// length. Chapter metadata carries character counts, and individual loads can
/// be held behind completers to exercise out-of-order navigation races.
class _UnevenBookSource implements DocumentSource {
  _UnevenBookSource({
    List<_ChapterSpec> specs = _unevenSpecs,
    Set<int> hiddenCharCounts = const <int>{},
  }) {
    for (var chapter = 0; chapter < specs.length; chapter++) {
      final text = <String>[
        for (
          var paragraph = 0;
          paragraph < specs[chapter].paragraphs;
          paragraph++
        )
          'C${chapter}P$paragraph '
              '${List<String>.filled(5, '纸页安静地翻过一页，让目光慢下来。').join()}',
      ].join('\n');
      final parsed = ParsedChapter.fromPlainText(
        index: chapter,
        title: specs[chapter].title,
        text: text,
      );
      _parsed.add(parsed);
      _chapters.add(
        DocumentChapterInfo(
          index: chapter,
          id: 'chapter-$chapter',
          title: specs[chapter].title,
          charCount: hiddenCharCounts.contains(chapter)
              ? null
              : parsed.plainText.length,
        ),
      );
    }
  }

  final List<ParsedChapter> _parsed = <ParsedChapter>[];
  final List<DocumentChapterInfo> _chapters = <DocumentChapterInfo>[];

  /// Chapters whose [loadChapter] waits for a test-controlled completion.
  final Set<int> heldChapters = <int>{};
  final Map<int, Completer<ParsedChapter>> pendingLoads =
      <int, Completer<ParsedChapter>>{};
  final List<int> loadedIndexes = <int>[];

  ParsedChapter chapterAt(int index) => _parsed[index];

  @override
  String get bookId => 'uneven-progress-book';

  @override
  String get title => '不等长进度测试书';

  @override
  String get author => '测试作者';

  @override
  String get formatLabel => 'TXT';

  @override
  DocumentMetadata get metadata => DocumentMetadata(
    bookId: bookId,
    title: title,
    author: author,
    formatLabel: formatLabel,
  );

  @override
  List<DocumentChapterInfo> get chapters =>
      List<DocumentChapterInfo>.unmodifiable(_chapters);

  @override
  List<TocEntry> get toc => <TocEntry>[
    for (final chapter in _chapters)
      TocEntry(title: chapter.title, chapterIndex: chapter.index),
  ];

  @override
  Future<ParsedChapter> loadChapter(int index) {
    loadedIndexes.add(index);
    if (heldChapters.contains(index)) {
      final completer = Completer<ParsedChapter>();
      pendingLoads[index] = completer;
      return completer.future;
    }
    return Future<ParsedChapter>.value(_parsed[index]);
  }

  @override
  Future<void> dispose() async {}
}

Future<ReaderController> _boot(_UnevenBookSource source) async {
  final controller = ReaderController(source: source);
  await controller.updateViewport(_viewport);
  await _flush();
  return controller;
}

/// First progress value (in 1/10000 steps) whose destination is the last page
/// of [chapter]. Used so tests do not hard-code pagination numbers.
double _progressForLastPageOf(ReaderController controller, int chapter) {
  for (var i = 1; i < 10000; i++) {
    final value = i / 10000;
    final target = controller.resolveProgress(value);
    if (target.chapterIndex > chapter) break;
    if (target.chapterIndex == chapter &&
        target.pageCount > 0 &&
        target.pageIndex == target.pageCount - 1) {
      return value;
    }
  }
  throw StateError('no progress lands on the last page of chapter $chapter');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'progress is weighted by pages and resolves 0, 0.5, 0.9 and 1.0',
    () async {
      final source = _UnevenBookSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);
      await controller.updateViewport(_viewport);
      await _flush();

      // Measure every chapter's real page count through the normal navigation
      // path, so the expected mapping is derived from actual content.
      final pages = <int>[];
      for (var i = 0; i < source.chapters.length; i++) {
        await controller.goToChapter(i);
        await _flush();
        expect(controller.chapterIndex, i);
        pages.add(controller.pageCount);
      }
      expect(pages.first, 1, reason: 'opening chapter should be a single page');
      expect(pages[2], greaterThan(pages[1]));
      expect(
        pages[3],
        greaterThan(pages[2] * 2),
        reason: 'the last chapter must dominate the page weight',
      );
      final total = pages.fold<int>(0, (sum, count) => sum + count);
      final start = <int>[];
      var running = 0;
      for (final count in pages) {
        start.add(running);
        running += count;
      }
      final lastChapter = source.chapters.length - 1;
      // goToChapter entered the last chapter at its first page; move to the
      // final page through the public chapter navigation path.
      await controller.goToChapter(lastChapter, toEnd: true);
      await _flush();
      expect(controller.chapterIndex, lastChapter);
      expect(controller.currentPageIndex, pages[lastChapter] - 1);
      expect(controller.pageProgress, 1.0);

      final zero = controller.resolveProgress(0);
      expect(zero.progress, 0);
      expect(zero.chapterIndex, 0);
      expect(zero.pageIndex, 0);
      expect(zero.pageCount, pages[0]);
      expect(zero.chapterTitle, source.chapters[0].title);
      expect(zero.percent, 0);
      // Chapter 0 has no live layout right now, so its anchor is resolved when
      // the jump actually loads the chapter, not from an unrelated layout.
      expect(zero.anchor, isNull);
      expect(zero.isExact, isFalse);

      final half = controller.resolveProgress(0.5);
      final halfSlot = (0.5 * (total - 1)).round();
      expect(
        halfSlot,
        greaterThanOrEqualTo(start[lastChapter]),
        reason: 'half of the pages must fall inside the huge last chapter',
      );
      expect(half.chapterIndex, lastChapter);
      expect(half.pageIndex, halfSlot - start[lastChapter]);
      expect(half.pageCount, pages[lastChapter]);
      expect(
        half.chapterIndex,
        isNot(1),
        reason: 'equal-chapter weighting would land near chapter 1',
      );
      expect(
        half.chapterFraction,
        closeTo(half.pageIndex / (pages[lastChapter] - 1), 1e-9),
      );
      expect(half.chapterTitle, source.chapters[lastChapter].title);
      expect(half.percent, 50);

      final late = controller.resolveProgress(0.9);
      final lateSlot = (0.9 * (total - 1)).round();
      expect(late.chapterIndex, lastChapter);
      expect(late.pageIndex, lateSlot - start[lastChapter]);
      expect(late.pageIndex, greaterThan(half.pageIndex));
      expect(late.percent, 90);

      final end = controller.resolveProgress(1.0);
      expect(end.chapterIndex, lastChapter);
      expect(end.pageIndex, pages[lastChapter] - 1);
      expect(end.pageCount, pages[lastChapter]);
      expect(end.chapterFraction, 1.0);
      expect(end.percent, 100);
      expect(
        end.anchor,
        controller.layout!.anchorForPage(pages[lastChapter] - 1),
      );

      // Values outside the track clamp to the first/last page.
      final below = controller.resolveProgress(-0.4);
      expect(below.progress, 0);
      expect(below.chapterIndex, 0);
      expect(below.pageIndex, 0);
      expect(below.percent, 0);
      final above = controller.resolveProgress(1.7);
      expect(above.progress, 1.0);
      expect(above.chapterIndex, lastChapter);
      expect(above.pageIndex, pages[lastChapter] - 1);
      expect(above.percent, 100);
      final nan = controller.resolveProgress(double.nan);
      expect(nan.progress, 0);
      expect(nan.chapterIndex, 0);

      // Every chapter boundary: first and last page of each chapter map back to
      // that chapter, never spilling into a neighbour.
      for (var i = 0; i < pages.length; i++) {
        final firstValue = start[i] / (total - 1);
        final first = controller.resolveProgress(firstValue);
        expect(first.chapterIndex, i, reason: 'first page of chapter $i');
        expect(first.pageIndex, 0, reason: 'first page of chapter $i');
        final lastValue = (start[i] + pages[i] - 1) / (total - 1);
        final last = controller.resolveProgress(lastValue);
        expect(last.chapterIndex, i, reason: 'last page of chapter $i');
        expect(last.pageIndex, pages[i] - 1, reason: 'last page of chapter $i');
        expect(last.pageCount, pages[i]);
        expect(last.isExact, i == lastChapter);
      }
    },
  );

  test('preview is synchronous and loads nothing; commit lands on the target page', () async {
    final source = _UnevenBookSource();
    final controller = ReaderController(source: source);
    addTearDown(controller.dispose);
    await controller.updateViewport(_viewport);
    await _flush();

    expect(controller.chapterIndex, 0);
    expect(controller.currentPageIndex, 0);
    expect(controller.anchor, ReadingAnchor.start);
    expect(controller.pageProgress, 0);
    expect(controller.currentChapterTitle, '序章·很短');
    final loadedBefore = List<int>.of(source.loadedIndexes);
    final navBefore = controller.navigationRevision;
    final layoutBefore = controller.layoutRevision;
    var notifications = 0;
    controller.addListener(() => notifications++);

    controller.previewProgress(0.5);
    expect(notifications, 1);
    final halfPreview = controller.progressPreview!;
    expect(halfPreview.progress, 0.5);
    expect(halfPreview.chapterIndex, greaterThan(0));
    expect(
      halfPreview.chapterTitle,
      source.chapters[halfPreview.chapterIndex].title,
    );
    expect(halfPreview.percent, 50);
    expect(halfPreview.isExact, isFalse);

    controller.previewProgress(0.9);
    final latePreview = controller.progressPreview!;
    expect(latePreview.chapterIndex, source.chapters.length - 1);
    expect(latePreview.pageIndex, greaterThan(0));
    expect(latePreview.percent, 90);

    // Previewing is pure metadata math: no chapter loads, no page/anchor move.
    expect(source.loadedIndexes, loadedBefore);
    expect(controller.chapterIndex, 0);
    expect(controller.currentPageIndex, 0);
    expect(controller.anchor, ReadingAnchor.start);
    expect(controller.navigationRevision, navBefore);
    expect(controller.layoutRevision, layoutBefore);
    expect(controller.isLoading, isFalse);
    // Repeating the same preview value is a no-op notification-wise.
    final countBeforeRepeat = notifications;
    controller.previewProgress(0.9);
    expect(notifications, countBeforeRepeat);

    await controller.commitProgress(0.9);
    await _flush();
    expect(latePreview.isExact, isFalse);
    expect(controller.progressPreview, isNull);
    expect(controller.chapterIndex, latePreview.chapterIndex);
    expect(controller.layout!.chapterIndex, latePreview.chapterIndex);
    final expectedPage =
        (latePreview.chapterFraction * (controller.pageCount - 1))
            .round()
            .clamp(0, controller.pageCount - 1)
            .toInt();
    expect(controller.currentPageIndex, expectedPage);
    expect(controller.anchor, controller.layout!.anchorForPage(expectedPage));
    expect(controller.anchor.chapterIndex, controller.chapterIndex);
    expect(controller.navigationRevision, greaterThan(navBefore));
    expect(controller.isLoading, isFalse);
    expect(controller.error, isNull);
    // The resting progress round-trips to the page we actually landed on.
    final landed = controller.resolveProgress(controller.pageProgress);
    expect(landed.chapterIndex, controller.chapterIndex);
    expect(landed.pageIndex, controller.currentPageIndex);
    expect(landed.anchor, controller.anchor);

    // Back to the very beginning through the public alias.
    final navAfterJump = controller.navigationRevision;
    await controller.goToBookProgress(0);
    await _flush();
    expect(controller.chapterIndex, 0);
    expect(controller.currentPageIndex, 0);
    expect(controller.anchor, ReadingAnchor.start);
    expect(controller.pageProgress, 0);
    expect(controller.navigationRevision, greaterThan(navAfterJump));

    // 100% lands on the last page of the last chapter.
    await controller.goToBookProgress(1.0);
    await _flush();
    final last = source.chapters.length - 1;
    expect(controller.chapterIndex, last);
    expect(controller.currentPageIndex, controller.pageCount - 1);
    expect(
      controller.anchor,
      controller.layout!.anchorForPage(controller.pageCount - 1),
    );
    expect(controller.pageProgress, 1.0);
    expect(
      controller.resolveProgress(controller.pageProgress).pageIndex,
      controller.currentPageIndex,
    );
    expect(controller.error, isNull);
  });

  test('back-and-forth commits stay inside the book and round-trip to the same page', () async {
    final source = _UnevenBookSource();
    final controller = await _boot(source);
    addTearDown(controller.dispose);

    const values = <double>[
      0,
      1,
      0.5,
      0.9,
      1.0,
      0.0,
      0.33,
      0.99,
      0.1,
      1.0,
      0.75,
      0.0,
      0.6,
      0.05,
      0.5,
    ];
    for (final value in values) {
      await controller.goToBookProgress(value);
      await _flush();
      expect(controller.progressPreview, isNull, reason: 'value $value');
      expect(
        controller.chapterIndex,
        inInclusiveRange(0, source.chapters.length - 1),
        reason: 'value $value',
      );
      final layout = controller.layout!;
      expect(
        layout.chapterIndex,
        controller.chapterIndex,
        reason: 'value $value',
      );
      expect(controller.pageCount, layout.pageCount);
      expect(
        controller.currentPageIndex,
        inInclusiveRange(0, layout.pageCount - 1),
        reason: 'value $value',
      );
      expect(
        controller.anchor,
        layout.anchorForPage(controller.currentPageIndex),
        reason: 'value $value',
      );
      expect(
        layout.pageIndexForAnchor(controller.anchor),
        controller.currentPageIndex,
        reason: 'value $value',
      );
      expect(
        controller.pageProgress,
        inInclusiveRange(0.0, 1.0),
        reason: 'value $value',
      );
      final roundTrip = controller.resolveProgress(controller.pageProgress);
      expect(
        roundTrip.chapterIndex,
        controller.chapterIndex,
        reason: 'value $value',
      );
      expect(
        roundTrip.pageIndex,
        controller.currentPageIndex,
        reason: 'value $value',
      );
      expect(roundTrip.pageCount, layout.pageCount, reason: 'value $value');
      expect(roundTrip.isExact, isTrue, reason: 'value $value');
      expect(roundTrip.anchor, controller.anchor, reason: 'value $value');
      expect(controller.error, isNull);
      expect(controller.isLoading, isFalse);
    }
    // The last requested value was 0.5, which falls in the huge last chapter.
    expect(controller.chapterIndex, source.chapters.length - 1);
  });

  test(
    'only the newest commit wins when earlier loads resolve out of order',
    () async {
      final source = _UnevenBookSource();
      final controller = await _boot(source);
      addTearDown(controller.dispose);

      final targetA = controller.resolveProgress(
        _progressForLastPageOf(controller, 2),
      );
      final targetB = controller.resolveProgress(
        _progressForLastPageOf(controller, 3),
      );
      expect(targetA.chapterIndex, 2);
      expect(targetA.pageIndex, targetA.pageCount - 1);
      expect(targetB.chapterIndex, 3);
      expect(targetB.pageIndex, targetB.pageCount - 1);
      expect(targetA.isExact, isFalse);

      source.heldChapters.addAll(<int>{2, 3});
      final first = controller.commitProgress(targetA.progress);
      await _flush();
      final loadA = source.pendingLoads[2];
      expect(loadA, isNotNull);
      expect(controller.isLoading, isTrue);
      expect(controller.progressPreview?.chapterIndex, 2);
      expect(controller.chapterIndex, 0);

      final second = controller.commitProgress(targetB.progress);
      await _flush();
      final loadB = source.pendingLoads[3];
      expect(loadB, isNotNull);
      expect(controller.progressPreview?.chapterIndex, 3);
      expect(controller.chapterIndex, 0);

      // The newer load finishes first and is applied.
      source.heldChapters.remove(2);
      loadB!.complete(source.chapterAt(3));
      await _flush();
      await second;
      expect(controller.chapterIndex, 3);
      expect(controller.layout!.chapterIndex, 3);
      expect(controller.currentPageIndex, controller.pageCount - 1);
      expect(
        controller.anchor,
        controller.layout!.anchorForPage(controller.pageCount - 1),
      );
      expect(controller.progressPreview, isNull);
      expect(controller.isLoading, isFalse);

      // The superseded load resolving later must not steal the reader back.
      loadA!.complete(source.chapterAt(2));
      await _flush();
      await first;
      expect(controller.chapterIndex, 3);
      expect(controller.layout!.chapterIndex, 3);
      expect(controller.currentPageIndex, controller.pageCount - 1);
      expect(controller.progressPreview, isNull);
      expect(controller.error, isNull);
      expect(controller.isLoading, isFalse);
      final landed = controller.resolveProgress(controller.pageProgress);
      expect(landed.chapterIndex, 3);
      expect(landed.pageIndex, controller.currentPageIndex);
    },
  );

  test(
    'a final commit in the current chapter cancels a pending jump elsewhere',
    () async {
      final source = _UnevenBookSource();
      final controller = await _boot(source);
      addTearDown(controller.dispose);
      expect(controller.chapterIndex, 0);
      expect(controller.currentPageIndex, 0);

      final far = _progressForLastPageOf(controller, 3);
      source.heldChapters.add(3);
      final pending = controller.commitProgress(far);
      await _flush();
      final heldLoad = source.pendingLoads[3];
      expect(heldLoad, isNotNull);
      expect(controller.isLoading, isTrue);
      expect(controller.progressPreview?.chapterIndex, 3);

      final home = controller.commitProgress(0);
      await _flush();
      await home;
      expect(controller.chapterIndex, 0);
      expect(controller.currentPageIndex, 0);
      expect(controller.anchor, ReadingAnchor.start);
      expect(controller.isLoading, isFalse);
      expect(controller.progressPreview, isNull);

      heldLoad!.complete(source.chapterAt(3));
      await _flush();
      await pending;
      expect(controller.chapterIndex, 0);
      expect(controller.layout!.chapterIndex, 0);
      expect(controller.currentPageIndex, 0);
      expect(controller.anchor, ReadingAnchor.start);
      expect(controller.isLoading, isFalse);
      expect(controller.error, isNull);
    },
  );

  test('preview uses only available metadata when character counts are unknown', () async {
    final source = _UnevenBookSource(hiddenCharCounts: const <int>{0, 1, 2, 3});
    final controller = await _boot(source);
    addTearDown(controller.dispose);

    final loadedBefore = List<int>.of(source.loadedIndexes);
    controller.previewProgress(0.5);
    final preview = controller.progressPreview!;
    expect(
      preview.chapterIndex,
      inInclusiveRange(0, source.chapters.length - 1),
    );
    expect(preview.chapterTitle, source.chapters[preview.chapterIndex].title);
    expect(preview.pageCount, greaterThan(0));
    expect(source.loadedIndexes, loadedBefore);
    expect(controller.chapterIndex, 0);
    expect(controller.anchor, ReadingAnchor.start);

    // Once each chapter has actually been laid out, its measured page count is
    // used even though the metadata never exposed a character count.
    final pages = <int>[];
    for (var i = 0; i < source.chapters.length; i++) {
      await controller.goToChapter(i);
      await _flush();
      pages.add(controller.pageCount);
    }
    final total = pages.fold<int>(0, (sum, count) => sum + count);
    final startOfLast = pages[0] + pages[1] + pages[2];
    final slot = (0.9 * (total - 1)).round();
    final target = controller.resolveProgress(0.9);
    expect(target.chapterIndex, 3);
    expect(target.pageIndex, slot - startOfLast);
    expect(target.pageCount, pages[3]);
    expect(target.isExact, isTrue);
  });

  test('an empty document previews and commits without throwing', () async {
    final source = _UnevenBookSource(specs: const <_ChapterSpec>[]);
    final controller = ReaderController(source: source);
    addTearDown(controller.dispose);
    await controller.updateViewport(_viewport);
    await _flush();

    expect(controller.pageProgress, 0);
    expect(controller.currentChapterTitle, '尚无章节');
    final target = controller.resolveProgress(0.5);
    expect(target.chapterIndex, 0);
    expect(target.pageCount, 0);
    expect(target.pageIndex, 0);
    expect(target.anchor, isNull);
    expect(target.isExact, isFalse);
    expect(target.chapterTitle, '尚无章节');
    expect(target.percent, 50);

    controller.previewProgress(0.7);
    expect(controller.progressPreview?.percent, 70);
    await controller.commitProgress(0.7);
    expect(controller.progressPreview, isNull);
    expect(controller.chapterIndex, 0);
    expect(controller.isLoading, isFalse);
  });
}
