import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/reading/reader_controller.dart';

import 'support/text_fixtures.dart';

void main() {
  test('long text stress keeps the window bounded while turning pages', () async {
    final source = MemoryTextSource(chapterCount: 4, paragraphsPerChapter: 800);
    final controller = ReaderController(source: source);
    final total = Stopwatch()..start();
    final firstLayout = Stopwatch()..start();
    await controller.updateViewport(const Size(360, 640));
    firstLayout.stop();
    await Future<void>.delayed(Duration.zero);
    addTearDown(controller.dispose);

    expect(controller.error, isNull);
    expect(controller.pageCount, greaterThan(20));
    expect(controller.cachedChapterIndexes.length, lessThanOrEqualTo(3));

    // Simulate sustained rapid page turning across chapter boundaries.
    final turns = Stopwatch()..start();
    for (var i = 0; i < 320; i++) {
      await controller.nextPage();
    }
    turns.stop();
    await Future<void>.delayed(Duration.zero);
    expect(controller.error, isNull);
    expect(controller.chapterIndex, greaterThan(0));
    expect(controller.cachedChapterIndexes.length, lessThanOrEqualTo(3));

    // Reflow under every typography control while staying on the same anchor.
    final before = controller.anchor;
    final typography = Stopwatch()..start();
    for (final appearance in <ReaderAppearance>[
      controller.appearance.copyWith(font: ReaderFontPreset.song),
      controller.appearance.copyWith(fontSize: 24),
      controller.appearance.copyWith(lineHeight: 2.0),
      controller.appearance.copyWith(paragraphSpacing: 20),
      controller.appearance.copyWith(pageMargin: 36),
    ]) {
      controller.updateAppearance(appearance);
      expect(controller.error, isNull);
      expect(controller.anchor.chapterIndex, before.chapterIndex);
      expect(controller.anchor.paragraphIndex, before.paragraphIndex);
    }
    typography.stop();
    total.stop();

    // Keep the numbers in CI logs as a local stress baseline, not as a
    // hardware frame-rate claim.
    // ignore: avoid_print
    print(
      'T3.1_STRESS chars=${source.chapterCount * source.paragraphsPerChapter * 70} '
      'pagesPerChapter=${controller.pageCount} '
      'firstLayoutMs=${firstLayout.elapsedMilliseconds} '
      'turns=${turns.elapsedMilliseconds}ms '
      'typographyReflowMs=${typography.elapsedMilliseconds} '
      'totalMs=${total.elapsedMilliseconds} '
      'cached=${controller.cachedChapterIndexes.length}',
    );
  });
}
