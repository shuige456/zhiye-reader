import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/app.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/routes/app_routes.dart';
import 'package:reader_app/services/import_service.dart';
import 'package:reader_app/theme/app_theme.dart';
import 'package:reader_app/theme/reader_palette.dart';

const shelfPage = ValueKey('shelf-page');
const settingsPage = ValueKey('settings-page');
const shelfEmpty = ValueKey('shelf-empty');

void main() {
  late AppDatabase db;
  late Directory tempDir;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
  });

  tearDownAll(() async {
    await db.close();
  });

  setUp(() async {
    await db.delete(db.books).go();
    tempDir = Directory.systemTemp.createTempSync('reader_nav_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ImportService cancelPicker() => ImportService(
    database: db,
    documentsDirectory: () async => tempDir,
    pickBooks: () async => [],
  );

  Future<void> launchApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ReaderApp(database: db, importService: cancelPicker()),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  Future<void> systemBack(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  Future<void> disposeApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  }

  test('纸感、克制、暖中性配色令牌未漂移', () {
    expect(ReaderColors.paper, const Color(0xFFF6F1E8));
    expect(ReaderColors.surface, const Color(0xFFFFFDF8));
    expect(ReaderColors.ink, const Color(0xFF24211C));
    expect(ReaderColors.mutedInk, const Color(0xFF6E665B));
    expect(ReaderColors.accent, const Color(0xFF7A4E2D));
    expect(ReaderColors.divider, const Color(0xFFDDD3C4));
  });

  testWidgets('启动进入空书架，注册书内四个页面，无登录门槛', (tester) async {
    await launchApp(tester);
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.initialRoute, AppRoutes.shelf);
    expect(app.routes!.keys.toSet(), {
      AppRoutes.onboarding,
      AppRoutes.shelf,
      AppRoutes.reader,
      AppRoutes.settings,
    });
    expect(app.routes!.length, 4);
    expect(find.byKey(shelfPage), findsOneWidget);
    expect(find.text('书架'), findsOneWidget);
    expect(find.byKey(shelfEmpty), findsOneWidget);
    expect(find.text('书架还是空的'), findsOneWidget);
    expect(find.text('导入文件'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('设置'), findsNothing);
    expect(find.text('从手机里选一本 EPUB、PDF 或 TXT'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byKey(settingsPage), findsNothing);
    final context = tester.element(find.byKey(shelfPage));
    // The default appearance follows the phone's light/dark mode; on a light
    // platform preference the automatic palette is pure white.
    expect(
      Theme.of(context).scaffoldBackgroundColor,
      ReaderPalettes.pureWhite.background,
    );
    await disposeApp(tester);
  });

  testWidgets('书架往返设置：页内返回与系统返回均回到唯一书架', (tester) async {
    await LibraryRepository(db).addImportedBook(
      BooksCompanion.insert(
        id: 'settings-roundtrip',
        title: '设置往返测试书',
        format: BookFormat.txt,
        filePath: '../samples/纸页上的星光.txt',
        fileHash: 'settings-roundtrip-hash',
        fileSize: 1024,
        addedAt: DateTime.utc(2026, 12, 30),
      ),
    );
    await launchApp(tester);
    await tapText(tester, '设置');
    expect(find.byKey(settingsPage), findsOneWidget);
    expect(find.text('返回'), findsOneWidget);
    await tapText(tester, '返回');
    expect(find.byKey(shelfPage), findsOneWidget);
    expect(find.byKey(settingsPage), findsNothing);
    await tapText(tester, '设置');
    await systemBack(tester);
    expect(find.byKey(shelfPage), findsOneWidget);
    expect(find.byKey(settingsPage), findsNothing);
    expect(find.byKey(shelfPage, skipOffstage: false), findsOneWidget);
    await disposeApp(tester);
  });

  testWidgets('导入按钮：取消选择不报错、不写库，按钮恢复可用', (tester) async {
    await launchApp(tester);
    await tester.tap(find.byKey(const ValueKey('shelf-import')));
    await tester.pumpAndSettle();
    expect(find.byKey(shelfEmpty), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('shelf-import')),
    );
    expect(button.onPressed, isNotNull);
    await disposeApp(tester);
  });

  testWidgets('点击书架中的 PDF 进入阅读页，工具栏可返回书架', (tester) async {
    await LibraryRepository(db).addImportedBook(
      BooksCompanion.insert(
        id: 'pdf-on-shelf',
        title: '纸页测试文档',
        format: BookFormat.pdf,
        filePath: '../samples/纸页测试文档.pdf',
        fileHash: 'pdf-on-shelf-hash',
        fileSize: 5417,
        addedAt: DateTime.utc(2026, 12, 30),
      ),
    );
    await launchApp(tester);
    expect(find.byKey(const ValueKey('book-pdf-on-shelf')), findsOneWidget);
    expect(find.text('纸页测试文档'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('book-pdf-on-shelf')));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      if (find.byKey(const Key('pdf-page-view')).evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('pdf-page-view')), findsOneWidget);
    expect(find.byKey(shelfPage), findsNothing);

    await tester.tapAt(tester.getCenter(find.byKey(const Key('reader-page'))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-toolbar-shelf')));
    await tester.pumpAndSettle();
    expect(find.byKey(shelfPage), findsOneWidget);
    expect(find.byKey(const ValueKey('book-pdf-on-shelf')), findsOneWidget);
    await disposeApp(tester);
  });
}
