import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/models/reading_anchor.dart';
import 'package:reader_app/reading/reader_controller.dart';
import 'package:reader_app/reading/text_reader_view.dart';
import 'package:reader_app/theme/reader_palette.dart';

import 'support/text_fixtures.dart';

const Size _portrait = Size(360, 640);

Finder _currentPage(ReaderController controller) =>
    find.byKey(ValueKey('text-reader-page-${controller.currentPageIndex}'));

Future<void> _waitForLayout(
  WidgetTester tester,
  ReaderController controller,
) async {
  for (var i = 0; i < 50; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (controller.layout != null && !controller.isLoading) break;
  }
  await tester.pumpAndSettle();
  expect(controller.layout, isNotNull);
}

Future<void> _pumpTextReader(
  WidgetTester tester,
  ReaderController controller,
) async {
  await tester.binding.setSurfaceSize(_portrait);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: TextReaderView(controller: controller)),
    ),
  );
  await _waitForLayout(tester, controller);
}

void _expectCurrentPageShows(
  WidgetTester tester,
  ReaderController controller,
  String marker,
) {
  expect(
    find.byKey(ValueKey('text-reader-page-${controller.currentPageIndex}')),
    findsOneWidget,
  );
  expect(
    find.descendant(
      of: _currentPage(controller),
      matching: find.textContaining(marker),
    ),
    findsWidgets,
    reason:
        'expected $marker on page ${controller.currentPageIndex} at '
        '${controller.anchor}',
  );
}

