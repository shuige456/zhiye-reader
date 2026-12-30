import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/bookmark_repository.dart';

const _chaptersA = <({String id, int index, String title})>[
  (id: 'chap-a-0', index: 0, title: '第一章 起程'),
  (id: 'chap-a-1', index: 1, title: '第二章 夜航'),
  (id: 'chap-a-2', index: 2, title: '第三章 归途'),
];

const _chaptersB = <({String id, int index, String title})>[
  (id: 'chap-b-0', index: 0, title: '另一章'),
];

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('BookmarkRepository', () {
    late AppDatabase db;
    late BookmarkRepository repository;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = BookmarkRepository(db);
      await _seedBook(
        db,
        bookId: 'book-a',
        title: '书签测试书',
        fileHash: 'bookmark-hash-a',
        chapters: _chaptersA,
      );
      await _seedBook(
        db,
        bookId: 'book-b',
        title: '另一本书',
        fileHash: 'bookmark-hash-b',
        chapters: _chaptersB,
      );
    });

    tearDown(() => db.close());

    test('add returns joined chapter metadata and listForBook sorts by chapter, paragraph, offset', () async {
      final thirdChapter = await _add(
        repository,
        chapterId: 'chap-a-2',
        chapterIndex: 2,
        chapterTitle: '第三章 归途',
        paragraphIndex: 0,
        charOffset: 0,
        excerpt: '归途摘录',
      );
      final firstChapter = await _add(
        repository,
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 1,
        charOffset: 3,
        excerpt: '第一章第二段',
      );
      final secondChapter = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 1,
        excerpt: '第二章第三段靠前',
      );
      final secondChapterLater = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 5,
        excerpt: '第二章第三段靠后',
      );
      final sameParagraphEarlier = await _add(
        repository,
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 1,
        charOffset: 0,
        excerpt: '第一章第二段靠前',
      );

      // add() 返回的条目已带上 JOIN 自 chapter 表的章节序号与标题。
      expect(firstChapter.bookmark.bookId, 'book-a');
      expect(firstChapter.bookmark.chapterId, 'chap-a-0');
      expect(firstChapter.bookmark.paragraphIndex, 1);
      expect(firstChapter.bookmark.charOffset, 3);
      expect(firstChapter.bookmark.excerpt, '第一章第二段');
      expect(firstChapter.chapterIndex, 0);
      expect(firstChapter.chapterTitle, '第一章 起程');
      expect(firstChapter.bookmark.id, isNotEmpty);
      expect(firstChapter.bookmark.id.length, lessThanOrEqualTo(64));
      // drift 以秒精度存储、按本地时间读回；add() 的返回值与其保持一致。
      expect(firstChapter.bookmark.createdAt.isUtc, isFalse);
      expect(firstChapter.bookmark.createdAt.millisecondsSinceEpoch % 1000, 0);

      final listed = await repository.listForBook('book-a');
      expect(
        listed.map((entry) => entry.bookmark.id).toList(),
        [
          sameParagraphEarlier,
          firstChapter,
          secondChapter,
          secondChapterLater,
          thirdChapter,
        ].map((entry) => entry.bookmark.id).toList(),
      );
      expect(listed.map((entry) => entry.bookmark.id).toSet(), hasLength(5));
      expect(listed.map((entry) => entry.chapterIndex).toList(), [
        0,
        0,
        1,
        1,
        2,
      ]);
      expect(listed.map((entry) => entry.chapterTitle).toList(), [
        '第一章 起程',
        '第一章 起程',
        '第二章 夜航',
        '第二章 夜航',
        '第三章 归途',
      ]);
      expect(listed.map((entry) => entry.bookmark.paragraphIndex).toList(), [
        1,
        1,
        2,
        2,
        0,
      ]);
      expect(listed.map((entry) => entry.bookmark.charOffset).toList(), [
        0,
        3,
        1,
        5,
        0,
      ]);
      expect(listed.map((entry) => entry.bookmark.excerpt).toList(), [
        '第一章第二段靠前',
        '第一章第二段',
        '第二章第三段靠前',
        '第二章第三段靠后',
        '归途摘录',
      ]);

      // 其他书与不存在的书都看不到这本书的书签。
      expect(await repository.listForBook('book-b'), isEmpty);
      expect(await repository.listForBook('missing-book'), isEmpty);
    });

    test('adding the same position twice returns the existing bookmark and keeps one row', () async {
      final first = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 5,
        excerpt: '第一次摘录',
      );
      final again = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 5,
        excerpt: '重复点击时的另一段摘录',
      );

      expect(again.bookmark.id, first.bookmark.id);
      expect(again.bookmark.excerpt, '第一次摘录');
      expect(again.bookmark.createdAt, first.bookmark.createdAt);
      expect(again.chapterIndex, 1);
      expect(again.chapterTitle, '第二章 夜航');

      final rows = await db.select(db.bookmarks).get();
      expect(rows, hasLength(1));
      final listed = await repository.listForBook('book-a');
      expect(listed, hasLength(1));
      // 重新读出的整行（含 createdAt）与 add() 返回的一致。
      expect(listed.single.bookmark, first.bookmark);
      expect(
        (await repository.findAt(
          bookId: 'book-a',
          chapterId: 'chap-a-1',
          paragraphIndex: 2,
          charOffset: 5,
        ))!.bookmark.id,
        first.bookmark.id,
      );

      // 同一段的不同偏移、不同段落都是独立位置，不互相覆盖。
      final otherOffset = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 6,
        excerpt: '同一段下一个字',
      );
      final otherParagraph = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 3,
        charOffset: 0,
        excerpt: '下一段开头',
      );
      expect(otherOffset.bookmark.id, isNot(first.bookmark.id));
      expect(otherParagraph.bookmark.id, isNot(first.bookmark.id));
      expect(await repository.listForBook('book-a'), hasLength(3));
    });

    test('findAt matches only the exact position of one book', () async {
      final target = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 5,
        excerpt: '定位摘录',
      );
      final otherBook = await _add(
        repository,
        bookId: 'book-b',
        chapterId: 'chap-b-0',
        chapterIndex: 0,
        chapterTitle: '另一章',
        paragraphIndex: 2,
        charOffset: 5,
        excerpt: '另一本书同一段落偏移',
      );

      final found = await repository.findAt(
        bookId: 'book-a',
        chapterId: 'chap-a-1',
        paragraphIndex: 2,
        charOffset: 5,
      );
      expect(found, isNotNull);
      expect(found!.bookmark.id, target.bookmark.id);
      expect(found.bookmark.excerpt, '定位摘录');
      expect(found.chapterIndex, 1);
      expect(found.chapterTitle, '第二章 夜航');

      Future<BookmarkEntry?> find({
        String bookId = 'book-a',
        String chapterId = 'chap-a-1',
        int paragraphIndex = 2,
        int charOffset = 5,
      }) {
        return repository.findAt(
          bookId: bookId,
          chapterId: chapterId,
          paragraphIndex: paragraphIndex,
          charOffset: charOffset,
        );
      }

      expect(await find(charOffset: 6), isNull);
      expect(await find(paragraphIndex: 3), isNull);
      expect(await find(chapterId: 'chap-a-2'), isNull);
      // 另一本书的章节 id 即使拼进 book-a 的查询也不命中。
      expect(await find(chapterId: 'chap-b-0'), isNull);
      expect(
        (await find(bookId: 'book-b', chapterId: 'chap-b-0'))!.bookmark.id,
        otherBook.bookmark.id,
      );
    });

    test(
      'remove deletes only the given bookmark and tolerates missing ids',
      () async {
        final keep = await _add(
          repository,
          chapterId: 'chap-a-0',
          chapterIndex: 0,
          chapterTitle: '第一章 起程',
          paragraphIndex: 0,
          charOffset: 1,
          excerpt: '保留',
        );
        final drop = await _add(
          repository,
          chapterId: 'chap-a-1',
          chapterIndex: 1,
          chapterTitle: '第二章 夜航',
          paragraphIndex: 0,
          charOffset: 2,
          excerpt: '删除',
        );

        await repository.remove(drop.bookmark.id);
        final listed = await repository.listForBook('book-a');
        expect(listed.map((entry) => entry.bookmark.id).toList(), [
          keep.bookmark.id,
        ]);
        expect(
          await repository.findAt(
            bookId: 'book-a',
            chapterId: 'chap-a-1',
            paragraphIndex: 0,
            charOffset: 2,
          ),
          isNull,
        );

        // 重复删除同一 id、删除不存在的 id 都是安全的空操作。
        await repository.remove(drop.bookmark.id);
        await repository.remove('bm-does-not-exist');
        expect(await repository.listForBook('book-a'), hasLength(1));

        // 只删书签，不动章节与书籍本身。
        final chapters = await (db.select(
          db.chapters,
        )..where((table) => table.bookId.equals('book-a'))).get();
        expect(chapters, hasLength(3));
        expect(await db.select(db.books).get(), hasLength(2));
      },
    );

    test('watchForBook emits sorted snapshots after add and remove', () async {
      final snapshots = <List<BookmarkEntry>>[];
      final subscription = repository
          .watchForBook('book-a')
          .listen(snapshots.add);
      addTearDown(subscription.cancel);

      await _eventually(() async => snapshots.isNotEmpty);
      expect(snapshots.last, isEmpty);

      final secondChapter = await _add(
        repository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 4,
        charOffset: 2,
        excerpt: '先添加的第二章书签',
      );
      await _eventually(() async => snapshots.last.length == 1);
      expect(snapshots.last.single.bookmark.id, secondChapter.bookmark.id);

      final firstChapter = await _add(
        repository,
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 0,
        charOffset: 7,
        excerpt: '后添加的第一章书签',
      );
      await _eventually(() async => snapshots.last.length == 2);
      expect(snapshots.last.map((entry) => entry.bookmark.id).toList(), [
        firstChapter.bookmark.id,
        secondChapter.bookmark.id,
      ]);
      expect(snapshots.last.map((entry) => entry.chapterIndex).toList(), [
        0,
        1,
      ]);

      // 重复添加不产生新快照内容，也不会出现重复行。
      await _add(
        repository,
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 0,
        charOffset: 7,
        excerpt: '重复点击',
      );
      expect(snapshots.last, hasLength(2));

      await repository.remove(firstChapter.bookmark.id);
      await _eventually(() async => snapshots.last.length == 1);
      expect(snapshots.last.single.bookmark.id, secondChapter.bookmark.id);

      await subscription.cancel();
    });

    test('chapter row is authoritative for index and title; invalid chapters are rejected', () async {
      final entry = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-2',
        chapterIndex: 99,
        chapterTitle: '调用方手里的旧标题',
        paragraphIndex: 0,
        charOffset: 1,
        excerpt: '元数据来自章节表',
      );
      expect(entry.chapterIndex, 2);
      expect(entry.chapterTitle, '第三章 归途');
      final listed = await repository.listForBook('book-a');
      expect(listed.single.chapterIndex, 2);
      expect(listed.single.chapterTitle, '第三章 归途');

      // 章节不存在，或章节属于另一本书：拒绝写入，不留下脏行。
      await expectLater(
        repository.add(
          bookId: 'book-a',
          chapterId: 'chap-b-0',
          chapterIndex: 0,
          chapterTitle: '另一章',
          paragraphIndex: 0,
          charOffset: 0,
          excerpt: '跨书章节',
        ),
        throwsArgumentError,
      );
      await expectLater(
        repository.add(
          bookId: 'book-a',
          chapterId: 'chap-missing',
          chapterIndex: 0,
          chapterTitle: '不存在的章节',
          paragraphIndex: 0,
          charOffset: 0,
          excerpt: '不存在的章节',
        ),
        throwsArgumentError,
      );
      expect(await db.select(db.bookmarks).get(), hasLength(1));
      expect(await repository.listForBook('book-b'), isEmpty);
    });

    test(
      'watchForBook scopes chapters to the book after chapter removal',
      () async {
        final entry = await _add(
          repository,
          chapterId: 'chap-a-1',
          chapterIndex: 1,
          chapterTitle: '第二章 夜航',
          paragraphIndex: 0,
          charOffset: 0,
          excerpt: '级联删除验证',
        );
        expect(entry.bookmark.id, isNotEmpty);

        // 章节被外键级联删除后，其书签随之消失，监听流也刷新为空。
        final snapshots = <List<BookmarkEntry>>[];
        final subscription = repository
            .watchForBook('book-a')
            .listen(snapshots.add);
        addTearDown(subscription.cancel);
        await _eventually(() async => snapshots.isNotEmpty);
        expect(snapshots.last, hasLength(1));

        await (db.delete(
          db.chapters,
        )..where((t) => t.id.equals('chap-a-1'))).go();
        await _eventually(() async => snapshots.last.isEmpty);
        expect(await repository.listForBook('book-a'), isEmpty);
        expect(await db.select(db.bookmarks).get(), isEmpty);
        await subscription.cancel();
      },
    );
  });

  test(
    'bookmarks survive closing and reopening the same database file',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'reader_bookmarks_',
      );
      addTearDown(() {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } on FileSystemException {
          // 清理失败不掩盖测试本身的结果；临时目录由系统回收。
        }
      });
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}bookmarks.sqlite',
      );

      var fileDb = AppDatabase.forTesting(NativeDatabase(file));
      await fileDb.ensureReady();
      var fileRepository = BookmarkRepository(fileDb);
      await _seedBook(
        fileDb,
        bookId: 'book-a',
        title: '重开测试书',
        fileHash: 'bookmark-hash-file',
        chapters: _chaptersA,
      );

      final first = await _add(
        fileRepository,
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 0,
        charOffset: 2,
        excerpt: '第一处书签',
      );
      final second = await _add(
        fileRepository,
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 5,
        excerpt: '第二处书签',
      );
      final third = await _add(
        fileRepository,
        chapterId: 'chap-a-2',
        chapterIndex: 2,
        chapterTitle: '第三章 归途',
        paragraphIndex: 1,
        charOffset: 0,
        excerpt: '第三处书签',
      );
      final beforeClose = [
        first.bookmark.id,
        second.bookmark.id,
        third.bookmark.id,
      ];
      expect(
        (await fileRepository.listForBook('book-a'))
            .map((entry) => entry.bookmark.id)
            .toList(),
        beforeClose,
      );
      await fileDb.close();
      expect(file.existsSync(), isTrue);

      // 第一次重开：三个书签及跳转所需的章节信息、位置、摘录都在。
      fileDb = AppDatabase.forTesting(NativeDatabase(file));
      await fileDb.ensureReady();
      fileRepository = BookmarkRepository(fileDb);
      final reopened = await fileRepository.listForBook('book-a');
      expect(reopened.map((entry) => entry.bookmark.id).toList(), beforeClose);
      expect(reopened.map((entry) => entry.bookmark.excerpt).toList(), [
        '第一处书签',
        '第二处书签',
        '第三处书签',
      ]);
      expect(reopened.map((entry) => entry.chapterIndex).toList(), [0, 1, 2]);
      expect(reopened.map((entry) => entry.chapterTitle).toList(), [
        '第一章 起程',
        '第二章 夜航',
        '第三章 归途',
      ]);
      expect(reopened.map((entry) => entry.bookmark.paragraphIndex).toList(), [
        0,
        2,
        1,
      ]);
      expect(reopened.map((entry) => entry.bookmark.charOffset).toList(), [
        2,
        5,
        0,
      ]);
      expect(reopened[1].bookmark, second.bookmark);
      expect(
        (await fileRepository.findAt(
          bookId: 'book-a',
          chapterId: 'chap-a-1',
          paragraphIndex: 2,
          charOffset: 5,
        ))!.bookmark.id,
        second.bookmark.id,
      );

      // 在重开后的实例上删除一条，再关再开，删除结果同样持久。
      await fileRepository.remove(first.bookmark.id);
      await fileDb.close();

      fileDb = AppDatabase.forTesting(NativeDatabase(file));
      await fileDb.ensureReady();
      fileRepository = BookmarkRepository(fileDb);
      final afterDelete = await fileRepository.listForBook('book-a');
      expect(afterDelete.map((entry) => entry.bookmark.id).toList(), [
        second.bookmark.id,
        third.bookmark.id,
      ]);
      await fileDb.close();
      expect(file.existsSync(), isTrue);
    },
  );
}

