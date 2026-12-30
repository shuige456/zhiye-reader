import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/app.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/services/import_service.dart';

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
    tempDir = Directory.systemTemp.createTempSync('reader_empty_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  ImportService cancelPicker() => ImportService(
    database: db,
    documentsDirectory: () async => tempDir,
    pickBooks: () async => [],
  );

  testWidgets('首次进入空书架：只有一句提示和一个导入按钮，无弹窗与运营内容', (tester) async {
    await tester.pumpWidget(
      ReaderApp(database: db, importService: cancelPicker()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('shelf-page')), findsOneWidget);
    expect(find.byKey(const ValueKey('shelf-empty')), findsOneWidget);
    expect(find.text('书架还是空的'), findsOneWidget);
    expect(find.text('从手机里选一本 EPUB、PDF 或 TXT'), findsNothing);

    // 空态只保留一个导入动作；设置入口在空态不出现，避免出现第二个操作。
    expect(find.byKey(const ValueKey('shelf-import')), findsOneWidget);
    expect(find.text('导入文件'), findsOneWidget);
    expect(find.byKey(const ValueKey('shelf-settings')), findsNothing);
    expect(find.text('设置'), findsNothing);
    expect(
      find.byWidgetPredicate((widget) => widget is ButtonStyleButton),
      findsOneWidget,
    );
    final importButton = tester.widget<FilledButton>(
      find.byKey(const ValueKey('shelf-import')),
    );
    expect(importButton.onPressed, isNotNull);
    expect(
      tester.getSize(find.byKey(const ValueKey('shelf-import'))).height,
      greaterThanOrEqualTo(48),
    );

    // A5：首次打开不自动弹出任何对话框、权限引导、评分或推荐。
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    for (final forbidden in [
      '推荐',
      '评分',
      '登录',
      '注册',
      '热门',
      '排行榜',
      '继续阅读',
      '最近阅读',
    ]) {
      expect(find.textContaining(forbidden), findsNothing, reason: forbidden);
    }

    // 取消系统选择器后仍保持干净空态，不写库、不出提示。
    await tester.tap(find.byKey(const ValueKey('shelf-import')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('shelf-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey('shelf-import')), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('有书后空态提示消失，保留导入与设置两个入口', (tester) async {
    await LibraryRepository(db).addImportedBook(
      BooksCompanion.insert(
        id: 'first-book',
        title: '第一本书',
        format: BookFormat.txt,
        filePath: '../samples/纸页上的星光.txt',
        fileHash: 'first-book-hash',
        fileSize: 1024,
        addedAt: DateTime.utc(2026, 12, 30),
      ),
    );
    await tester.pumpWidget(
      ReaderApp(database: db, importService: cancelPicker()),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('shelf-empty')), findsNothing);
    expect(find.text('书架还是空的'), findsNothing);
    expect(find.byKey(const ValueKey('book-first-book')), findsOneWidget);
    expect(find.byKey(const ValueKey('shelf-import')), findsOneWidget);
    expect(find.byKey(const ValueKey('shelf-settings')), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
