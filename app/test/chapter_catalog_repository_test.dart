import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/chapter_catalog_repository.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/document.dart';

DocumentChapterInfo _info(
  int index,
  String id, {
  String? title,
  int? charCount,
}) => DocumentChapterInfo(
  index: index,
  id: id,
  title: title ?? '第 $index 章',
  charCount: charCount,
);

Future<void> _insertBook(AppDatabase db, String id, {String? hash}) async {
  await db
      .into(db.books)
      .insert(
        BooksCompanion.insert(
          id: id,
          title: '书 $id',
          author: const Value('测试作者'),
          format: BookFormat.epub,
          filePath: '/books/$id.epub',
          fileHash: hash ?? 'hash-$id',
          fileSize: 2048,
          addedAt: DateTime.utc(2026, 12, 30, 8),
        ),
      );
}

Future<void> _insertBookmark(
  AppDatabase db, {
  required String id,
  required String bookId,
  required String chapterId,
  int paragraphIndex = 0,
  int charOffset = 0,
}) async {
  await db
      .into(db.bookmarks)
      .insert(
        BookmarksCompanion.insert(
          id: id,
          bookId: bookId,
          chapterId: chapterId,
          paragraphIndex: paragraphIndex,
          charOffset: charOffset,
          excerpt: '摘录 $id',
          createdAt: DateTime.utc(2026, 12, 30, 9),
        ),
      );
}

Future<void> _insertHighlight(
  AppDatabase db, {
  required String id,
  required String bookId,
  required String chapterId,
}) async {
  await db
      .into(db.highlights)
      .insert(
        HighlightsCompanion.insert(
          id: id,
          bookId: bookId,
          chapterId: chapterId,
          startParagraph: 0,
          startOffset: 0,
          endParagraph: 0,
          endOffset: 2,
          excerpt: '摘录 $id',
          style: HighlightStyle.highlight,
          createdAt: DateTime.utc(2026, 12, 30, 9),
        ),
      );
}

Future<void> _insertPosition(
  AppDatabase db, {
  required String bookId,
  required String chapterId,
}) async {
  await db
      .into(db.positions)
      .insert(
        PositionsCompanion.insert(
          bookId: bookId,
          chapterId: chapterId,
          paragraphIndex: 0,
          charOffset: 0,
          updatedAt: DateTime.utc(2026, 12, 30, 9),
        ),
      );
}

Future<List<Chapter>> _chapters(AppDatabase db, String bookId) =>
    LibraryRepository(db).chaptersOf(bookId);

/// SQLite's connection-wide count of rows inserted, updated or deleted.
Future<int> _totalChanges(AppDatabase db) async {
  final row = await db
      .customSelect('SELECT total_changes() AS changes')
      .getSingle();
  return row.read<int>('changes');
}

/// Physical rowids prove rows were updated in place instead of recreated.
Future<Map<String, int>> _rowIds(AppDatabase db) async {
  final rows = await db
      .customSelect('SELECT rowid AS rid, id FROM chapter')
      .get();
  return {for (final row in rows) row.read<String>('id'): row.read<int>('rid')};
}

