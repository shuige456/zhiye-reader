import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/models/reading_anchor.dart';
import 'package:reader_app/reading/chapter_layout.dart';
import 'package:reader_app/reading/reader_controller.dart';
import 'package:reader_app/theme/reader_palette.dart';

import 'support/text_fixtures.dart';

const Size _viewport = Size(360, 640);

Future<void> _flushMicrotasks() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

Future<void> _turnForwardToNextChapter(ReaderController controller) async {
  final startingChapter = controller.chapterIndex;
  var guard = 0;
  while (controller.chapterIndex == startingChapter && guard++ < 80) {
    await controller.nextPage();
    await _flushMicrotasks();
  }
  expect(controller.chapterIndex, startingChapter + 1);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'keeps only the visible chapter and its two neighbors in memory',
    () async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);

      await controller.updateViewport(_viewport);
      await _flushMicrotasks();

      expect(controller.chapterIndex, 0);
      expect(controller.layout, isNotNull);
      expect(controller.pageCount, greaterThan(1));
      expect(controller.anchor, ReadingAnchor.start);
      expect(controller.currentPageIndex, 0);
      expect(source.loadedIndexes.toSet(), <int>{0, 1});
      expect(controller.cachedChapterIndexes, <int>{0, 1});

      await _turnForwardToNextChapter(controller);
      expect(controller.chapterIndex, 1);
      expect(controller.currentPageIndex, 0);
      expect(source.loadedIndexes.toSet(), <int>{0, 1, 2});
      expect(controller.cachedChapterIndexes, <int>{0, 1, 2});

      await _turnForwardToNextChapter(controller);
      await _flushMicrotasks();
      expect(controller.chapterIndex, 2);
      expect(controller.cachedChapterIndexes, <int>{1, 2, 3});
      expect(controller.cachedChapterIndexes.length, 3);
      expect(source.loadedIndexes, isNot(contains(4)));
      expect(source.loadedIndexes.length, lessThan(8));

      await controller.previousPage();
      await _flushMicrotasks();
      expect(controller.chapterIndex, 1);
      expect(controller.currentPageIndex, controller.pageCount - 1);
      expect(controller.anchor.paragraphIndex, greaterThan(0));
    },
  );

  test(
    'keeps the exact paragraph/character anchor through all typography changes',
    () async {
      final source = MemoryTextSource();
      final controller = ReaderController(source: source);
      addTearDown(controller.dispose);

      await controller.updateViewport(_viewport);
      await _flushMicrotasks();
      final target = const ReadingAnchor(
        chapterIndex: 4,
        paragraphIndex: 2,
        charOffset: 7,
      );
      await controller.goToAnchor(target);
      await _flushMicrotasks();

      expect(controller.chapterIndex, 4);
      expect(controller.anchor, target);
      final initialPages = controller.pageCount;
      final initialPageIndex = controller.currentPageIndex;
      var previousRevision = controller.layoutRevision;

      final changes = <ReaderAppearance Function(ReaderAppearance)>[
        (value) => value.copyWith(font: ReaderFontPreset.song),
        (value) => value.copyWith(fontSize: 24),
        (value) => value.copyWith(lineHeight: 2.05),
        (value) => value.copyWith(paragraphSpacing: 24),
        (value) => value.copyWith(pageMargin: 32),
        (value) => value.copyWith(palette: ReaderPaletteChoice.night),
        (value) => value.copyWith(mode: ReaderViewMode.scroll),
      ];

      for (final change in changes) {
        controller.updateAppearance(change(controller.appearance));
        await _flushMicrotasks();
        final layout = controller.layout!;
        expect(controller.anchor, target);
        expect(controller.chapterIndex, 4);
        expect(layout.chapterIndex, 4);
        expect(controller.currentPageIndex, layout.pageIndexForAnchor(target));
        expect(controller.layoutRevision, greaterThan(previousRevision));
        expect(
          layout.pageIndexForAnchor(target),
          greaterThanOrEqualTo(initialPageIndex),
        );
        previousRevision = controller.layoutRevision;
      }

      expect(controller.pageCount, greaterThan(initialPages));
      final body = readerBodyStyle(controller.appearance, controller.palette);
      expect(body.fontSize, 24);
      expect(body.fontFamily, ReaderFontPreset.song.family);
      expect(body.height, 2.05);
      expect(controller.palette.background, ReaderPalettes.night.background);
    },
  );

  test(
    'typography dimensions from settings are reflected in the body style',
    () {
      const appearance = ReaderAppearance(
        font: ReaderFontPreset.hei,
        fontSize: 21,
        lineHeight: 1.9,
        paragraphSpacing: 18,
        pageMargin: 30,
        palette: ReaderPaletteChoice.eyeCare,
      );
      final style = readerBodyStyle(
        appearance,
        ReaderPalettes.of(appearance.palette),
      );
      expect(style.fontFamily, ReaderFontPreset.hei.family);
      expect(style.fontFamilyFallback, ReaderFontPreset.hei.fallback);
      expect(style.fontSize, 21);
      expect(style.height, 1.9);
      expect(style.color, ReaderPalettes.eyeCare.ink);
    },
  );

  test('clamps stale anchors and exposes a calm retryable error', () async {
    final source = MemoryTextSource()..failingChapters.add(2);
    final controller = ReaderController(source: source);
    addTearDown(controller.dispose);

    await controller.updateViewport(_viewport);
    await _flushMicrotasks();
    await controller.goToAnchor(
      const ReadingAnchor(chapterIndex: 1, paragraphIndex: 999, charOffset: 30),
    );
    await _flushMicrotasks();
    expect(controller.chapterIndex, 1);
    expect(controller.anchor.paragraphIndex, 9);
    expect(controller.anchor.charOffset, 0);

    await controller.goToChapter(2);
    expect(controller.error, '这一章暂时无法显示，请稍后重试');
    expect(controller.isLoading, isFalse);

    source.failingChapters.clear();
    await controller.goToChapter(2);
    await _flushMicrotasks();
    expect(controller.error, isNull);
    expect(controller.chapterIndex, 2);
    expect(controller.layout!.chapterIndex, 2);
  });

  test(
    'scroll anchors report paragraphs and preserve character offset',
    () async {
      final source = MemoryTextSource();
      final controller = ReaderController(
        source: source,
        appearance: const ReaderAppearance(mode: ReaderViewMode.scroll),
      );
      addTearDown(controller.dispose);

      await controller.updateViewport(_viewport);
      await _flushMicrotasks();
      controller.updateScrollAnchor(
        const ReadingAnchor(chapterIndex: 0, paragraphIndex: 5),
      );
      expect(controller.anchor.paragraphIndex, 5);
      expect(controller.anchor.charOffset, 0);
      expect(
        controller.currentPageIndex,
        controller.layout!.pageIndexForAnchor(controller.anchor),
      );

      controller.updateScrollAnchor(
        const ReadingAnchor(chapterIndex: 0, paragraphIndex: 5, charOffset: 12),
      );
      expect(controller.anchor.paragraphIndex, 5);
      expect(controller.anchor.charOffset, 0);
      expect(
        controller.anchor,
        const ReadingAnchor(chapterIndex: 0, paragraphIndex: 5),
      );
    },
  );
}
