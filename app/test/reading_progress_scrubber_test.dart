import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/models/reading_anchor.dart';
import 'package:reader_app/reading/reader_controller.dart';
import 'package:reader_app/theme/reader_palette.dart';
import 'package:reader_app/widgets/reading_progress_scrubber.dart';

import 'support/text_fixtures.dart';

const Size _viewport = Size(360, 640);

const ValueKey<String> _chapterKey = ValueKey<String>('reader-toolbar-chapter');
const ValueKey<String> _percentKey = ValueKey<String>('reader-toolbar-percent');
const ValueKey<String> _progressKey = ValueKey<String>(
  'reader-toolbar-progress',
);

Future<void> _flush() async {
  await Future<void>.delayed(Duration.zero);
  await Future<void>.delayed(Duration.zero);
}

/// Lays out every chapter once so page measurements are real, then returns to
/// the first page of the book.
Future<void> _prepare(ReaderController controller) async {
  await controller.updateViewport(_viewport);
  await _flush();
  for (var i = 0; i < controller.source.chapters.length; i++) {
    await controller.goToChapter(i);
    await _flush();
  }
  await controller.goToChapter(0);
  await _flush();
}

Widget _app(
  ReaderController controller, {
  bool enabled = true,
  List<Widget> trailing = const <Widget>[],
}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 360,
          child: ReadingProgressScrubber(
            controller: controller,
            palette: ReaderPalettes.of(controller.appearance.palette),
            enabled: enabled,
            trailing: trailing,
          ),
        ),
      ),
    ),
  );
}

