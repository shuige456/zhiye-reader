import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_reader/pdf_reader.dart';
import 'package:reader_app/services/pdf_book_source.dart';
import 'package:reader_app/widgets/pdf_reader_view.dart';

import 'support/pdf_fixtures.dart';

/// Directory-jump support for T3.3: PDF pages are addressed by zero-based
/// index and reached through [PdfReaderViewState.goToPage].
void main() {
  group('PdfReaderView.goToPage', () {
    late PdfBookSource source;
    late GlobalKey<PdfReaderViewState> viewKey;
    late List<int> reported;

    setUp(() {
      source = PdfBookSource.fromBytes(
        bytes: buildSamplePdf(),
        bookId: 'pdf-navigation',
      );
      viewKey = GlobalKey<PdfReaderViewState>();
      reported = <int>[];
      expect(source.pageCount, samplePdfPageCount);
    });

    tearDown(() => source.dispose());

    Future<PdfReaderViewState> pumpView(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PdfReaderView(
              key: viewKey,
              source: source,
              onPageChanged: reported.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = viewKey.currentState;
      expect(state, isNotNull);
      return state!;
    }

    PdfPageCanvas canvasOn(WidgetTester tester, int index) {
      return tester.widget<PdfPageCanvas>(
        find.descendant(
          of: find.byKey(Key('pdf-page-$index')),
          matching: find.byType(PdfPageCanvas),
        ),
      );
    }

    PageView pageView(WidgetTester tester) {
      return tester.widget<PageView>(find.byKey(const Key('pdf-page-view')));
    }

    testWidgets(
      'jumps straight to pages 2 and 3 and reports each change once',
      (tester) async {
        final state = await pumpView(tester);
        expect(state.currentPage, 0);
        expect(reported, isEmpty);
        expect(find.byKey(const Key('pdf-page-0')), findsOneWidget);

        // The jump completes without waiting for an animation frame.
        await state.goToPage(2);
        expect(state.currentPage, 2);
        expect(reported, <int>[2]);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pdf-page-2')), findsOneWidget);
        expect(find.byKey(const Key('pdf-page-0')), findsNothing);
        expect(canvasOn(tester, 2).page.pageNumber, 3);

        await state.goToPage(3);
        expect(state.currentPage, 3);
        expect(reported, <int>[2, 3]);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('pdf-page-3')), findsOneWidget);
        expect(find.byKey(const Key('pdf-page-2')), findsNothing);
        expect(canvasOn(tester, 3).page.pageNumber, 4);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('clamps targets to the page range and skips redundant jumps', (
      tester,
    ) async {
      final state = await pumpView(tester);

      await state.goToPage(-5);
      await tester.pumpAndSettle();
      expect(state.currentPage, 0);
      expect(reported, isEmpty);
      expect(find.byKey(const Key('pdf-page-0')), findsOneWidget);

      await state.goToPage(99);
      await tester.pumpAndSettle();
      expect(state.currentPage, 3);
      expect(reported, <int>[3]);
      expect(find.byKey(const Key('pdf-page-3')), findsOneWidget);
      expect(canvasOn(tester, 3).page.pageNumber, 4);

      await state.goToPage(1000);
      await tester.pumpAndSettle();
      expect(state.currentPage, 3);
      expect(reported, <int>[3]);

      await state.goToPage(-1);
      await tester.pumpAndSettle();
      expect(state.currentPage, 0);
      expect(reported, <int>[3, 0]);
      expect(find.byKey(const Key('pdf-page-0')), findsOneWidget);
      expect(find.byKey(const Key('pdf-page-3')), findsNothing);

      await state.goToPage(0);
      await tester.pumpAndSettle();
      expect(state.currentPage, 0);
      expect(reported, <int>[3, 0]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('turnPage still works before and after a directory jump', (
      tester,
    ) async {
      final state = await pumpView(tester);

      final before = state.turnPage(1);
      await tester.pumpAndSettle();
      await before;
      expect(state.currentPage, 1);
      expect(reported, <int>[1]);
      expect(canvasOn(tester, 1).page.pageNumber, 2);

      await state.goToPage(2);
      await tester.pumpAndSettle();
      expect(state.currentPage, 2);
      expect(reported, <int>[1, 2]);

      final back = state.turnPage(-1);
      await tester.pumpAndSettle();
      await back;
      expect(state.currentPage, 1);
      expect(reported, <int>[1, 2, 1]);
      expect(find.byKey(const Key('pdf-page-1')), findsOneWidget);

      final forward = state.turnPage(1);
      await tester.pumpAndSettle();
      await forward;
      expect(state.currentPage, 2);
      expect(reported, <int>[1, 2, 1, 2]);
      expect(canvasOn(tester, 2).page.pageNumber, 3);

      // Edge turns stay put and do not emit callbacks.
      await state.goToPage(3);
      await tester.pumpAndSettle();
      final atEnd = state.turnPage(1);
      await tester.pumpAndSettle();
      await atEnd;
      expect(state.currentPage, 3);
      expect(reported, <int>[1, 2, 1, 2, 3]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('jumps while magnified and restores page swiping afterwards', (
      tester,
    ) async {
      final state = await pumpView(tester);
      await _pinchToZoom(tester, 0);

      var viewer = tester.widget<InteractiveViewer>(
        find.byKey(const Key('pdf-interactive-viewer-0')),
      );
      expect(
        viewer.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(1.05),
      );
      expect(viewer.panEnabled, isTrue);
      expect(pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

      // A table-of-contents jump must not be blocked by the zoom lock.
      await state.goToPage(2);
      await tester.pumpAndSettle();
      expect(state.currentPage, 2);
      expect(reported, <int>[2]);
      expect(find.byKey(const Key('pdf-page-2')), findsOneWidget);
      expect(canvasOn(tester, 2).page.pageNumber, 3);
      expect(pageView(tester).physics, isA<PageScrollPhysics>());
      viewer = tester.widget<InteractiveViewer>(
        find.byKey(const Key('pdf-interactive-viewer-2')),
      );
      expect(
        viewer.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1.0, 1e-9),
      );
      expect(viewer.panEnabled, isFalse);

      // Swiping works again on the freshly reached page.
      await tester.fling(
        find.byKey(const Key('pdf-page-2')),
        const Offset(-500, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(state.currentPage, 3);
      expect(reported, <int>[2, 3]);
      expect(find.byKey(const Key('pdf-page-3')), findsOneWidget);

      // Zoom page 3, jump away again, then return to page 0 at 1x.
      await _pinchToZoom(tester, 3);
      expect(pageView(tester).physics, isA<NeverScrollableScrollPhysics>());
      await state.goToPage(0);
      await tester.pumpAndSettle();
      expect(state.currentPage, 0);
      expect(reported, <int>[2, 3, 0]);
      expect(find.byKey(const Key('pdf-page-0')), findsOneWidget);
      viewer = tester.widget<InteractiveViewer>(
        find.byKey(const Key('pdf-interactive-viewer-0')),
      );
      expect(
        viewer.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1.0, 1e-9),
      );
      expect(viewer.panEnabled, isFalse);
      expect(pageView(tester).physics, isA<PageScrollPhysics>());
      expect(tester.takeException(), isNull);
    });
  });
}

Future<void> _pinchToZoom(WidgetTester tester, int pageIndex) async {
  final page = find.byKey(Key('pdf-page-$pageIndex'));
  final topLeft = tester.getTopLeft(page);
  final bottomRight = tester.getBottomRight(page);
  final center = Offset.lerp(topLeft, bottomRight, 0.5)!;
  final gestureA = await tester.startGesture(
    center - const Offset(30, 0),
    pointer: 1,
  );
  final gestureB = await tester.startGesture(
    center + const Offset(30, 0),
    pointer: 2,
  );
  await tester.pump();
  await gestureA.moveBy(const Offset(-80, 0));
  await gestureB.moveBy(const Offset(80, 0));
  await tester.pump();
  await gestureA.up();
  await gestureB.up();
  await tester.pumpAndSettle();
}
