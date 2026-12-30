import 'dart:io';
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/services/import_service.dart';

void main() {
  late Directory tempRoot;
  late Directory sourceDir;
  late Directory documentsDir;
  late AppDatabase db;
  late LibraryRepository repository;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('reader_t1_1_');
    sourceDir = Directory(p.join(tempRoot.path, 'picked'))..createSync();
    documentsDir = Directory(p.join(tempRoot.path, 'documents'))..createSync();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    repository = LibraryRepository(db);
  });

  tearDown(() async {
    await db.close();
    if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
  });

  PickedBook writePicked(String name, List<int> bytes) {
    final file = File(p.join(sourceDir.path, name));
    file.writeAsBytesSync(bytes, flush: true);
    return PickedBook(path: file.path, name: name);
  }

  ImportService service({Future<List<PickedBook>> Function()? picker}) {
    return ImportService(
      database: db,
      repository: repository,
      documentsDirectory: () async => documentsDir,
      pickBooks: picker,
    );
  }

  test('导入 TXT/EPUB/PDF：复制到私有目录、哈希一致并写库', () async {
    final picked = [
      writePicked('小王子.txt', utf8.encode('hello 小王子')),
      writePicked('book.EPUB', [1, 2, 3, 4, 5]),
      writePicked('paper.pdf', [9, 9, 9]),
    ];
    final result = await service().importPicked(picked);

    expect(result.failures, isEmpty);
    expect(result.duplicates, isEmpty);
    expect(result.imported, hasLength(3));
    expect(result.imported.map((b) => b.format).toSet(), {
      BookFormat.txt,
      BookFormat.epub,
      BookFormat.pdf,
    });
    for (final book in result.imported) {
      final copy = File(book.filePath);
      expect(copy.existsSync(), isTrue);
      expect(p.dirname(book.filePath), p.join(documentsDir.path, 'books'));
      expect(p.basename(book.filePath), '${book.fileHash}.${book.format.name}');
      expect(await copy.length(), book.fileSize);
      expect(
        crypto.sha256.convert(await copy.readAsBytes()).toString(),
        book.fileHash,
      );
      expect(book.title, isNot(endsWith('.txt')));
      expect(book.author, isNull);
      expect(book.lastOpenedAt, isNull);
    }
    // 原文件保留且未改动。
    expect(utf8.decode(File(picked[0].path).readAsBytesSync()), 'hello 小王子');
    expect(await repository.watchBooks().first, hasLength(3));
    expect(
      await File(result.imported[0].filePath).length(),
      File(picked[0].path).lengthSync(),
    );
  });

  test('相同内容只入库一次：第二次及同批重复均为 duplicate', () async {
    final first = writePicked('副本一.txt', 'same content'.codeUnits);
    final second = writePicked('副本二.txt', 'same content'.codeUnits);
    final importer = service();

    final result = await importer.importPicked([first, second]);
    expect(result.imported, hasLength(1));
    expect(result.duplicates, hasLength(1));
    expect(result.duplicates.single.id, result.imported.single.id);
    expect(await repository.watchBooks().first, hasLength(1));
    final files = Directory(p.join(documentsDir.path, 'books')).listSync();
    expect(files, hasLength(1));

    final again = await importer.importPicked([first]);
    expect(again.imported, isEmpty);
    expect(again.duplicates, hasLength(1));
    expect(await repository.watchBooks().first, hasLength(1));
  });

  test('不支持格式、缺失路径逐项失败且不影响其余文件', () async {
    final good = writePicked('正常.txt', [1, 2, 3]);
    final unsupported = writePicked('说明.md', [4, 5]);
    final missing = PickedBook(
      path: p.join(sourceDir.path, '不存在.epub'),
      name: '不存在.epub',
    );
    final result = await service().importPicked([good, unsupported, missing]);

    expect(result.imported, hasLength(1));
    expect(result.failures, hasLength(2));
    expect(result.failures.map((f) => f.name), ['说明.md', '不存在.epub']);
    expect(result.failures.map((f) => f.reason), [
      '仅支持 EPUB、PDF、TXT',
      '无法读取文件',
    ]);
  });

  test('写入失败不留未入库副本，并返回友好错误', () async {
    final picked = writePicked('good.txt', [1, 2, 3]);
    final importer = ImportService(
      database: db,
      repository: repository,
      documentsDirectory: () async =>
          throw const FileSystemException('simulated full disk'),
    );
    final result = await importer.importPicked([picked]);

    expect(result.imported, isEmpty);
    expect(result.failures.single.reason, '文件读写失败');
    expect(await repository.watchBooks().first, isEmpty);
  });

  test('取消选择返回 null 且不写库', () async {
    final result = await service(picker: () async => []).pickAndImport();
    expect(result, isNull);
    expect(await repository.watchBooks().first, isEmpty);
  });

  test('通过注入选择器走通 pickAndImport 同一路径', () async {
    final picked = writePicked('选择器来源.epub', [7, 8, 9]);
    final result = await service(picker: () async => [picked]).pickAndImport();

    expect(result, isNotNull);
    expect(result!.imported.single.title, '选择器来源');
    expect(result.imported.single.format, BookFormat.epub);
  });
}
