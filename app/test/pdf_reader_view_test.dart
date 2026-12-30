import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf_reader/pdf_reader.dart';
import 'package:reader_app/services/pdf_book_source.dart';
import 'package:reader_app/widgets/pdf_reader_view.dart';

import 'support/pdf_fixtures.dart';

void main() {
  testWidgets('first page renders, page turns work and no chrome is built', (
    tester,
  ) async {
    final source = PdfBookSource.fromBytes(
      bytes: buildSamplePdf(),
      bookId: 'viewer',
    );
    addTearDown(source.dispose);
    var currentPage = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PdfReaderView(
            source: source,
            onPageChanged: (index) => currentPage = index,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(currentPage, 0);
    expect(find.byKey(const Key('pdf-page-view')), findsOneWidget);
    expect(find.byKey(const Key('pdf-page-0')), findsOneWidget);
    expect(find.byType(PdfPageCanvas), findsWidgets);
    final firstCanvas = tester.widget<PdfPageCanvas>(
      find.descendant(
        of: find.byKey(const Key('pdf-page-0')),
        matching: find.byType(PdfPageCanvas),
      ),
    );
    expect(firstCanvas.page.pageNumber, 1);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(BottomNavigationBar), findsNothing);
    expect(find.byType(SearchBar), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.fling(
      find.byKey(const Key('pdf-page-0')),
      const Offset(-500, 0),
      1200,
    );
    await tester.pumpAndSettle();

    expect(currentPage, 1);
    expect(find.byKey(const Key('pdf-page-1')), findsOneWidget);
    final secondCanvas = tester.widget<PdfPageCanvas>(
      find.descendant(
        of: find.byKey(const Key('pdf-page-1')),
        matching: find.byType(PdfPageCanvas),
      ),
    );
    expect(secondCanvas.page.pageNumber, 2);

    await tester.fling(
      find.byKey(const Key('pdf-page-1')),
      const Offset(500, 0),
      1200,
    );
    await tester.pumpAndSettle();
    expect(currentPage, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pinch magnifies the page and locks page-swiping while zoomed', (
    tester,
  ) async {
    final source = PdfBookSource.fromBytes(
      bytes: buildSamplePdf(),
      bookId: 'zoom',
    );
    addTearDown(source.dispose);
    var currentPage = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PdfReaderView(
            source: source,
            onPageChanged: (index) => currentPage = index,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final viewerTopLeft = tester.getTopLeft(
      find.byKey(const Key('pdf-page-0')),
    );
    final viewerBottomRight = tester.getBottomRight(
      find.byKey(const Key('pdf-page-0')),
    );
    final center = Offset.lerp(viewerTopLeft, viewerBottomRight, 0.5)!;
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

    var viewer = tester.widget<InteractiveViewer>(
      find.byKey(const Key('pdf-interactive-viewer-0')),
    );
    expect(
      viewer.transformationController!.value.getMaxScaleOnAxis(),
      greaterThan(1.05),
    );
    expect(viewer.panEnabled, isTrue);
    final pageView = tester.widget<PageView>(
      find.byKey(const Key('pdf-page-view')),
    );
    expect(pageView.physics, isA<NeverScrollableScrollPhysics>());

    await tester.drag(
      find.byKey(const Key('pdf-page-0')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    expect(currentPage, 0);
    viewer = tester.widget<InteractiveViewer>(
      find.byKey(const Key('pdf-interactive-viewer-0')),
    );
    expect(
      viewer.transformationController!.value.getMaxScaleOnAxis(),
      greaterThan(1.05),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('a PDF without an outline still renders every page', (
    tester,
  ) async {
    final source = PdfBookSource.fromBytes(
      bytes: buildNoOutlinePdf(),
      bookId: 'no-outline-view',
    );
    addTearDown(source.dispose);
    expect(source.toc, isEmpty);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PdfReaderView(source: source, initialPage: 1)),
      ),
    );
    await tester.pumpAndSettle();

    final canvas = tester.widget<PdfPageCanvas>(
      find.descendant(
        of: find.byKey(const Key('pdf-page-1')),
        matching: find.byType(PdfPageCanvas),
      ),
    );
    expect(canvas.page.pageNumber, 2);
    expect(find.textContaining('Still Reading'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
