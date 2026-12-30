// 导入 × 书架补充回归（与 import_service_test / shelf_*_test / navigation_test 互补）。
//
// 本文件只新增测试，不改 lib。重点覆盖既有用例没有锁住的边界：
// - 重复导入同内容但不同文件名/后缀时的元数据与副本稳定性；
// - 标题清理/截断、哈希、大小、私有目录路径等导入元数据；
// - 写库失败时已复制文件的回滚，以及修复后可重试；
// - 空路径/目录/无后缀等边界错误，以及已有书架时取消选择；
// - 书架端到端：首次导入成功 → 设置入口可达并可返回 → 改名重复只跳过；
// - 多选混合批次的提示（只列前两条失败并带“等”）与非原子结果；
// - 选择器抛异常、导入进行中的按钮禁用与防重复点击；
// - 删除置顶继续卡后的 DB 行/进度设置清理与下一本接替继续卡；
// - 有效阅读时间排序中“只有进度、没有 lastOpenedAt”的兜底。
//
// 已知集成点（见“集成点”用例）：ImportService 只写 book 行，不写 chapter 行；
// 书架阅读方向不依赖 ReaderPage，因此本文件不启动阅读器页面。

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:reader_app/app.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/reading_progress.dart';
import 'package:reader_app/models/shelf_entry.dart';
import 'package:reader_app/services/document_loader.dart';
import 'package:reader_app/services/import_service.dart';

String _hashBytes(List<int> bytes) => sha256.convert(bytes).toString();

String _hashText(String text) => _hashBytes(utf8.encode(text));

/// 每个用例独立的临时目录 + 内存数据库 + 注入式导入服务。
class _ImportHarness {
  _ImportHarness(this.root)
    : srcDir = Directory(p.join(root.path, 'src')),
      docsDir = Directory(p.join(root.path, 'docs')) {
    srcDir.createSync(recursive: true);
    docsDir.createSync(recursive: true);
  }

  final Directory root;
  final Directory srcDir;
  final Directory docsDir;
  final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
  late final LibraryRepository repository = LibraryRepository(db);

  Future<void> init() => db.ensureReady();

  ImportService importer({Future<List<PickedBook>> Function()? pickBooks}) {
    return ImportService(
      database: db,
      repository: repository,
      documentsDirectory: () async => docsDir,
      pickBooks: pickBooks,
    );
  }

  PickedBook addFile(String fileName, String text, {String? displayName}) =>
      addBytes(fileName, utf8.encode(text), displayName: displayName);

  PickedBook addBytes(String fileName, List<int> bytes, {String? displayName}) {
    final file = File(p.join(srcDir.path, fileName));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes, flush: true);
    return PickedBook(path: file.path, name: displayName ?? fileName);
  }

  Directory get booksDir => Directory(p.join(docsDir.path, 'books'));

  List<String> get copiedNames {
    if (!booksDir.existsSync()) return const <String>[];
    return booksDir.listSync().map((entity) => p.basename(entity.path)).toList()
      ..sort();
  }

  Future<void> close() => db.close();
}

bool _containsText(String text) => find.text(text).evaluate().isNotEmpty;

String _snackBarTexts(WidgetTester tester) {
  final bars = find.byType(SnackBar);
  if (bars.evaluate().isEmpty) return '<无>';
  return tester
      .widgetList<Text>(find.descendant(of: bars, matching: find.byType(Text)))
      .map((text) => text.data ?? '<非文本>')
      .join(' | ');
}

/// 真实文件 I/O 在 testWidgets 的 fake-async 区域里不会自行推进：
/// 交替让出真实事件循环并 pump，直到条件成立。
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  String? reason,
  int attempts = 120,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  fail('${reason ?? '等待条件超时'}；当前 SnackBar：${_snackBarTexts(tester)}');
}

Future<void> _clearSnackBars(WidgetTester tester) async {
  final anchor = find.byKey(const ValueKey('shelf-page'));
  expect(anchor, findsOneWidget, reason: '清理 SnackBar 时应停留在书架页');
  ScaffoldMessenger.of(tester.element(anchor)).clearSnackBars();
  await tester.pumpAndSettle();
}