Future<void> _expectNoForeignKeyViolations(AppDatabase db) async {
  final violations = await db.customSelect('PRAGMA foreign_key_check').get();
  expect(violations, isEmpty);
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('effectiveChapterId', () {
    test('keeps ids up to 64 code units and rejects empty ids', () {
      expect(effectiveChapterId('page-1'), 'page-1');
      expect(effectiveChapterId('chapter-a'), 'chapter-a');
      final exactly64 = 'a' * 64;
      expect(effectiveChapterId(exactly64), exactly64);
      expect(ChapterCatalogRepository.effectiveChapterId(exactly64), exactly64);
      expect(() => effectiveChapterId(''), throwsArgumentError);
      expect(
        () => ChapterCatalogRepository.effectiveChapterId(''),
        throwsArgumentError,
      );
    });

    test('hashes oversized ids deterministically to 64 hex characters', () {
      // EPUB parser ids are `<64-char SHA-256 book id>-000` (68 characters).
      final epubId = '${'b' * 64}-000';
      expect(epubId.length, 68);
      final first = effectiveChapterId(epubId);
      final expected = sha256.convert(utf8.encode(epubId)).toString();
      expect(first, expected);
      expect(first.length, 64);
      expect(first, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(first, effectiveChapterId(epubId));
      expect(first, isNot(epubId.substring(0, 64)));
      expect(first, isNot(epubId.substring(4)));
      final other = effectiveChapterId('${'b' * 64}-001');
      expect(other, isNot(first));
      expect(other.length, 64);
      // 33 emoji are 66 UTF-16 code units even though they are 33 runes.
      final longEmoji = '😀' * 33;
      expect(longEmoji.length, 66);
      expect(effectiveChapterId(longEmoji).length, 64);
    });
  });

  group('ChapterCatalogRepository', () {
    late AppDatabase db;
    late ChapterCatalogRepository repository;
    const bookId = 'book-1';

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = ChapterCatalogRepository(db);
      await _insertBook(db, bookId);
    });

    tearDown(() => db.close());

    test(
      'inserts missing rows with normalized metadata and repeats as no-op',
      () async {
        final longId = '${'c' * 64}-002';
        final source = [
          _info(0, 'chapter-a', title: '第一章', charCount: 120),
          _info(1, longId, title: '   ', charCount: null),
          _info(2, 'chapter-c', title: ' 第三章 ', charCount: 0),
        ];
        await repository.ensureFromSource(bookId, source);

        var rows = await _chapters(db, bookId);
        expect(rows.map((row) => row.id), [
          'chapter-a',
          effectiveChapterId(longId),
          'chapter-c',
        ]);
        expect(rows.map((row) => row.bookId), everyElement(bookId));
        expect(rows.map((row) => row.chapterIndex), [0, 1, 2]);
        expect(rows.map((row) => row.content), everyElement(''));
        expect(rows[0].title, '第一章');
        expect(rows[0].charCount, 120);
        expect(rows[1].id.length, 64);
        expect(rows[1].title, '未命名章节');
        expect(rows[1].charCount, 0);
        expect(rows[2].title, '第三章');
        expect(rows[2].charCount, 0);
        await _expectNoForeignKeyViolations(db);

        final beforeRowIds = await _rowIds(db);
        final beforeChanges = await _totalChanges(db);
        await repository.ensureFromSource(bookId, source);
        expect(
          await _totalChanges(db),
          beforeChanges,
          reason: 'an unchanged repeat ensure must perform reads only',
        );
        expect(await _rowIds(db), beforeRowIds);
        rows = await _chapters(db, bookId);
        expect(rows, hasLength(3));
        expect(rows.map((row) => row.id), [
          'chapter-a',
          effectiveChapterId(longId),
          'chapter-c',
        ]);
      },
    );

    test(
      'updates metadata in place without touching content or foreign keys',
      () async {
        final source = [
          _info(0, 'chapter-a', title: '第一章', charCount: 120),
          _info(1, 'chapter-b', title: '第二章', charCount: 240),
          _info(2, 'chapter-c', title: '第三章', charCount: 360),
        ];
        await repository.ensureFromSource(bookId, source);
        await (db.update(db.chapters)..where((t) => t.id.equals('chapter-a')))
            .write(const ChaptersCompanion(content: Value('第一段正文。')));
        final beforeRowIds = await _rowIds(db);
        await _insertBookmark(
          db,
          id: 'bm-a',
          bookId: bookId,
          chapterId: 'chapter-a',
          paragraphIndex: 1,
          charOffset: 2,
        );
        await _insertHighlight(
          db,
          id: 'hl-a',
          bookId: bookId,
          chapterId: 'chapter-a',
        );
        await _insertPosition(db, bookId: bookId, chapterId: 'chapter-a');

        await repository.ensureFromSource(bookId, [
          _info(0, 'chapter-a', title: '第一章 改名', charCount: null),
          _info(1, 'chapter-b', title: '第二章 新名', charCount: 999),
          _info(2, 'chapter-c', title: '第三章', charCount: 360),
        ]);

        final rows = await _chapters(db, bookId);
        expect(rows, hasLength(3));
        final a = rows.singleWhere((row) => row.id == 'chapter-a');
        final b = rows.singleWhere((row) => row.id == 'chapter-b');
        final c = rows.singleWhere((row) => row.id == 'chapter-c');
        expect(a.title, '第一章 改名');
        expect(
          a.charCount,
          120,
          reason: 'a null source charCount must keep the stored count',
        );
        expect(a.content, '第一段正文。');
        expect(b.title, '第二章 新名');
        expect(b.charCount, 999);
        expect(c.title, '第三章');
        expect(c.charCount, 360);
        expect(await _rowIds(db), beforeRowIds);

        final bookmarks = await db.select(db.bookmarks).get();
        final highlights = await db.select(db.highlights).get();
        final positions = await db.select(db.positions).get();
        expect(bookmarks.single.chapterId, 'chapter-a');
        expect(highlights.single.chapterId, 'chapter-a');
        expect(positions.single.chapterId, 'chapter-a');
        await _expectNoForeignKeyViolations(db);

        // The updated chapter still accepts fresh foreign-key rows.
        await _insertBookmark(
          db,
          id: 'bm-a2',
          bookId: bookId,
          chapterId: 'chapter-a',
          paragraphIndex: 2,
        );
        expect(await db.select(db.bookmarks).get(), hasLength(2));
      },
    );

    test(
      'reorders existing rows in place without deleting referenced chapters',
      () async {
        await repository.ensureFromSource(bookId, [
          _info(0, 'chapter-a', title: '甲', charCount: 10),
          _info(1, 'chapter-b', title: '乙', charCount: 20),
          _info(2, 'chapter-c', title: '丙', charCount: 30),
          _info(3, 'chapter-d', title: '丁', charCount: 40),
        ]);
        await _insertBookmark(
          db,
          id: 'bm-a',
          bookId: bookId,
          chapterId: 'chapter-a',
        );
        await _insertHighlight(
          db,
          id: 'hl-b',
          bookId: bookId,
          chapterId: 'chapter-b',
        );
        await _insertPosition(db, bookId: bookId, chapterId: 'chapter-c');
        final beforeRowIds = await _rowIds(db);
        final beforeChanges = await _totalChanges(db);

        // Every row moves to an index previously owned by another mover.
        await repository.ensureFromSource(bookId, [
          _info(0, 'chapter-c', title: '丙 新', charCount: 31),
          _info(1, 'chapter-a', title: '甲 新', charCount: 11),
          _info(2, 'chapter-d', title: '丁 新', charCount: 41),
          _info(3, 'chapter-b', title: '乙 新', charCount: 21),
        ]);

        final rows = await _chapters(db, bookId);
        expect(rows.map((row) => row.id), [
          'chapter-c',
          'chapter-a',
          'chapter-d',
          'chapter-b',
        ]);
        expect(rows.map((row) => row.chapterIndex), [0, 1, 2, 3]);
        expect(rows.map((row) => row.title), ['丙 新', '甲 新', '丁 新', '乙 新']);
        expect(rows.map((row) => row.charCount), [31, 11, 41, 21]);
        expect(await _rowIds(db), beforeRowIds);
        expect(await _totalChanges(db), greaterThan(beforeChanges));
        expect(
          (await db.select(db.bookmarks).getSingle()).chapterId,
          'chapter-a',
        );
        expect(
          (await db.select(db.highlights).getSingle()).chapterId,
          'chapter-b',
        );
        expect(
          (await db.select(db.positions).getSingle()).chapterId,
          'chapter-c',
        );
        await _expectNoForeignKeyViolations(db);

        // Adjacent swap that also introduces a new chapter and a new index.
        await repository.ensureFromSource(bookId, [
          _info(0, 'chapter-c', title: '丙 新', charCount: 31),
          _info(1, 'chapter-new', title: '新章', charCount: 5),
          _info(2, 'chapter-a', title: '甲 新', charCount: 11),
          _info(3, 'chapter-d', title: '丁 新', charCount: 41),
          _info(4, 'chapter-b', title: '乙 新', charCount: 21),
        ]);
        final afterInsert = await _chapters(db, bookId);
        expect(afterInsert.map((row) => row.id), [
          'chapter-c',
          'chapter-new',
          'chapter-a',
          'chapter-d',
          'chapter-b',
        ]);
        expect(afterInsert.map((row) => row.chapterIndex), [0, 1, 2, 3, 4]);
        expect(
          await _rowIds(db),
          containsPair('chapter-a', beforeRowIds['chapter-a']!),
        );
        expect(
          await _rowIds(db),
          containsPair('chapter-b', beforeRowIds['chapter-b']!),
        );
        await _expectNoForeignKeyViolations(db);
      },
    );

    test('retains referenced chapters dropped from the source and parks them when an index is reused', () async {
      await repository.ensureFromSource(bookId, [
        _info(0, 'chapter-a', title: '甲', charCount: 10),
        _info(1, 'chapter-b', title: '乙', charCount: 20),
      ]);
      await (db.update(db.chapters)..where((t) => t.id.equals('chapter-b')))
          .write(const ChaptersCompanion(content: Value('乙的正文')));
      await _insertBookmark(
        db,
        id: 'bm-b',
        bookId: bookId,
        chapterId: 'chapter-b',
      );
      await _insertHighlight(
        db,
        id: 'hl-b',
        bookId: bookId,
        chapterId: 'chapter-b',
      );
      final beforeRowIds = await _rowIds(db);

      final nextSource = [
        _info(0, 'chapter-a', title: '甲', charCount: 10),
        _info(1, 'chapter-new', title: '新第二章', charCount: 77),
      ];
      await repository.ensureFromSource(bookId, nextSource);

      final rows = await _chapters(db, bookId);
      expect(rows.map((row) => row.id), [
        'chapter-a',
        'chapter-new',
        'chapter-b',
      ]);
      expect(rows.map((row) => row.chapterIndex), [0, 1, 2]);
      final stale = rows.singleWhere((row) => row.id == 'chapter-b');
      expect(stale.title, '乙');
      expect(stale.charCount, 20);
      expect(stale.content, '乙的正文');
      expect((await _rowIds(db))['chapter-b'], beforeRowIds['chapter-b']);
      expect(
        (await db.select(db.bookmarks).getSingle()).chapterId,
        'chapter-b',
      );
      expect(
        (await db.select(db.highlights).getSingle()).chapterId,
        'chapter-b',
      );
      await _expectNoForeignKeyViolations(db);

      final beforeChanges = await _totalChanges(db);
      await repository.ensureFromSource(bookId, nextSource);
      expect(await _totalChanges(db), beforeChanges);
      expect((await _chapters(db, bookId)).map((row) => row.id), [
        'chapter-a',
        'chapter-new',
        'chapter-b',
      ]);
    });

    test(
      'parks a stale occupant so an existing chapter can move into its index',
      () async {
        await repository.ensureFromSource(bookId, [
          _info(0, 'chapter-x', title: 'X', charCount: 1),
          _info(1, 'chapter-y', title: 'Y', charCount: 2),
          _info(2, 'chapter-z', title: 'Z', charCount: 3),
        ]);
        await _insertBookmark(
          db,
          id: 'bm-x',
          bookId: bookId,
          chapterId: 'chapter-x',
        );
        final beforeRowIds = await _rowIds(db);

        // x disappears; z moves from index 2 into x's old index 0.
        await repository.ensureFromSource(bookId, [
          _info(0, 'chapter-z', title: 'Z 新', charCount: 3),
          _info(1, 'chapter-y', title: 'Y', charCount: 2),
        ]);

        final rows = await _chapters(db, bookId);
        expect(rows.map((row) => row.id), [
          'chapter-z',
          'chapter-y',
          'chapter-x',
        ]);
        expect(rows.map((row) => row.chapterIndex), [0, 1, 3]);
        expect(rows.first.title, 'Z 新');
        expect(rows.last.title, 'X');
        expect(rows.last.chapterIndex, 3);
        expect((await _rowIds(db))['chapter-x'], beforeRowIds['chapter-x']);
        expect(
          (await db.select(db.bookmarks).getSingle()).chapterId,
          'chapter-x',
        );
        await _expectNoForeignKeyViolations(db);
      },
    );

    test('leaves the catalog untouched for an empty source and keeps stale rows on shrink', () async {
      await repository.ensureFromSource(bookId, [
        _info(0, 'chapter-a', charCount: 1),
        _info(1, 'chapter-b', charCount: 2),
      ]);
      await _insertBookmark(
        db,
        id: 'bm-b',
        bookId: bookId,
        chapterId: 'chapter-b',
      );
      final beforeChanges = await _totalChanges(db);
      await repository.ensureFromSource(bookId, const []);
      expect(await _totalChanges(db), beforeChanges);

      await repository.ensureFromSource(bookId, [
        _info(0, 'chapter-a', charCount: 1),
      ]);
      final rows = await _chapters(db, bookId);
      expect(rows.map((row) => row.id), ['chapter-a', 'chapter-b']);
      expect(rows.map((row) => row.chapterIndex), [0, 1]);
      expect(
        (await db.select(db.bookmarks).getSingle()).chapterId,
        'chapter-b',
      );
      await _expectNoForeignKeyViolations(db);
    });

    test('ensures a 5000-page catalog quickly in batches and repeats as read-only', () async {
      final pages = List<DocumentChapterInfo>.generate(
        5000,
        (i) =>
            _info(i, 'page-${i + 1}', title: '第 ${i + 1} 页', charCount: i * 7),
        growable: false,
      );

      final firstStopwatch = Stopwatch()..start();
      await repository.ensureFromSource(bookId, pages);
      firstStopwatch.stop();
      final firstPass = firstStopwatch.elapsed;
      expect(
        firstPass,
        lessThan(const Duration(seconds: 8)),
        reason: '5000-chapter first ensure took ${firstPass.inMilliseconds} ms',
      );

      final rows = await _chapters(db, bookId);
      expect(rows, hasLength(5000));
      expect(rows.first.id, 'page-1');
      expect(rows.first.chapterIndex, 0);
      expect(rows.first.title, '第 1 页');
      expect(rows.first.charCount, 0);
      expect(rows.last.id, 'page-5000');
      expect(rows.last.chapterIndex, 4999);
      expect(rows.last.title, '第 5000 页');
      expect(rows.last.charCount, 4999 * 7);
      final stats = await db
          .customSelect(
            'SELECT COUNT(*) AS total, COUNT(DISTINCT chapter_index) AS '
            'distinct_indexes, COUNT(DISTINCT id) AS distinct_ids '
            'FROM chapter WHERE book_id = ?',
            variables: [Variable<String>(bookId)],
          )
          .getSingle();
      expect(stats.read<int>('total'), 5000);
      expect(stats.read<int>('distinct_indexes'), 5000);
      expect(stats.read<int>('distinct_ids'), 5000);

      final beforeChanges = await _totalChanges(db);
      final repeatStopwatch = Stopwatch()..start();
      await repository.ensureFromSource(bookId, pages);
      repeatStopwatch.stop();
      expect(
        await _totalChanges(db),
        beforeChanges,
        reason: 'the second pass over the same catalog must perform no writes',
      );
      expect(
        repeatStopwatch.elapsed,
        lessThan(const Duration(seconds: 4)),
        reason:
            '5000-chapter repeat took ${repeatStopwatch.elapsed.inMilliseconds} ms',
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('ensureChapter returns an id usable as a bookmark/highlight foreign key', () async {
      final longId = '${'e' * 64}-009';
      final info = _info(0, longId, title: '长 id 章节', charCount: 42);
      final chapterId = await repository.ensureChapter(bookId, info);
      expect(chapterId, effectiveChapterId(longId));
      expect(chapterId.length, 64);
      expect(await repository.ensureChapter(bookId, info), chapterId);
      final initialRows = await _chapters(db, bookId);
      expect(initialRows, hasLength(1));
      expect(initialRows.single.id, chapterId);
      expect(initialRows.single.charCount, 42);

      await _insertBookmark(
        db,
        id: 'bm-fk',
        bookId: bookId,
        chapterId: chapterId,
        paragraphIndex: 0,
        charOffset: 3,
      );
      await _insertHighlight(
        db,
        id: 'hl-fk',
        bookId: bookId,
        chapterId: chapterId,
      );
      expect((await db.select(db.bookmarks).getSingle()).chapterId, chapterId);
      expect((await db.select(db.highlights).getSingle()).chapterId, chapterId);
      await _expectNoForeignKeyViolations(db);

      // A chapter not seen before is inserted on demand and gets its plain id.
      final extra = await repository.ensureChapter(
        bookId,
        _info(2, 'chapter-extra', title: '补录章节', charCount: 5),
      );
      expect(extra, 'chapter-extra');
      final rows = await _chapters(db, bookId);
      expect(rows.map((row) => row.id), [chapterId, 'chapter-extra']);
      expect(rows.last.chapterIndex, 2);
      expect(rows.last.charCount, 5);

      // The database still enforces the foreign key on chapter_id.
      await expectLater(
        _insertBookmark(
          db,
          id: 'bm-bad',
          bookId: bookId,
          chapterId: 'missing-chapter',
          paragraphIndex: 5,
        ),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        repository.ensureChapter('missing-book', _info(0, 'chapter-x')),
        throwsStateError,
      );
    });

    test('resolves duplicate source indexes and ids, long titles, and invalid rows safely', () async {
      final hugeTitle = 'a${'😀' * 300}';
      await repository.ensureFromSource(bookId, [
        _info(0, 'chapter-dup', title: '先出现', charCount: 1),
        _info(0, 'chapter-winner', title: hugeTitle, charCount: -5),
        _info(1, 'chapter-same-id', title: '第二次', charCount: 7),
        _info(2, 'chapter-same-id', title: '最后一次', charCount: 8),
      ]);
      final rows = await _chapters(db, bookId);
      expect(rows.map((row) => row.id), ['chapter-winner', 'chapter-same-id']);
      expect(rows.map((row) => row.chapterIndex), [0, 2]);
      expect(rows.first.title.length, 511);
      expect(rows.first.title, hugeTitle.substring(0, 511));
      expect(
        rows.first.title.codeUnitAt(rows.first.title.length - 1),
        isNot(inInclusiveRange(0xD800, 0xDBFF)),
        reason: 'truncation must not leave a dangling high surrogate',
      );
      expect(rows.first.charCount, 0);
      expect(rows.last.title, '最后一次');
      expect(rows.last.charCount, 8);

      await expectLater(
        repository.ensureFromSource(bookId, [_info(-1, 'chapter-negative')]),
        throwsArgumentError,
      );
      await expectLater(
        repository.ensureFromSource(bookId, [_info(0, '')]),
        throwsArgumentError,
      );
      await expectLater(
        repository.ensureFromSource('missing-book', [_info(0, 'chapter-x')]),
        throwsStateError,
      );
      expect(await _chapters(db, bookId), hasLength(2));
      await _expectNoForeignKeyViolations(db);
    });

    test('keeps identical source ids isolated between books', () async {
      await _insertBook(db, 'book-2', hash: 'hash-book-2');
      await repository.ensureFromSource(bookId, [
        _info(0, 'page-1', title: 'A 第 1 页', charCount: 11),
        _info(1, 'page-2', title: 'A 第 2 页', charCount: 22),
      ]);
      await _insertBookmark(
        db,
        id: 'bm-a',
        bookId: bookId,
        chapterId: 'page-1',
      );

      final sourceB = [
        _info(0, 'page-1', title: 'B 第 1 页', charCount: 33),
        _info(1, 'page-2', title: 'B 第 2 页', charCount: 44),
      ];
      await repository.ensureFromSource('book-2', sourceB);

      final rowsA = await _chapters(db, bookId);
      expect(rowsA.map((row) => row.id), ['page-1', 'page-2']);
      expect(rowsA.map((row) => row.title), ['A 第 1 页', 'A 第 2 页']);
      final rowsB = await _chapters(db, 'book-2');
      expect(rowsB, hasLength(2));
      expect(rowsB.map((row) => row.bookId), everyElement('book-2'));
      expect(rowsB.map((row) => row.id.length), everyElement(64));
      expect(
        rowsB.map((row) => row.id),
        everyElement(isNot(isIn(['page-1', 'page-2']))),
      );
      expect(rowsB.map((row) => row.title), ['B 第 1 页', 'B 第 2 页']);
      expect(rowsB.map((row) => row.charCount), [33, 44]);
      final expectedScoped = sha256
          .convert(utf8.encode('book-2\u0000page-1'))
          .toString();
      expect(rowsB.first.id, expectedScoped);

      final chapterIdB = await repository.ensureChapter(
        'book-2',
        sourceB.first,
      );
      expect(chapterIdB, expectedScoped);
      await _insertBookmark(
        db,
        id: 'bm-b',
        bookId: 'book-2',
        chapterId: chapterIdB,
        paragraphIndex: 1,
      );
      expect(
        (await db.select(db.bookmarks).get()).map((row) => row.id),
        containsAll(['bm-a', 'bm-b']),
      );
      await _expectNoForeignKeyViolations(db);

      final beforeChanges = await _totalChanges(db);
      await repository.ensureFromSource('book-2', sourceB);
      expect(await _totalChanges(db), beforeChanges);
      expect((await _chapters(db, bookId)).map((row) => row.id), [
        'page-1',
        'page-2',
      ]);
      expect(
        (await _chapters(db, 'book-2')).map((row) => row.id),
        rowsB.map((row) => row.id),
      );

      // Scoped ids stay sticky after the first book and its rows are removed.
      await (db.delete(db.books)..where((t) => t.id.equals(bookId))).go();
      await repository.ensureFromSource('book-2', sourceB);
      final stillB = await _chapters(db, 'book-2');
      expect(stillB.map((row) => row.id), rowsB.map((row) => row.id));
      final remainingBookmarks = await db.select(db.bookmarks).get();
      expect(remainingBookmarks, hasLength(1));
      expect(remainingBookmarks.single.id, 'bm-b');
      expect(remainingBookmarks.single.chapterId, expectedScoped);
      await _expectNoForeignKeyViolations(db);
    });
  });
}