Future<ReaderController> _readyController(
  WidgetTester tester,
  MemoryTextSource source,
) async {
  final controller = ReaderController(source: source);
  addTearDown(controller.dispose);
  await tester.runAsync(() => _prepare(controller));
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('shows the current chapter, percentage and slider position', (
    tester,
  ) async {
    final source = MemoryTextSource(chapterCount: 4, paragraphsPerChapter: 6);
    final controller = await _readyController(tester, source);
    expect(controller.chapterIndex, 0);
    expect(controller.currentPageIndex, 0);

    await tester.pumpWidget(_app(controller));
    await tester.pump();

    expect(find.byType(ReadingProgressScrubber), findsOneWidget);
    expect(find.byKey(_progressKey), findsOneWidget);
    final slider = tester.widget<Slider>(find.byKey(_progressKey));
    expect(slider.value, 0);
    expect(slider.onChanged, isNotNull);
    expect(slider.onChangeEnd, isNotNull);
    expect(controller.pageProgress, 0);

    final chapter = tester.widget<Text>(find.byKey(_chapterKey));
    expect(chapter.data, '第1章');
    expect(chapter.data, controller.currentChapterTitle);
    expect(tester.widget<Text>(find.byKey(_percentKey)).data, '0%');
    expect(tester.widget<Text>(find.byKey(_chapterKey)).maxLines, 1);
    expect(
      tester.widget<Text>(find.byKey(_chapterKey)).overflow,
      TextOverflow.ellipsis,
    );

    // The slider keeps the same comfortable hit height as the old toolbar
    // track so the existing single-toolbar layout metrics still hold.
    final size = tester.getSize(find.byKey(_progressKey));
    expect(size.width, greaterThan(44));
    expect(size.height, greaterThanOrEqualTo(44));
  });

  testWidgets('dragging previews the chapter and only releasing navigates', (
    tester,
  ) async {
    final source = MemoryTextSource(chapterCount: 4, paragraphsPerChapter: 6);
    final controller = await _readyController(tester, source);
    await tester.pumpWidget(_app(controller));
    await tester.pump();

    final startChapter = controller.chapterIndex;
    final startPage = controller.currentPageIndex;
    final startAnchor = controller.anchor;
    final startNavigation = controller.navigationRevision;
    final startLayout = controller.layoutRevision;
    expect(startChapter, 0);
    expect(startPage, 0);
    expect(startAnchor, ReadingAnchor.start);

    final sliderFinder = find.byKey(_progressKey);
    final rect = tester.getRect(sliderFinder);
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.center.dy),
    );
    await tester.pump();
    await gesture.moveTo(Offset(rect.right - 30, rect.center.dy));
    await tester.pump();

    final preview = controller.progressPreview;
    expect(
      preview,
      isNotNull,
      reason: 'holding a drag should produce a preview',
    );
    expect(preview!.progress, greaterThan(0.85));
    expect(preview.chapterIndex, source.chapters.length - 1);
    expect(controller.chapterIndex, startChapter);
    expect(controller.currentPageIndex, startPage);
    expect(controller.anchor, startAnchor);
    expect(controller.navigationRevision, startNavigation);
    expect(controller.layoutRevision, startLayout);
    expect(controller.isLoading, isFalse);

    // Labels and thumb follow the pointer while the reader stays put.
    expect(
      tester.widget<Text>(find.byKey(_chapterKey)).data,
      preview.chapterTitle,
    );
    expect(preview.chapterTitle, '第4章');
    expect(
      tester.widget<Text>(find.byKey(_percentKey)).data,
      '${(preview.progress * 100).round()}%',
    );
    expect(
      tester.widget<Slider>(sliderFinder).value,
      closeTo(preview.progress, 1e-9),
    );

    // Drag back toward the beginning, still without committing.
    await gesture.moveTo(Offset(rect.left + 40, rect.center.dy));
    await tester.pump();
    final leftPreview = controller.progressPreview!;
    expect(leftPreview.progress, lessThan(0.1));
    expect(leftPreview.chapterIndex, 0);
    expect(leftPreview.chapterTitle, '第1章');
    expect(tester.widget<Text>(find.byKey(_chapterKey)).data, '第1章');
    expect(
      tester.widget<Text>(find.byKey(_percentKey)).data,
      '${(leftPreview.progress * 100).round()}%',
    );
    expect(controller.chapterIndex, startChapter);
    expect(controller.anchor, startAnchor);
    expect(controller.navigationRevision, startNavigation);

    // And forward again while still holding: the last preview must win.
    await gesture.moveTo(Offset(rect.right - 30, rect.center.dy));
    await tester.pump();
    final finalPreview = controller.progressPreview!;
    expect(finalPreview.progress, greaterThan(0.85));
    expect(finalPreview.chapterIndex, source.chapters.length - 1);
    expect(controller.chapterIndex, startChapter);
    expect(controller.anchor, startAnchor);
    expect(controller.navigationRevision, startNavigation);

    // Releasing commits the destination that was under the pointer.
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.progressPreview, isNull);
    expect(controller.chapterIndex, finalPreview.chapterIndex);
    expect(controller.chapterIndex, isNot(startChapter));
    expect(controller.layout!.chapterIndex, controller.chapterIndex);
    expect(
      controller.currentPageIndex,
      inInclusiveRange(0, controller.pageCount - 1),
    );
    expect(controller.currentPageIndex, controller.pageCount - 1);
    expect(
      controller.anchor,
      controller.layout!.anchorForPage(controller.currentPageIndex),
    );
    expect(controller.navigationRevision, greaterThan(startNavigation));
    expect(controller.error, isNull);

    expect(
      tester.widget<Text>(find.byKey(_chapterKey)).data,
      controller.currentChapterTitle,
    );
    expect(tester.widget<Text>(find.byKey(_chapterKey)).data, '第4章');
    expect(tester.widget<Text>(find.byKey(_percentKey)).data, '100%');
    expect(controller.pageProgress, 1.0);
    expect(
      tester.widget<Slider>(sliderFinder).value,
      closeTo(controller.pageProgress, 1e-9),
    );
  });

  testWidgets('dragging to both extremes lands on the first and last page', (
    tester,
  ) async {
    final source = MemoryTextSource(chapterCount: 4, paragraphsPerChapter: 6);
    final controller = await _readyController(tester, source);
    await tester.pumpWidget(_app(controller));
    await tester.pump();

    final sliderFinder = find.byKey(_progressKey);
    final rect = tester.getRect(sliderFinder);
    final startNavigation = controller.navigationRevision;

    // Drag to the far right: preview shows the tail of the book.
    var gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.center.dy),
    );
    await tester.pump();
    await gesture.moveTo(Offset(rect.right - 2, rect.center.dy));
    await tester.pump();
    final tail = controller.progressPreview!;
    expect(tail.progress, 1.0);
    expect(tail.percent, 100);
    expect(tail.chapterIndex, source.chapters.length - 1);
    expect(tail.pageIndex, tail.pageCount - 1);
    expect(tester.widget<Text>(find.byKey(_percentKey)).data, '100%');
    expect(controller.chapterIndex, 0);
    expect(controller.currentPageIndex, 0);
    expect(controller.anchor, ReadingAnchor.start);
    expect(controller.navigationRevision, startNavigation);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.chapterIndex, source.chapters.length - 1);
    expect(controller.currentPageIndex, controller.pageCount - 1);
    expect(
      controller.anchor,
      controller.layout!.anchorForPage(controller.pageCount - 1),
    );
    expect(controller.pageProgress, 1.0);
    expect(controller.progressPreview, isNull);
    expect(controller.navigationRevision, greaterThan(startNavigation));

    // Drag back to the far left: the whole way home, still ending on page 0.
    final navigationBeforeReturn = controller.navigationRevision;
    gesture = await tester.startGesture(Offset(rect.center.dx, rect.center.dy));
    await tester.pump();
    await gesture.moveTo(Offset(rect.left + 2, rect.center.dy));
    await tester.pump();
    final head = controller.progressPreview!;
    expect(head.progress, 0);
    expect(head.percent, 0);
    expect(head.chapterIndex, 0);
    expect(head.pageIndex, 0);
    expect(head.chapterTitle, '第1章');
    expect(tester.widget<Text>(find.byKey(_chapterKey)).data, '第1章');
    expect(tester.widget<Text>(find.byKey(_percentKey)).data, '0%');
    // Still on the last chapter until the finger lifts.
    expect(controller.chapterIndex, source.chapters.length - 1);
    expect(controller.pageProgress, 1.0);
    expect(controller.navigationRevision, navigationBeforeReturn);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.chapterIndex, 0);
    expect(controller.currentPageIndex, 0);
    expect(controller.anchor, ReadingAnchor.start);
    expect(controller.pageProgress, 0);
    expect(controller.progressPreview, isNull);
    expect(controller.navigationRevision, greaterThan(navigationBeforeReturn));
    expect(tester.widget<Text>(find.byKey(_chapterKey)).data, '第1章');
    expect(tester.widget<Text>(find.byKey(_percentKey)).data, '0%');
    expect(tester.widget<Slider>(sliderFinder).value, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'enabled=false disables the track and trailing widgets sit beside the slider',
    (tester) async {
      final source = MemoryTextSource(chapterCount: 4, paragraphsPerChapter: 6);
      final controller = await _readyController(tester, source);
      await tester.pumpWidget(
        _app(
          controller,
          enabled: false,
          trailing: const <Widget>[
            SizedBox(key: ValueKey('test-trailing'), width: 48, height: 44),
          ],
        ),
      );
      await tester.pump();

      final sliderFinder = find.byKey(_progressKey);
      final slider = tester.widget<Slider>(sliderFinder);
      expect(slider.onChanged, isNull);
      expect(slider.onChangeEnd, isNull);
      expect(find.byKey(const ValueKey('test-trailing')), findsOneWidget);
      final sliderRect = tester.getRect(sliderFinder);
      final trailingRect = tester.getRect(
        find.byKey(const ValueKey('test-trailing')),
      );
      expect(trailingRect.left, greaterThanOrEqualTo(sliderRect.right - 0.01));
      expect(trailingRect.center.dy, closeTo(sliderRect.center.dy, 1.0));

      await tester.drag(sliderFinder, const Offset(120, 0));
      await tester.pump();
      expect(controller.progressPreview, isNull);
      expect(controller.chapterIndex, 0);
      expect(controller.currentPageIndex, 0);
      expect(controller.pageProgress, 0);
      expect(controller.anchor, ReadingAnchor.start);
      expect(tester.takeException(), isNull);
    },
  );
}