Future<void> _seedBook(
  AppDatabase db, {
  required String bookId,
  required String title,
  required String fileHash,
  required List<({String id, int index, String title})> chapters,
}) async {
  await db
      .into(db.books)
      .insert(
        BooksCompanion.insert(
          id: bookId,
          title: title,
          format: BookFormat.txt,
          filePath: '/books/$bookId.txt',
          fileHash: fileHash,
          fileSize: 2048,
          addedAt: DateTime.utc(2026, 12, 30, 10),
        ),
      );
  for (final chapter in chapters) {
    await db
        .into(db.chapters)
        .insert(
          ChaptersCompanion.insert(
            id: chapter.id,
            bookId: bookId,
            chapterIndex: chapter.index,
            title: chapter.title,
            content: '${chapter.title}的正文。',
            charCount: '${chapter.title}的正文。'.length,
          ),
        );
  }
}

Future<BookmarkEntry> _add(
  BookmarkRepository repository, {
  String bookId = 'book-a',
  required String chapterId,
  required int chapterIndex,
  required String chapterTitle,
  required int paragraphIndex,
  required int charOffset,
  required String excerpt,
}) {
  return repository.add(
    bookId: bookId,
    chapterId: chapterId,
    chapterIndex: chapterIndex,
    chapterTitle: chapterTitle,
    paragraphIndex: paragraphIndex,
    charOffset: charOffset,
    excerpt: excerpt,
  );
}

Future<void> _eventually(
  Future<bool> Function() condition, {
  int attempts = 80,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition was not met after $attempts attempts');
}