void main() {
  testWidgets(
    'B1–B3: font size, spacing and five theme flips keep chapter 5 paragraph 3 visible',
    (tester) async {
      final source = MemoryTextSource();
      const target = ReadingAnchor(chapterIndex: 4, paragraphIndex: 2);
      final marker = paragraphMarker(
        target.chapterIndex,
        target.paragraphIndex,
      );
      final controller = ReaderController(
        source: source,
        initialAnchor: target,
      );
      addTearDown(controller.dispose);

      await _pumpTextReader(tester, controller);
      expect(controller.anchor, target);
      expect(controller.currentPageIndex, 0);
      _expectCurrentPageShows(tester, controller, marker);
      final initialPages = controller.pageCount;

      // B1: a larger font reflows the chapter, but the same paragraph stays
      // in the current viewport.
      controller.updateAppearance(
        controller.appearance.copyWith(
          font: ReaderFontPreset.song,
          fontSize: 24,
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.anchor, target);
      expect(controller.pageCount, greaterThan(initialPages));
      expect(
        controller.currentPageIndex,
        controller.layout!.pageIndexForAnchor(target),
      );
      _expectCurrentPageShows(tester, controller, marker);

      // B2: line height, paragraph spacing and page margins are all wired
      // through the same layout path and preserve the anchor.
      for (final next in <ReaderAppearance>[
        controller.appearance.copyWith(lineHeight: 2.05),
        controller.appearance.copyWith(paragraphSpacing: 24),
        controller.appearance.copyWith(pageMargin: 32),
      ]) {
        final previousRevision = controller.layoutRevision;
        controller.updateAppearance(next);
        await tester.pumpAndSettle();
        expect(controller.anchor, target);
        expect(controller.layoutRevision, greaterThan(previousRevision));
        _expectCurrentPageShows(tester, controller, marker);
      }

      // B3: five palette flips never change chapter, paragraph or offset.
      for (final palette in <ReaderPaletteChoice>[
        ReaderPaletteChoice.night,
        ReaderPaletteChoice.eyeCare,
        ReaderPaletteChoice.day,
        ReaderPaletteChoice.night,
        ReaderPaletteChoice.eyeCare,
      ]) {
        controller.updateAppearance(
          controller.appearance.copyWith(palette: palette),
        );
        await tester.pumpAndSettle();
        expect(controller.anchor, target);
        final expected = ReaderPalettes.of(palette);
        final surface = tester.widget<ColoredBox>(
          find.byKey(const ValueKey('text-reader-view')),
        );
        expect(surface.color, expected.background);
        _expectCurrentPageShows(tester, controller, marker);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B4: paged → scroll → paged keeps the text anchor and visible paragraph',
    (tester) async {
      final source = MemoryTextSource();
      const target = ReadingAnchor(chapterIndex: 2, paragraphIndex: 4);
      final marker = paragraphMarker(
        target.chapterIndex,
        target.paragraphIndex,
      );
      final controller = ReaderController(
        source: source,
        initialAnchor: target,
      );
      addTearDown(controller.dispose);

      await _pumpTextReader(tester, controller);
      expect(controller.anchor, target);
      _expectCurrentPageShows(tester, controller, marker);

      controller.updateAppearance(
        controller.appearance.copyWith(mode: ReaderViewMode.scroll),
      );
      await tester.pumpAndSettle();
      expect(controller.anchor, target);
      expect(
        find.byKey(const ValueKey('text-reader-paged-view')),
        findsNothing,
      );
      final targetBlock = find.byKey(
        ValueKey('text-reader-scroll-block-${target.paragraphIndex}'),
      );
      expect(targetBlock, findsOneWidget);
      expect(tester.widget<Text>(targetBlock).data, contains(marker));
      final visibleParagraphRect = tester.getRect(targetBlock);
      expect(visibleParagraphRect.top, greaterThanOrEqualTo(0));
      expect(visibleParagraphRect.top, lessThan(_portrait.height));
      expect(visibleParagraphRect.bottom, greaterThan(0));

      // Scrolling reports a paragraph anchor, not a pixel offset.
      await tester.drag(
        find.byKey(const ValueKey('text-reader-scroll-view')),
        const Offset(0, -260),
      );
      await tester.pumpAndSettle();
      final scrolledAnchor = controller.anchor;
      expect(scrolledAnchor.chapterIndex, target.chapterIndex);
      expect(scrolledAnchor.paragraphIndex, greaterThan(target.paragraphIndex));
      final laterMarker = paragraphMarker(
        scrolledAnchor.chapterIndex,
        scrolledAnchor.paragraphIndex,
      );

      controller.updateAppearance(
        controller.appearance.copyWith(mode: ReaderViewMode.paged),
      );
      await tester.pumpAndSettle();
      expect(controller.anchor, scrolledAnchor);
      expect(
        controller.currentPageIndex,
        controller.layout!.pageIndexForAnchor(scrolledAnchor),
      );
      _expectCurrentPageShows(tester, controller, laterMarker);

      // A second round trip proves the same anchor survives both directions.
      controller.updateAppearance(
        controller.appearance.copyWith(mode: ReaderViewMode.scroll),
      );
      await tester.pumpAndSettle();
      expect(controller.anchor, scrolledAnchor);
      final laterBlock = find.byKey(
        ValueKey('text-reader-scroll-block-${scrolledAnchor.paragraphIndex}'),
      );
      expect(laterBlock, findsOneWidget);
      final laterRect = tester.getRect(laterBlock);
      expect(laterRect.top, greaterThanOrEqualTo(0));
      expect(laterRect.top, lessThan(_portrait.height));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'B5: rotation and split-screen viewports keep the chapter 5 paragraph 3 anchor',
    (tester) async {
      final source = MemoryTextSource();
      const target = ReadingAnchor(chapterIndex: 4, paragraphIndex: 2);
      final marker = paragraphMarker(
        target.chapterIndex,
        target.paragraphIndex,
      );
      final controller = ReaderController(
        source: source,
        initialAnchor: target,
      );
      addTearDown(controller.dispose);

      await _pumpTextReader(tester, controller);
      expect(controller.anchor, target);
      _expectCurrentPageShows(tester, controller, marker);

      for (final size in <Size>[
        const Size(640, 360),
        const Size(360, 640),
        const Size(360, 320),
        const Size(640, 360),
      ]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpAndSettle();
        expect(controller.viewport, size);
        expect(controller.anchor, target);
        // The current page is derived from the new layout, not kept from the
        // previous viewport.
        expect(
          controller.currentPageIndex,
          controller.layout!.pageIndexForAnchor(target),
        );
        _expectCurrentPageShows(tester, controller, marker);
      }

      // Split-screen in continuous-scroll mode also retains the paragraph.
      controller.updateAppearance(
        controller.appearance.copyWith(mode: ReaderViewMode.scroll),
      );
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(360, 320));
      await tester.pumpAndSettle();
      expect(controller.viewport, const Size(360, 320));
      expect(controller.anchor, target);
      final block = find.byKey(
        ValueKey('text-reader-scroll-block-${target.paragraphIndex}'),
      );
      expect(block, findsOneWidget);
      final rect = tester.getRect(block);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.top, lessThan(320));
      expect(tester.takeException(), isNull);
    },
  );
}
