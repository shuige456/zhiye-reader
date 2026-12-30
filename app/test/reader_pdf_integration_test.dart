import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/theme/app_theme.dart';

Book _pdfBook({String path = '../samples/纸页测试文档.pdf'}) {
  return Book(
    id: 'integration-pdf',
    title: '纸页测试文档',
    format: BookFormat.pdf,
    filePath: path,
    fileHash: 'integration-hash',
    fileSize: 5417,
    addedAt: DateTime.utc(2026, 12, 30),
  );
}

Future<void> _waitForPdf(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    if (find.byKey(const Key('pdf-page-view')).evaluate().isNotEmpty ||
        find.byKey(const ValueKey('reader-error')).evaluate().isNotEmpty) {
      break;
    }
  }
  await tester.pumpAndSettle();
}

void main() {
  late AppDatabase db;
  late LibraryRepository repository;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    repository = LibraryRepository(db);
  });

  tearDownAll(() => db.close());

  testWidgets(
    'opening a PDF book shows pages and toolbar opens by center tap',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ReaderTheme.light,
          home: ReaderPage(book: _pdfBook(), repository: repository),
        ),
      );
      await _waitForPdf(tester);

      expect(find.byKey(const Key('pdf-page-view')), findsOneWidget);
      expect(find.byKey(const Key('pdf-page-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-toolbar-bottom')), findsNothing);
      expect(find.byKey(const ValueKey('reader-placeholder')), findsNothing);

      final center = tester.getCenter(find.byKey(const Key('reader-page')));
      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('reader-toolbar-bottom')),
        findsOneWidget,
      );

      await tester.tapAt(center);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('reader-toolbar-bottom')), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      // Flush drift's zero-duration stream-query cleanup timer scheduled when
      // ReaderPage disposes its bookmark watcher.
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  testWidgets(
    'missing or unreadable PDFs explain themselves without crashing',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ReaderTheme.light,
          home: ReaderPage(
            book: _pdfBook(path: '../samples/不存在.pdf'),
            repository: repository,
          ),
        ),
      );
      await _waitForPdf(tester);

      expect(find.byKey(const ValueKey('reader-error')), findsOneWidget);
      expect(find.text('找不到这本书的文件'), findsOneWidget);
      expect(find.byKey(const Key('pdf-page-view')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );
}