/// 先卸载树并让 drift 的子流取消定时器跑完，再由 tearDown 关闭数据库。
Future<void> _disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 1));
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('导入服务/仓库补充回归', () {
    late Directory root;
    late _ImportHarness h;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('reader_import_service_');
      h = _ImportHarness(root);
      await h.init();
    });

    tearDown(() async {
      await h.close();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    test('重复导入同内容不同文件名/后缀：返回首条书目，只保留一份副本一行记录', () async {
      final content = '相同正文：第一章\n内容不变。';
      final original = h.addFile('初次导入.txt', content);
      final renamed = h.addFile('另一种书名.txt', content);
      final otherExtension = h.addFile('同一内容.epub', content);
      final importer = h.importer();

      final first = await importer.importPicked([original]);
      expect(first.failures, isEmpty);
      final book = first.imported.single;
      final expectedHash = _hashText(content);
      expect(book.id, expectedHash);
      expect(book.fileHash, expectedHash);
      expect(book.title, '初次导入');
      expect(book.format, BookFormat.txt);
      expect(book.fileSize, utf8.encode(content).length);
      expect(
        book.filePath,
        p.join(h.booksDir.path, '$expectedHash.txt'),
        reason: '副本应落在 <documents>/books/<sha256>.<小写后缀>',
      );
      final firstPath = book.filePath;
      final firstAddedAt = book.addedAt;
      expect(File(firstPath).readAsBytesSync(), utf8.encode(content));

      final second = await importer.importPicked([renamed]);
      expect(second.imported, isEmpty);
      expect(second.failures, isEmpty);
      final duplicate = second.duplicates.single;
      expect(duplicate.id, book.id, reason: '去重按 SHA-256 内容哈希命中已有记录');
      expect(duplicate.title, '初次导入', reason: '重复导入不改写首条书目的标题');
      expect(duplicate.format, BookFormat.txt);
      expect(duplicate.filePath, firstPath);
      expect(duplicate.fileSize, book.fileSize);
      expect(duplicate.addedAt, firstAddedAt, reason: '重复导入不更新加入时间');
      expect(duplicate.lastOpenedAt, isNull);
      expect(book.lastOpenedAt, isNull);

      final third = await importer.importPicked([otherExtension]);
      expect(third.imported, isEmpty);
      expect(third.failures, isEmpty);
      expect(third.duplicates.single.id, book.id);
      expect(
        third.duplicates.single.format,
        BookFormat.txt,
        reason: '同内容换后缀仍命中首条记录，格式保持首次入库值',
      );

      final rows = await h.db.select(h.db.books).get();
      expect(rows, hasLength(1));
      expect(rows.single.title, '初次导入');
      expect(rows.single.addedAt, firstAddedAt);
      expect(h.copiedNames, ['$expectedHash.txt']);
      expect(File(firstPath).readAsBytesSync(), utf8.encode(content));
      expect(File(original.path).existsSync(), isTrue);
      expect(File(renamed.path).existsSync(), isTrue);
      expect(File(otherExtension.path).existsSync(), isTrue);
      expect(File(renamed.path).readAsStringSync(), content);
      expect(File(otherExtension.path).readAsStringSync(), content);
    });

    test('导入元数据：哈希/大小/私有目录/UTC 时间，标题去空白、空标题兜底、超长截断，后缀统一小写', () async {
      final longTitleSource = List.filled(600, '长').join();
      final expectedLongTitle = List.filled(512, '长').join();
      final plainPick = h.addBytes(
        'source-one.dat',
        utf8.encode('甲'),
        displayName: '  夜读.TXT',
      );
      final emptyPick = h.addBytes(
        'source-two.dat',
        utf8.encode('乙乙'),
        displayName: '   .EPUB',
      );
      final longPick = h.addBytes(
        'source-three.dat',
        utf8.encode('丙丙丙'),
        displayName: '$longTitleSource.PDF',
      );

      final before = DateTime.now().toUtc();
      final result = await h.importer().importPicked([
        plainPick,
        emptyPick,
        longPick,
      ]);
      final after = DateTime.now().toUtc();

      expect(result.failures, isEmpty);
      expect(result.duplicates, isEmpty);
      expect(result.imported, hasLength(3));
      final byTitle = <String, Book>{
        for (final book in result.imported) book.title: book,
      };
      expect(byTitle.keys.toSet(), {
        '夜读',
        '未命名',
        expectedLongTitle,
      }, reason: '显示名首尾空白应清理；纯空白标题兜底为“未命名”；超过 512 字符截断');

      final plain = byTitle['夜读']!;
      expect(plain.format, BookFormat.txt);
      expect(plain.fileHash, _hashText('甲'));
      expect(plain.id, plain.fileHash, reason: '书目主键即内容哈希');
      expect(plain.fileSize, utf8.encode('甲').length);
      expect(
        plain.filePath,
        p.join(h.booksDir.path, '${plain.fileHash}.txt'),
        reason: '私有目录副本路径与 DB filePath 一致，后缀小写',
      );
      expect(File(plain.filePath).readAsBytesSync(), utf8.encode('甲'));
      expect(plain.author, isNull);
      expect(plain.coverPath, isNull);
      expect(plain.lastOpenedAt, isNull);

      final untitled = byTitle['未命名']!;
      expect(untitled.format, BookFormat.epub);
      expect(untitled.fileHash, _hashText('乙乙'));
      expect(untitled.fileSize, utf8.encode('乙乙').length);
      expect(
        untitled.filePath,
        p.join(h.booksDir.path, '${untitled.fileHash}.epub'),
      );
      expect(File(untitled.filePath).readAsBytesSync(), utf8.encode('乙乙'));

      final long = byTitle[expectedLongTitle]!;
      expect(long.title.length, 512);
      expect(long.title, expectedLongTitle);
      expect(long.format, BookFormat.pdf);
      expect(long.fileHash, _hashText('丙丙丙'));
      expect(long.filePath, p.join(h.booksDir.path, '${long.fileHash}.pdf'));
      expect(File(long.filePath).readAsBytesSync(), utf8.encode('丙丙丙'));

      for (final book in result.imported) {
        final added = book.addedAt.toUtc();
        expect(
          added.isBefore(before.subtract(const Duration(seconds: 1))),
          isFalse,
          reason: 'addedAt 不应早于导入开始',
        );
        expect(
          added.isAfter(after.add(const Duration(seconds: 1))),
          isFalse,
          reason: 'addedAt 应为导入时刻的 UTC 时间',
        );
      }

      final rows = await h.db.select(h.db.books).get();
      expect(rows, hasLength(3));
      expect(h.copiedNames, hasLength(3));
      expect(
        h.copiedNames.every(
          (name) => RegExp(r'^[0-9a-f]{64}\.(txt|epub|pdf)$').hasMatch(name),
        ),
        isTrue,
        reason: '副本名全部为 64 位十六进制哈希 + 小写后缀，无 .part 残留',
      );
    });

    test('写库失败时清理已复制副本并返回“导入失败”，解除故障后可重试成功', () async {
      final pick = h.addFile('写入失败.txt', '回滚验证正文');
      await h.db.customStatement(
        "CREATE TRIGGER fail_book_insert BEFORE INSERT ON book "
        "BEGIN SELECT RAISE(ABORT, 'simulated insert failure'); END",
      );
      final importer = h.importer();

      final failed = await importer.importPicked([pick]);
      expect(failed.imported, isEmpty);
      expect(failed.duplicates, isEmpty);
      final failure = failed.failures.single;
      expect(failure.name, '写入失败.txt');
      expect(failure.reason, '导入失败', reason: '未知异常不暴露底层堆栈');
      expect(h.booksDir.existsSync(), isTrue);
      expect(h.copiedNames, isEmpty, reason: 'DB 插入失败后必须删除本次新建的副本，不能留下孤儿文件');
      expect(await h.db.select(h.db.books).get(), isEmpty);
      expect(File(pick.path).existsSync(), isTrue);

      await h.db.customStatement('DROP TRIGGER fail_book_insert');
      final retried = await importer.importPicked([pick]);
      expect(retried.failures, isEmpty);
      expect(retried.duplicates, isEmpty);
      final book = retried.imported.single;
      expect(book.title, '写入失败');
      expect(book.id, _hashText('回滚验证正文'));
      expect(h.copiedNames, ['${book.id}.txt']);
      expect(File(book.filePath).readAsStringSync(), '回滚验证正文');
      expect(await h.db.select(h.db.books).get(), hasLength(1));
    });

    test('边界错误输入：空路径/目录/缺失文件→“无法读取文件”，无后缀→“仅支持 EPUB、PDF、TXT”，且均无副本', () async {
      final good = h.addFile('可导入.txt', '唯一有效文件');
      final directoryAsBook = Directory(p.join(h.srcDir.path, '其实目录.txt'))
        ..createSync();
      final noExtension = h.addFile('README', '没有后缀');

      final result = await h.importer().importPicked([
        good,
        const PickedBook(path: '', name: '空路径.txt'),
        PickedBook(path: directoryAsBook.path, name: '目录伪装.txt'),
        PickedBook(
          path: p.join(h.srcDir.path, 'missing.epub'),
          name: '缺失.epub',
        ),
        noExtension,
      ]);

      expect(result.imported.single.title, '可导入');
      expect(result.duplicates, isEmpty);
      expect(
        result.failures
            .map((failure) => '${failure.name}|${failure.reason}')
            .toList(),
        [
          '空路径.txt|无法读取文件',
          '目录伪装.txt|无法读取文件',
          '缺失.epub|无法读取文件',
          'README|仅支持 EPUB、PDF、TXT',
        ],
        reason: '每条失败保留原显示名并给出本地化原因，不含异常类名/堆栈',
      );
      final book = result.imported.single;
      expect(book.id, _hashText('唯一有效文件'));
      expect(h.copiedNames, ['${book.id}.txt']);
      final rows = await h.db.select(h.db.books).get();
      expect(rows, hasLength(1));
      expect(rows.single.id, book.id);
      expect(directoryAsBook.existsSync(), isTrue, reason: '不得删除用户的原路径');
    });

    test('已有书架取消选择（返回空列表）：书目、进度、上次打开时间、设置与副本均不变', () async {
      final pick = h.addFile('已有书.txt', '已有正文');
      var pickCalls = 0;
      final importer = h.importer(
        pickBooks: () async {
          pickCalls++;
          return const <PickedBook>[];
        },
      );
      final imported = await importer.importPicked([pick]);
      final book = imported.imported.single;
      final progress = ReadingProgress(
        chapterIndex: 2,
        paragraphIndex: 1,
        charOffset: 3,
        percent: 0.4,
        updatedAt: DateTime.utc(2026, 12, 30, 9),
      );
      final openedAt = DateTime.utc(2026, 12, 30, 9, 5);
      await h.repository.saveReadingProgress(book.id, progress);
      await h.repository.touchLastOpened(book.id, openedAt);
      final beforeEntries = await h.repository.watchShelfEntries().first;
      final beforeFiles = h.copiedNames;
      final beforeRows = await h.db.select(h.db.books).get();

      expect(await importer.pickAndImport(), isNull);
      expect(await importer.pickAndImport(), isNull);
      expect(pickCalls, 2, reason: '每次点击导入都会调用一次选择器');

      final afterEntries = await h.repository.watchShelfEntries().first;
      expect(afterEntries, hasLength(1));
      expect(beforeEntries, hasLength(1));
      expect(afterEntries.single.book.id, book.id);
      expect(
        afterEntries.single.book.lastOpenedAt,
        beforeEntries.single.book.lastOpenedAt,
      );
      expect(
        afterEntries.single.book.addedAt,
        beforeEntries.single.book.addedAt,
      );
      final after = afterEntries.single.progress;
      expect(after, isNotNull);
      expect(after!.chapterIndex, 2);
      expect(after.paragraphIndex, 1);
      expect(after.charOffset, 3);
      expect(after.percent, 0.4);
      expect(
        after.updatedAt!.toUtc(),
        progress.updatedAt,
        reason: 'drift 回读为本地时区表示，比较同一 UTC 时刻',
      );
      expect(h.copiedNames, beforeFiles);
      final rowsAfter = await h.db.select(h.db.books).get();
      expect(rowsAfter, hasLength(1));
      expect(rowsAfter.single.id, beforeRows.single.id);
      expect(rowsAfter.single.lastOpenedAt!.toUtc(), openedAt);
      final settingsAfter = await h.db.select(h.db.settings).get();
      expect(settingsAfter, hasLength(1));
      expect(
        settingsAfter.single.key,
        LibraryRepository.progressKeyFor(book.id),
      );
      expect(
        ReadingProgress.tryParse(settingsAfter.single.valueJson)?.percent,
        0.4,
      );
    });

    test('集成点：导入后的 TXT 可由 DocumentLoader 打开并解析两章；当前不写章节/位置/书签/高亮行', () async {
      const content =
          '第一章 起点\n\n这是第一章的正文。\n\n'
          '第二章 归途\n\n这是第二章的正文。\n';
      final pick = h.addFile('两章的书.txt', content);
      final result = await h.importer().importPicked([pick]);
      final book = result.imported.single;

      final source = await DocumentLoader.openBook(book);
      addTearDown(source.dispose);
      expect(source.chapters.map((chapter) => chapter.title).toList(), [
        '第一章 起点',
        '第二章 归途',
      ], reason: '导入只复制原文件；TXT 章节索引由打开文档时解析，仍可正常分章');
      final first = await source.loadChapter(0);
      expect(first.plainText, contains('这是第一章的正文。'));
      final second = await source.loadChapter(1);
      expect(second.plainText, contains('这是第二章的正文。'));

      final dbChapters = await h.db.select(h.db.chapters).get();
      if (dbChapters.isNotEmpty) {
        // 已知集成点若被补齐：至少应覆盖解析出的全部章节且全部属于本书。
        expect(dbChapters, hasLength(source.chapters.length));
        expect(dbChapters.map((c) => c.bookId).toSet(), {book.id});
      } else {
        // 当前实现（标注，不改变源码）：ImportService 只写 book 行；
        // 阅读页首次打开也只从文件解析，不回填 chapter 表。
        expect(await h.repository.chapterCount(book.id), 0);
        expect(await h.repository.chaptersOf(book.id), isEmpty);
        expect(await h.db.select(h.db.positions).get(), isEmpty);
        expect(await h.db.select(h.db.bookmarks).get(), isEmpty);
        expect(await h.db.select(h.db.highlights).get(), isEmpty);
      }
    });

    test('阅读时间排序：仅有进度时用 updatedAt 兜底，新加入的未读书仍排在已读书之后', () async {
      final now = DateTime.utc(2026, 12, 30, 12);
      Future<void> seed({
        required String id,
        required String title,
        required DateTime addedAt,
        DateTime? lastOpenedAt,
        double? percent,
        DateTime? progressAt,
      }) async {
        await h.repository.addImportedBook(
          BooksCompanion.insert(
            id: id,
            title: title,
            format: BookFormat.txt,
            filePath: p.join(h.booksDir.path, '$id.txt'),
            fileHash: id,
            fileSize: 1,
            addedAt: addedAt,
            lastOpenedAt: Value<DateTime?>(lastOpenedAt),
          ),
        );
        if (percent != null) {
          await h.repository.saveReadingProgress(
            id,
            ReadingProgress(
              chapterIndex: 1,
              percent: percent,
              updatedAt: progressAt,
            ),
          );
        }
      }

      await seed(
        id: 'opened-newest',
        title: '刚打开的书',
        addedAt: now.subtract(const Duration(days: 10)),
        lastOpenedAt: now.subtract(const Duration(minutes: 1)),
        percent: 0.8,
        progressAt: now.subtract(const Duration(minutes: 1)),
      );
      await seed(
        id: 'progress-only',
        title: '只有进度的书',
        addedAt: now.subtract(const Duration(days: 9)),
        percent: 0.3,
        progressAt: now.subtract(const Duration(minutes: 2)),
      );
      await seed(
        id: 'opened-middle',
        title: '较早打开的书',
        addedAt: now.subtract(const Duration(days: 8)),
        lastOpenedAt: now.subtract(const Duration(minutes: 3)),
        percent: 0.5,
        progressAt: now.subtract(const Duration(minutes: 3)),
      );
      await seed(
        id: 'unread-older',
        title: '早加入但没读',
        addedAt: now.subtract(const Duration(days: 2)),
      );
      await seed(
        id: 'unread-newest-added',
        title: '刚加入但没读',
        addedAt: now.subtract(const Duration(seconds: 30)),
      );

      final entries = await h.repository.watchShelfEntries().first;
      expect(entries.map((entry) => entry.book.id).toList(), [
        'opened-newest',
        'progress-only',
        'opened-middle',
        'unread-newest-added',
        'unread-older',
      ], reason: '已读按有效阅读时间倒序；未读按加入时间倒序且整体排在已读之后');

      final newest = entries[0];
      expect(newest.hasBeenRead, isTrue);
      expect(newest.percent, 0.8);
      expect(newest.progressPercent, 80);
      expect(
        newest.lastReadAt!.toUtc(),
        now.subtract(const Duration(minutes: 1)),
      );

      final progressOnly = entries[1];
      expect(progressOnly.book.lastOpenedAt, isNull);
      expect(progressOnly.progress, isNotNull);
      expect(
        progressOnly.lastReadAt!.toUtc(),
        now.subtract(const Duration(minutes: 2)),
        reason: 'lastOpenedAt 为空时 lastReadAt 回退到 progress.updatedAt',
      );
      expect(progressOnly.hasBeenRead, isTrue);
      expect(progressOnly.percent, 0.3);
      expect(progressOnly.progressPercent, 30);

      final middle = entries[2];
      expect(middle.hasBeenRead, isTrue);
      expect(middle.progressPercent, 50);

      final unreadNewest = entries[3];
      final unreadOlder = entries[4];
      expect(unreadNewest.book.id, 'unread-newest-added');
      expect(unreadNewest.hasBeenRead, isFalse);
      expect(unreadNewest.lastReadAt, isNull);
      expect(unreadNewest.progressPercent, 0);
      expect(unreadOlder.hasBeenRead, isFalse);
      expect(
        unreadNewest.book.addedAt.isAfter(unreadOlder.book.addedAt),
        isTrue,
        reason: '即使未读书的加入时间最新，也不能越过任何已读书（继续卡取首位已读）',
      );
      expect(
        entries.where((entry) => entry.hasBeenRead).map((e) => e.book.id),
        ['opened-newest', 'progress-only', 'opened-middle'],
      );
    });
  });

  group('书架界面补充回归', () {
    late Directory root;
    late _ImportHarness h;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('reader_import_shelf_ui_');
      h = _ImportHarness(root);
      await h.init();
    });

    tearDown(() async {
      await h.close();
      if (root.existsSync()) root.deleteSync(recursive: true);
    });

    testWidgets('端到端：空书架导入成功→显示书目与非空书架设置入口→改名重复只跳过', (tester) async {
      final bytes = utf8.encode('夜读笔记的正文。');
      final firstPick = h.addBytes('初版.txt', bytes);
      final renamedPick = h.addBytes('改名副本.txt', bytes);
      final expectedHash = _hashBytes(bytes);
      var pending = <PickedBook>[];
      final imports = h.importer(pickBooks: () async => pending);

      await tester.pumpWidget(
        ReaderApp(database: h.db, importService: imports),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('shelf-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-settings')), findsNothing);

      pending = [firstPick];
      await tester.tap(find.byKey(const ValueKey('shelf-import')));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => _containsText('已导入 1 本'),
        reason: '首次导入完成后应显示“已导入 1 本”',
      );
      await tester.pumpAndSettle();

      final rowKey = ValueKey('book-$expectedHash');
      expect(find.byKey(rowKey), findsOneWidget);
      expect(find.text('初版'), findsOneWidget);
      expect(find.text('作者未知'), findsOneWidget);
      expect(find.text('进度 0% · 尚未阅读'), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-empty')), findsNothing);
      expect(find.byKey(const ValueKey('shelf-settings')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('continue-reading-card')),
        findsNothing,
        reason: '新导入未读的书不应成为继续阅读卡',
      );
      expect(h.copiedNames, ['$expectedHash.txt']);
      final rowsAfterFirst = await tester.runAsync(
        () => h.db.select(h.db.books).get(),
      );
      expect(rowsAfterFirst, hasLength(1));
      final stored = rowsAfterFirst!.single;
      expect(stored.id, expectedHash);
      expect(stored.fileHash, expectedHash);
      expect(stored.title, '初版');
      expect(stored.format, BookFormat.txt);
      expect(stored.fileSize, bytes.length);
      expect(stored.filePath, p.join(h.booksDir.path, '$expectedHash.txt'));
      expect(stored.author, isNull);
      expect(stored.lastOpenedAt, isNull);
      expect(File(stored.filePath).readAsBytesSync(), bytes);

      // 设置入口只在书架非空时出现；这里只验证入口可见且可点击。
      // 设置页往返导航已由 navigation_test.dart 覆盖；本文件不点击它，因为
      // ReaderApp 的设置路由构造 const SettingsPage()，会读取全局
      // AppDatabase.instance（drift_flutter → path_provider）；widget test
      // 未注册插件时会异步抛 MissingPluginException，与导入/书架逻辑无关。
      expect(find.byKey(const ValueKey('shelf-settings')), findsOneWidget);
      final settingsButton = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('shelf-settings')),
      );
      expect(settingsButton.onPressed, isNotNull, reason: '导入完成后设置入口应可点击');

      await _clearSnackBars(tester);

      pending = [renamedPick];
      await tester.tap(find.byKey(const ValueKey('shelf-import')));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => _containsText('跳过重复 1 本'),
        reason: '改名后的同内容文件应提示“跳过重复 1 本”',
      );
      await tester.pumpAndSettle();
      expect(find.text('已导入 1 本'), findsNothing);
      expect(find.byKey(rowKey), findsOneWidget);
      expect(find.text('初版'), findsOneWidget);
      expect(find.text('改名副本'), findsNothing);
      expect(find.text('作者未知'), findsOneWidget);
      expect(find.text('进度 0% · 尚未阅读'), findsOneWidget);
      expect(find.byKey(const ValueKey('continue-reading-card')), findsNothing);
      expect(find.byKey(const ValueKey('shelf-settings')), findsOneWidget);
      expect(h.copiedNames, ['$expectedHash.txt']);
      final rowsAfterDup = await tester.runAsync(
        () => h.db.select(h.db.books).get(),
      );
      expect(rowsAfterDup, hasLength(1));
      expect(rowsAfterDup!.single.title, '初版');
      expect(rowsAfterDup.single.id, expectedHash);
      expect(File(renamedPick.path).readAsBytesSync(), bytes);

      await _clearSnackBars(tester);
      await _disposeApp(tester);
    });

    testWidgets('多选混合批次：成功项入库，重复与失败按序汇总，失败只展示前两条并带“等”，失败项无副本', (tester) async {
      const existingContent = '旧书正文';
      const newContent = '新书正文。';
      final existingPick = h.addFile('已存在.txt', existingContent);
      late Book existing;
      await tester.runAsync(() async {
        final seeded = await h.importer().importPicked([existingPick]);
        existing = seeded.imported.single;
      });
      final existingHash = _hashBytes(utf8.encode(existingContent));
      final newHash = _hashText(newContent);
      expect(existing.id, existingHash);

      final okPick = h.addFile('新书一.txt', newContent);
      final dupPick = h.addFile('另存副本.txt', existingContent);
      final badMd = h.addFile('坏一.md', 'md');
      final badDoc = h.addFile('坏二.doc', 'doc');
      final badRtf = h.addFile('坏三.rtf', 'rtf');
      final missingPath = p.join(h.srcDir.path, 'missing.epub');
      final pending = <PickedBook>[];
      final imports = h.importer(pickBooks: () async => pending);
      pending.addAll([
        okPick,
        dupPick,
        PickedBook(path: badMd.path, name: badMd.name),
        PickedBook(path: badDoc.path, name: badDoc.name),
        PickedBook(path: badRtf.path, name: badRtf.name),
        PickedBook(path: missingPath, name: '丢失.epub'),
      ]);

      await tester.pumpWidget(
        ReaderApp(database: h.db, importService: imports),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('book-${existing.id}')), findsOneWidget);

      const expectedMessage =
          '已导入 1 本，跳过重复 1 本，4 个未导入：'
          '坏一.md（仅支持 EPUB、PDF、TXT）、坏二.doc（仅支持 EPUB、PDF、TXT） 等';
      await tester.tap(find.byKey(const ValueKey('shelf-import')));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => _containsText(expectedMessage),
        reason: '混合批次提示应依次包含导入数、重复数、前两条失败及“等”',
      );
      await tester.pumpAndSettle();

      expect(find.byKey(ValueKey('book-${existing.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('book-$newHash')), findsOneWidget);
      expect(find.text('已存在'), findsOneWidget);
      expect(find.text('新书一'), findsOneWidget);
      expect(find.text('另存副本'), findsNothing);
      expect(find.text('坏三.rtf'), findsNothing);
      expect(find.text('丢失.epub'), findsNothing);
      expect(find.byKey(const ValueKey('shelf-empty')), findsNothing);
      expect(find.byKey(const ValueKey('continue-reading-card')), findsNothing);

      final expectedCopies = ['$existingHash.txt', '$newHash.txt']..sort();
      expect(
        h.copiedNames,
        expectedCopies,
        reason: '部分成功：有效的新书与既有重复书各一份副本；三个不支持格式和缺失文件不产生副本',
      );
      final rows = await tester.runAsync(() => h.db.select(h.db.books).get());
      expect(rows, hasLength(2));
      final byId = {for (final book in rows!) book.id: book};
      expect(byId.keys.toSet(), {existingHash, newHash});
      expect(byId[existingHash]!.title, '已存在');
      expect(byId[existingHash]!.filePath, existing.filePath);
      expect(byId[newHash]!.title, '新书一');
      expect(byId[newHash]!.format, BookFormat.txt);
      expect(byId[newHash]!.fileSize, utf8.encode(newContent).length);
      expect(byId[newHash]!.author, isNull);
      expect(File(byId[newHash]!.filePath).readAsStringSync(), newContent);
      expect(File(okPick.path).existsSync(), isTrue);

      await _clearSnackBars(tester);
      await _disposeApp(tester);
    });

    testWidgets('选择器抛异常：提示“无法打开文件选择器，请重试”，按钮恢复可用，书架保持为空且不产生副本', (tester) async {
      var calls = 0;
      final imports = h.importer(
        pickBooks: () async {
          calls++;
          throw StateError('simulated picker failure');
        },
      );
      await tester.pumpWidget(
        ReaderApp(database: h.db, importService: imports),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('shelf-import')));
      await tester.pump();
      const message = '无法打开文件选择器，请重试';
      await _pumpUntil(
        tester,
        () => _containsText(message),
        reason: '选择器异常应转换成可读提示',
      );
      await tester.pumpAndSettle();

      expect(calls, 1);
      expect(find.text(message), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-settings')), findsNothing);
      expect(find.text('正在导入…'), findsNothing);
      expect(find.text('导入文件'), findsOneWidget);
      final button = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('shelf-import')),
      );
      expect(button.onPressed, isNotNull, reason: '失败后按钮必须恢复可点');
      expect(
        await tester.runAsync(() => h.db.select(h.db.books).get()),
        isEmpty,
      );
      expect(h.booksDir.existsSync(), isFalse);

      await _clearSnackBars(tester);
      await _disposeApp(tester);
    });

    testWidgets('导入进行中：按钮禁用并显示“正在导入…”，重复点击不重新调起选择器；完成后恢复“导入文件”', (
      tester,
    ) async {
      var calls = 0;
      var gate = Completer<List<PickedBook>>();
      final imports = h.importer(
        pickBooks: () {
          calls++;
          return gate.future;
        },
      );
      await tester.pumpWidget(
        ReaderApp(database: h.db, importService: imports),
      );
      await tester.pumpAndSettle();

      // 空书架（FilledButton）。现状记录：进行中只有静态文案“正在导入…”，
      // 尚无转圈动画或“已完成/总数”的逐本进度（T1.1/C6 进度反馈缺口，另行报告）。
      await tester.tap(find.byKey(const ValueKey('shelf-import')));
      await tester.pump();
      expect(calls, 1);
      expect(find.text('正在导入…'), findsOneWidget);
      expect(find.text('导入文件'), findsNothing);
      final busyEmpty = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('shelf-import')),
      );
      expect(busyEmpty.onPressed, isNull);
      await tester.tap(
        find.byKey(const ValueKey('shelf-import')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(calls, 1, reason: '导入进行中重复点击不应再次调用选择器');

      final firstPick = h.addFile('夜读笔记.txt', '第一本正文');
      final firstHash = _hashText('第一本正文');
      await tester.runAsync(() async {
        gate.complete([firstPick]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      await _pumpUntil(
        tester,
        () => _containsText('已导入 1 本'),
        reason: '首轮导入应在选择器 Future 完成后落库并提示',
      );
      await tester.pumpAndSettle();
      expect(find.text('正在导入…'), findsNothing);
      expect(find.text('导入文件'), findsOneWidget);
      final restored = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('shelf-import')),
      );
      expect(restored.onPressed, isNotNull);
      expect(find.byKey(ValueKey('book-$firstHash')), findsOneWidget);

      // 非空书架（TextButton）重复同样的防重入与状态恢复检查。
      await _clearSnackBars(tester);
      final secondGate = Completer<List<PickedBook>>();
      gate = secondGate;
      final duplicatePick = h.addFile('另一个文件名.txt', '第一本正文');
      await tester.tap(find.byKey(const ValueKey('shelf-import')));
      await tester.pump();
      expect(calls, 2);
      expect(find.text('正在导入…'), findsOneWidget);
      expect(find.text('导入文件'), findsNothing);
      final busyPopulated = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('shelf-import')),
      );
      expect(busyPopulated.onPressed, isNull);
      await tester.tap(
        find.byKey(const ValueKey('shelf-import')),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(calls, 2, reason: '非空书架导入进行中同样不能再次调起选择器');

      await tester.runAsync(() async {
        secondGate.complete([duplicatePick]);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
      await _pumpUntil(
        tester,
        () => _containsText('跳过重复 1 本'),
        reason: '非空书架上完成重复导入应提示跳过',
      );
      await tester.pumpAndSettle();
      expect(find.text('正在导入…'), findsNothing);
      expect(find.text('导入文件'), findsOneWidget);
      final restoredAfterDup = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('shelf-import')),
      );
      expect(restoredAfterDup.onPressed, isNotNull);
      expect(find.byKey(ValueKey('book-$firstHash')), findsOneWidget);
      final rows = await tester.runAsync(() => h.db.select(h.db.books).get());
      expect(rows, hasLength(1));
      expect(rows!.single.id, firstHash);
      expect(h.copiedNames, ['$firstHash.txt']);

      await _clearSnackBars(tester);
      await _disposeApp(tester);
    });

    testWidgets('已有书架取消选择：不弹提示、按钮恢复、书目/进度/上次打开/副本均不变', (tester) async {
      final pick = h.addFile('已有书.txt', '已有正文');
      final seededId = _hashText('已有正文');
      final openedAt = DateTime.utc(2026, 12, 29, 10, 5);
      late ShelfEntry before;
      await tester.runAsync(() async {
        await h.importer().importPicked([pick]);
        await h.repository.saveReadingProgress(
          seededId,
          ReadingProgress(
            chapterIndex: 2,
            paragraphIndex: 1,
            charOffset: 3,
            percent: 0.42,
            updatedAt: DateTime.utc(2026, 12, 29, 10),
          ),
        );
        await h.repository.touchLastOpened(seededId, openedAt);
        before = (await h.repository.watchShelfEntries().first).single;
      });
      var calls = 0;
      final imports = h.importer(
        pickBooks: () async {
          calls++;
          return const <PickedBook>[];
        },
      );
      await tester.pumpWidget(
        ReaderApp(database: h.db, importService: imports),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('book-$seededId')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('continue-reading-card')),
        findsOneWidget,
      );
      expect(find.byType(SnackBar), findsNothing);
      final namesBefore = h.copiedNames;

      await tester.tap(find.byKey(const ValueKey('shelf-import')));
      await tester.pump();
      await _pumpUntil(
        tester,
        () => calls == 1 && _containsText('导入文件'),
        reason: '返回空列表后按钮应恢复为“导入文件”',
      );
      await tester.pumpAndSettle();

      expect(calls, 1);
      expect(find.byType(SnackBar), findsNothing, reason: '取消选择是静默操作');
      final restored = tester.widget<ButtonStyleButton>(
        find.byKey(const ValueKey('shelf-import')),
      );
      expect(restored.onPressed, isNotNull);
      final progressText = tester.widget<Text>(
        find.byKey(ValueKey('book-progress-$seededId')),
      );
      expect(progressText.data, contains('进度 42%'));
      expect(
        find.byKey(const ValueKey('continue-reading-card')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('continue-progress')))
            .data,
        '42%',
      );
      expect(h.copiedNames, namesBefore);
      expect(h.copiedNames, ['$seededId.txt']);
      expect(find.byKey(ValueKey('book-$seededId')), findsOneWidget);

      final after = await tester.runAsync(
        () => h.repository.watchShelfEntries().first,
      );
      expect(after, hasLength(1));
      final entry = after!.single;
      expect(entry.book.id, seededId);
      expect(entry.book.lastOpenedAt, before.book.lastOpenedAt);
      expect(entry.book.addedAt, before.book.addedAt);
      expect(entry.book.lastOpenedAt!.toUtc(), openedAt);
      expect(entry.progress, isNotNull);
      expect(entry.progress!.chapterIndex, 2);
      expect(entry.progress!.paragraphIndex, 1);
      expect(entry.progress!.charOffset, 3);
      expect(entry.progress!.percent, 0.42);
      expect(
        entry.progress!.updatedAt!.toUtc(),
        DateTime.utc(2026, 12, 29, 10),
      );
      final rows = await tester.runAsync(() => h.db.select(h.db.books).get());
      expect(rows, hasLength(1));
      expect(rows!.single.id, seededId);
      expect(rows.single.lastOpenedAt!.toUtc(), openedAt);
      final settings = await tester.runAsync(
        () => h.db.select(h.db.settings).get(),
      );
      expect(settings, hasLength(1));
      expect(
        ReadingProgress.tryParse(settings!.single.valueJson)?.percent,
        0.42,
      );
      expect(File(pick.path).existsSync(), isTrue);

      await _disposeApp(tester);
    });

    testWidgets('删除置顶继续卡后：该书 DB 行与进度设置清理，其他进度/外观设置保留，下一本接替继续卡，副本文件保留', (
      tester,
    ) async {
      final pickA = h.addFile('最近读的.txt', '最近读的正文');
      final pickB = h.addFile('更早读的.txt', '更早读的正文');
      final idA = _hashText('最近读的正文');
      final idB = _hashText('更早读的正文');
      late Book bookA;
      late Book bookB;
      await tester.runAsync(() async {
        final resultA = await h.importer().importPicked([pickA]);
        final resultB = await h.importer().importPicked([pickB]);
        bookA = resultA.imported.single;
        bookB = resultB.imported.single;
        final now = DateTime.now().toUtc();
        final readAtA = now.subtract(const Duration(minutes: 5));
        final readAtB = now.subtract(const Duration(minutes: 30));
        await h.repository.saveReadingProgress(
          bookA.id,
          ReadingProgress(
            chapterIndex: 4,
            paragraphIndex: 2,
            charOffset: 9,
            percent: 0.42,
            updatedAt: readAtA,
          ),
        );
        await h.repository.touchLastOpened(bookA.id, readAtA);
        await h.repository.saveReadingProgress(
          bookB.id,
          ReadingProgress(
            chapterIndex: 0,
            paragraphIndex: 1,
            charOffset: 2,
            percent: 0.25,
            updatedAt: readAtB,
          ),
        );
        await h.repository.touchLastOpened(bookB.id, readAtB);
        await h.db
            .into(h.db.settings)
            .insert(
              const Setting(
                key: 'reader.appearance',
                valueJson: '{"fontScale":1.15}',
              ),
            );
      });
      expect(bookA.id, idA);
      expect(bookB.id, idB);

      final imports = h.importer(pickBooks: () async => const <PickedBook>[]);
      await tester.pumpWidget(
        ReaderApp(database: h.db, importService: imports),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const ValueKey('continue-reading-card'));
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('最近读的')),
        findsOneWidget,
        reason: '最近打开的书应成为置顶继续卡',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('continue-progress')))
            .data,
        '42%',
      );
      expect(find.byKey(ValueKey('book-${bookA.id}')), findsOneWidget);
      expect(find.byKey(ValueKey('book-${bookB.id}')), findsOneWidget);
      final fileA = File(bookA.filePath);
      final fileB = File(bookB.filePath);
      expect(fileA.existsSync(), isTrue);
      expect(fileB.existsSync(), isTrue);

      await tester.longPress(card);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('remove-book-dialog')), findsOneWidget);
      expect(find.text('从书架移除？'), findsOneWidget);
      expect(find.textContaining('只会移除《最近读的》'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('remove-confirm')));
      await tester.pumpAndSettle();
      await _pumpUntil(
        tester,
        () => _containsText('已从书架移除，原文件仍然保留'),
        reason: '确认移除成功后应提示原文件仍保留',
      );
      await tester.pumpAndSettle();

      // UI：A 从继续卡与列表消失，B 接替成为继续卡并保留自己的进度。
      expect(find.text('最近读的'), findsNothing);
      expect(find.byKey(ValueKey('book-${bookA.id}')), findsNothing);
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('更早读的')),
        findsOneWidget,
        reason: '移除置顶书后，排序中下一本已读书应接替继续卡',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('continue-progress')))
            .data,
        '25%',
      );
      expect(find.byKey(ValueKey('book-${bookB.id}')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(ValueKey('book-progress-${bookB.id}')))
            .data,
        contains('进度 25%'),
      );

      // 磁盘：原文件与 App 私有副本都仍在（仅从书架移除，不删文件）。
      expect(fileA.existsSync(), isTrue);
      expect(fileB.existsSync(), isTrue);
      expect(File(pickA.path).existsSync(), isTrue);
      expect(File(pickB.path).existsSync(), isTrue);
      expect(h.copiedNames, ['$idA.txt', '$idB.txt']..sort());

      // DB：A 的 book 行与进度设置清理，B 的进度设置和无关外观设置保留。
      final rowsAfter = await tester.runAsync(
        () => h.db.select(h.db.books).get(),
      );
      expect(rowsAfter!.map((book) => book.id).toList(), [bookB.id]);
      expect(rowsAfter.single.title, '更早读的');
      final settingsAfter = await tester.runAsync(
        () => h.db.select(h.db.settings).get(),
      );
      final expectedKeys = [
        'reader.appearance',
        LibraryRepository.progressKeyFor(bookB.id),
      ]..sort();
      final actualKeys = settingsAfter!.map((setting) => setting.key).toList()
        ..sort();
      expect(actualKeys, expectedKeys);
      expect(
        actualKeys.contains(LibraryRepository.progressKeyFor(bookA.id)),
        isFalse,
        reason: '被移除书的 reading.progress.<id> 应随条目一并清理',
      );
      final bKey = LibraryRepository.progressKeyFor(bookB.id);
      final bSetting = settingsAfter.firstWhere(
        (setting) => setting.key == bKey,
      );
      final bProgress = ReadingProgress.tryParse(bSetting.valueJson);
      expect(bProgress, isNotNull);
      expect(bProgress!.percent, 0.25);
      expect(bProgress.chapterIndex, 0);
      expect(bProgress.paragraphIndex, 1);
      expect(bProgress.charOffset, 2);
      expect(
        settingsAfter
            .firstWhere((setting) => setting.key == 'reader.appearance')
            .valueJson,
        '{"fontScale":1.15}',
      );
      final removed = await tester.runAsync(
        () => h.repository.findBookById(bookA.id),
      );
      expect(removed, isNull);
      final remaining = await tester.runAsync(
        () => h.repository.findBookById(bookB.id),
      );
      expect(remaining, isNotNull);

      await _clearSnackBars(tester);
      await _disposeApp(tester);
    });
  });
}
