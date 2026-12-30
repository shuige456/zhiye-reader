import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/highlight_repository.dart';

const _chaptersA = <({String id, int index, String title})>[
  (id: 'chap-a-0', index: 0, title: '第一章 起程'),
  (id: 'chap-a-1', index: 1, title: '第二章 夜航'),
];

const _chaptersB = <({String id, int index, String title})>[
  (id: 'chap-b-0', index: 0, title: '另一章'),
];

HighlightRange _range(int sp, int so, int ep, int eo) => HighlightRange(
  startParagraph: sp,
  startOffset: so,
  endParagraph: ep,
  endOffset: eo,
);

HighlightDraft _draft(
  String chapterId,
  HighlightRange range, {
  String bookId = 'book-a',
  String excerpt = '摘录',
  HighlightStyle style = HighlightStyle.highlight,
}) => HighlightDraft(
  bookId: bookId,
  chapterId: chapterId,
  range: range,
  excerpt: excerpt,
  style: style,
);

Future<void> _eventually(
  Future<bool> Function() condition, {
  int attempts = 100,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition was not met after $attempts attempts');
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

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('HighlightRange', () {
    test('validity, emptiness and cross-paragraph flag', () {
      final ok = _range(0, 2, 0, 5);
      expect(ok.isValid, isTrue);
      expect(ok.isEmpty, isFalse);
      expect(ok.isCrossParagraph, isFalse);

      final touching = _range(0, 5, 0, 5);
      expect(touching.isValid, isTrue);
      expect(touching.isEmpty, isTrue);
      expect(touching.overlaps(ok), isFalse, reason: '空范围不覆盖任何字符');

      final across = _range(0, 5, 1, 2);
      expect(across.isValid, isTrue);
      expect(across.isCrossParagraph, isTrue);
      expect(across.isEmpty, isFalse);

      // 跨段时结束偏移可以小于起始偏移（不同段落各算各的）。
      expect(_range(0, 9, 1, 1).isValid, isTrue);

      expect(_range(0, 5, 0, 4).isValid, isFalse);
      expect(_range(1, 0, 0, 5).isValid, isFalse);
      expect(_range(-1, 0, 0, 3).isValid, isFalse);
      expect(_range(0, -1, 0, 3).isValid, isFalse);
      expect(_range(0, 0, 0, -1).isValid, isFalse);
      expect(_range(0, 0, -1, 0).isValid, isFalse);
    });

    test('compareTo orders by start then end', () {
      final a = _range(0, 1, 0, 4);
      final b = _range(0, 1, 0, 6);
      final c = _range(0, 2, 0, 3);
      final d = _range(1, 0, 1, 1);
      expect([d, c, b, a]..sort((x, y) => x.compareTo(y)), [a, b, c, d]);
      expect(a.compareTo(_range(0, 1, 0, 4)), 0);
      expect(HighlightRange.comparePosition(0, 1, 0, 2), lessThan(0));
      expect(HighlightRange.comparePosition(0, 1, 1, 0), lessThan(0));
      expect(HighlightRange.comparePosition(1, 0, 0, 999), greaterThan(0));
      expect(HighlightRange.comparePosition(0, 3, 0, 3), 0);
    });

    test('overlaps is half-open and works within and across paragraphs', () {
      final a = _range(0, 2, 0, 5);
      expect(a.overlaps(_range(0, 0, 0, 2)), isFalse, reason: '首尾相接不算重叠');
      expect(a.overlaps(_range(0, 5, 0, 9)), isFalse);
      expect(a.overlaps(_range(0, 4, 0, 6)), isTrue);
      expect(a.overlaps(_range(0, 3, 0, 4)), isTrue);
      expect(a.overlaps(_range(0, 0, 0, 99)), isTrue);
      expect(a.overlaps(a), isTrue);

      final across = _range(0, 8, 1, 4);
      expect(across.overlaps(_range(0, 2, 0, 8)), isFalse, reason: '恰好结束在跨段起点');
      expect(across.overlaps(_range(0, 9, 0, 12)), isTrue, reason: '覆盖起始段尾部');
      expect(across.overlaps(_range(0, 0, 2, 0)), isTrue, reason: '完全包含');
      expect(across.overlaps(_range(1, 0, 1, 2)), isTrue, reason: '覆盖结束段头部');
      expect(across.overlaps(_range(1, 4, 1, 9)), isFalse, reason: '恰好从跨段终点开始');
      expect(across.overlaps(_range(1, 5, 2, 1)), isFalse);
      expect(across.overlaps(_range(1, 3, 1, 8)), isTrue);
      expect(across.overlaps(_range(2, 0, 2, 4)), isFalse);

      // 起点在前、终点在后，与调用顺序无关。
      expect(_range(0, 9, 1, 1).overlaps(_range(0, 0, 0, 10)), isTrue);
      expect(_range(0, 6, 0, 8).overlaps(_range(0, 8, 0, 10)), isFalse);
    });

    test('contains and merge', () {
      final outer = _range(0, 2, 2, 4);
      expect(outer.contains(_range(0, 2, 0, 2)), isTrue);
      expect(outer.contains(_range(1, 0, 1, 999)), isTrue);
      expect(outer.contains(_range(0, 1, 0, 2)), isFalse);
      expect(outer.contains(_range(2, 4, 2, 5)), isFalse);

      final first = _range(0, 5, 1, 2);
      final second = _range(1, 6, 2, 0);
      expect(first.merge(second), _range(0, 5, 2, 0));
      expect(second.merge(first), _range(0, 5, 2, 0));
      final inside = _range(0, 5, 0, 6);
      expect(inside.merge(_range(0, 6, 0, 8)), _range(0, 5, 0, 8));
      expect(inside.merge(_range(0, 4, 0, 8)), _range(0, 4, 0, 8));
      expect(inside.merge(_range(0, 4, 0, 6)), _range(0, 4, 0, 6));
    });
  });

  group('HighlightRepository', () {
    late AppDatabase db;
    late HighlightRepository repository;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = HighlightRepository(db);
      await _seedBook(
        db,
        bookId: 'book-a',
        title: '高亮测试书 A',
        fileHash: 'highlight-hash-a',
        chapters: _chaptersA,
      );
      await _seedBook(
        db,
        bookId: 'book-b',
        title: '高亮测试书 B',
        fileHash: 'highlight-hash-b',
        chapters: _chaptersB,
      );
    });

    tearDown(() => db.close());

    test(
      'add persists every column, returns the row and lists in reading order',
      () async {
        final second = await repository.add(
          _draft(
            'chap-a-1',
            _range(2, 1, 2, 7),
            excerpt: '第二章的摘录',
            style: HighlightStyle.underline,
          ),
        );
        final first = await repository.add(
          _draft('chap-a-0', _range(0, 0, 0, 4), excerpt: '第一章开头'),
        );
        final middle = await repository.add(
          _draft('chap-a-0', _range(0, 6, 0, 9), excerpt: '第一段后半'),
        );

        expect(first.id, isNotEmpty);
        expect(first.id.length, lessThanOrEqualTo(64));
        expect(first.bookId, 'book-a');
        expect(first.chapterId, 'chap-a-0');
        expect(first.startParagraph, 0);
        expect(first.startOffset, 0);
        expect(first.endParagraph, 0);
        expect(first.endOffset, 4);
        expect(first.excerpt, '第一章开头');
        expect(first.style, HighlightStyle.highlight);
        expect(first.createdAt.millisecond, 0);
        expect(first.range, _range(0, 0, 0, 4));

        final underline = await repository.findById(second.id);
        expect(underline, second);
        expect(underline!.style, HighlightStyle.underline);
        expect(underline.chapterId, 'chap-a-1');
        expect(underline.excerpt, '第二章的摘录');

        final chapter0 = await repository.listForChapter('book-a', 'chap-a-0');
        expect(chapter0.map((h) => h.id).toList(), [first.id, middle.id]);
        final chapter1 = await repository.listForChapter('book-a', 'chap-a-1');
        expect(chapter1.map((h) => h.id).toList(), [second.id]);

        // 只按 book/chapter 精确作用域列出，不串书、不串章。
        expect(await repository.listForChapter('book-b', 'chap-a-0'), isEmpty);
        expect(await repository.listForChapter('book-a', 'chap-b-0'), isEmpty);
        expect(await repository.listForChapter('book-b', 'chap-b-0'), isEmpty);

        final bookA = await repository.listForBook('book-a');
        expect(bookA.map((h) => h.id).toSet(), {
          first.id,
          middle.id,
          second.id,
        });
        final bookB = await repository.listForBook('book-b');
        expect(bookB, isEmpty);
      },
    );

    test(
      'rejects invalid ranges and chapters that do not belong to the book',
      () async {
        final drafts = <HighlightDraft>[
          _draft('chap-a-0', _range(0, 3, 0, 2)),
          _draft('chap-a-0', _range(0, 2, 0, 2)),
          _draft('chap-a-0', _range(1, 0, 0, 2)),
          _draft('chap-a-0', _range(-1, 0, 0, 2)),
          _draft('chap-a-0', _range(0, 0, 0, 4), bookId: ''),
          _draft('', _range(0, 0, 0, 4)),
        ];
        for (final draft in drafts) {
          await expectLater(
            repository.add(draft),
            throwsA(isA<ArgumentError>()),
            reason: '应拒绝非法草稿 $draft',
          );
          await expectLater(
            repository.toggle(draft),
            throwsA(isA<ArgumentError>()),
            reason: '应拒绝非法草稿 $draft（toggle）',
          );
        }

        // 章节不存在。
        await expectLater(
          repository.add(_draft('missing-chapter', _range(0, 0, 0, 4))),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          repository.toggle(_draft('missing-chapter', _range(0, 0, 0, 4))),
          throwsA(isA<ArgumentError>()),
        );
        // 章节属于另一本书：即使 bookId 与章节各自存在也不能串库写入。
        await expectLater(
          repository.add(
            _draft('chap-b-0', _range(0, 0, 0, 4), bookId: 'book-a'),
          ),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          repository.toggle(
            _draft('chap-a-0', _range(0, 0, 0, 4), bookId: 'book-b'),
          ),
          throwsA(isA<ArgumentError>()),
        );
        await expectLater(
          repository.add(
            _draft('chap-a-0', _range(0, 0, 0, 4), bookId: 'missing-book'),
          ),
          throwsA(isA<ArgumentError>()),
        );

        expect(await repository.listForBook('book-a'), isEmpty);
        expect(await repository.listForBook('book-b'), isEmpty);
      },
    );

    test('toggle adds, then cancels the same position (G3)', () async {
      final range = _range(0, 3, 0, 8);
      final added = await repository.toggle(
        _draft('chap-a-0', range, excerpt: '同一位置'),
      );
      expect(added.isActive, isTrue);
      expect(added.changed, isTrue);
      expect(added.added, isNotNull);
      expect(added.removed, isEmpty);
      expect(added.added!.range, range);
      expect(await repository.listForChapter('book-a', 'chap-a-0'), [
        added.added,
      ]);

      // 同一章节同一位置再切换一次 → 取消高亮，不插入新行。
      final cancelled = await repository.toggle(
        _draft('chap-a-0', range, excerpt: '再次点击'),
      );
      expect(cancelled.isActive, isFalse);
      expect(cancelled.changed, isTrue);
      expect(cancelled.added, isNull);
      expect(cancelled.removed.map((h) => h.id).toList(), [added.added!.id]);
      expect(await repository.listForChapter('book-a', 'chap-a-0'), isEmpty);
      expect(await repository.listForBook('book-a'), isEmpty);

      // 取消后再次切换 → 重新新增。
      final again = await repository.toggle(_draft('chap-a-0', range));
      expect(again.isActive, isTrue);
      expect(again.added!.id, isNot(added.added!.id));
      expect(await repository.listForChapter('book-a', 'chap-a-0'), [
        again.added,
      ]);
    });

    test(
      'toggle of any overlapping selection cancels the covering highlight',
      () async {
        final stored = await repository.add(
          _draft('chap-a-0', _range(0, 2, 0, 10)),
        );

        // 选区完全落在已有高亮内。
        final inside = await repository.toggle(
          _draft('chap-a-0', _range(0, 4, 0, 6)),
        );
        expect(inside.removed.map((h) => h.id).toList(), [stored.id]);
        expect(inside.added, isNull);
        expect(await repository.listForChapter('book-a', 'chap-a-0'), isEmpty);

        // 重新高亮后再用“部分伸出”的选区取消。
        final storedAgain = await repository.add(
          _draft('chap-a-0', _range(0, 2, 0, 10)),
        );
        final partial = await repository.toggle(
          _draft('chap-a-0', _range(0, 8, 0, 14)),
        );
        expect(partial.removed.map((h) => h.id).toList(), [storedAgain.id]);
        expect(await repository.listForChapter('book-a', 'chap-a-0'), isEmpty);

        // 与旧高亮首尾相接（半开区间）不算重叠：新增第二行，旧行保留。
        final left = await repository.add(
          _draft('chap-a-0', _range(0, 2, 0, 4)),
        );
        final right = await repository.toggle(
          _draft('chap-a-0', _range(0, 4, 0, 6)),
        );
        expect(right.isActive, isTrue);
        expect(right.removed, isEmpty);
        final both = await repository.listForChapter('book-a', 'chap-a-0');
        expect(both.map((h) => h.id).toList(), [left.id, right.added!.id]);

        // 只取消重叠的那一行，不误删相邻行。
        final cancelLeft = await repository.toggle(
          _draft('chap-a-0', _range(0, 2, 0, 4)),
        );
        expect(cancelLeft.removed.map((h) => h.id).toList(), [left.id]);
        final remaining = await repository.listForChapter('book-a', 'chap-a-0');
        expect(remaining.map((h) => h.id).toList(), [right.added!.id]);
      },
    );

    test(
      'toggle removes every overlapping row in the same chapter only',
      () async {
        final a = await repository.add(_draft('chap-a-0', _range(0, 0, 0, 10)));
        final b = await repository.add(_draft('chap-a-0', _range(0, 8, 0, 14)));
        // 别的章节、别的书里同位置的记录不能被波及。
        final otherChapter = await repository.add(
          _draft('chap-a-1', _range(0, 0, 0, 10)),
        );
        final otherBook = await repository.add(
          _draft('chap-b-0', _range(0, 0, 0, 10), bookId: 'book-b'),
        );

        final result = await repository.toggle(
          _draft('chap-a-0', _range(0, 8, 0, 9)),
        );
        expect(result.added, isNull);
        expect(result.removed.map((h) => h.id).toSet(), {a.id, b.id});
        expect(await repository.listForChapter('book-a', 'chap-a-0'), isEmpty);
        expect(await repository.listForChapter('book-a', 'chap-a-1'), [
          otherChapter,
        ]);
        expect(await repository.listForChapter('book-b', 'chap-b-0'), [
          otherBook,
        ]);
      },
    );

    test('cross-paragraph highlight is stored, overlapped and toggled as one range', () async {
      final range = _range(2, 4, 4, 6);
      final added = await repository.add(
        _draft('chap-a-0', range, excerpt: '跨段摘录'),
      );
      expect(added.startParagraph, 2);
      expect(added.startOffset, 4);
      expect(added.endParagraph, 4);
      expect(added.endOffset, 6);
      expect(added.range.isCrossParagraph, isTrue);

      final overlapsStart = await repository.overlapping(
        'book-a',
        'chap-a-0',
        _range(2, 7, 3, 0),
      );
      expect(overlapsStart.map((h) => h.id).toList(), [added.id]);

      final overlapsEnd = await repository.overlapping(
        'book-a',
        'chap-a-0',
        _range(4, 3, 4, 9),
      );
      expect(overlapsEnd.map((h) => h.id).toList(), [added.id]);

      final spansMiddle = await repository.overlapping(
        'book-a',
        'chap-a-0',
        _range(0, 0, 10, 0),
      );
      expect(spansMiddle.map((h) => h.id).toList(), [added.id]);

      // 只碰到边界不重叠。
      final touchingStart = await repository.overlapping(
        'book-a',
        'chap-a-0',
        _range(1, 0, 2, 4),
      );
      expect(touchingStart, isEmpty);
      final touchingEnd = await repository.overlapping(
        'book-a',
        'chap-a-0',
        _range(4, 6, 5, 0),
      );
      expect(touchingEnd, isEmpty);
      final singleParagraphInside = await repository.overlapping(
        'book-a',
        'chap-a-0',
        _range(3, 0, 3, 5),
      );
      expect(singleParagraphInside.map((h) => h.id).toList(), [added.id]);

      // 再切换同一跨段范围 → 取消。
      final cancelled = await repository.toggle(_draft('chap-a-0', range));
      expect(cancelled.removed.map((h) => h.id).toList(), [added.id]);
      expect(await repository.listForBook('book-a'), isEmpty);

      // 跨段切换进已有段内高亮也取消它。
      final intra = await repository.add(
        _draft('chap-a-0', _range(3, 1, 3, 5)),
      );
      final crossCancel = await repository.toggle(
        _draft('chap-a-0', _range(2, 0, 4, 0)),
      );
      expect(crossCancel.removed.map((h) => h.id).toList(), [intra.id]);
      expect(await repository.listForChapter('book-a', 'chap-a-0'), isEmpty);
    });

    test('removeOverlaps strips only overlapping rows and remove reports whether a row existed', () async {
      final first = await repository.add(
        _draft('chap-a-0', _range(0, 0, 0, 4)),
      );
      final second = await repository.add(
        _draft('chap-a-0', _range(0, 6, 0, 10)),
      );
      final third = await repository.add(
        _draft('chap-a-0', _range(1, 0, 1, 3)),
      );
      final untouched = await repository.add(
        _draft('chap-a-1', _range(0, 2, 0, 5)),
      );

      final removed = await repository.removeOverlaps(
        'book-a',
        'chap-a-0',
        _range(0, 2, 0, 8),
      );
      expect(removed.map((h) => h.id).toList(), [first.id, second.id]);
      expect(
        (await repository.listForChapter(
          'book-a',
          'chap-a-0',
        )).map((h) => h.id).toList(),
        [third.id],
      );

      // 跨段范围覆盖 [0:12 → 1:0)，只碰到 1:0 起点不算重叠。
      final touchingOnly = await repository.removeOverlaps(
        'book-a',
        'chap-a-0',
        _range(0, 12, 1, 0),
      );
      expect(touchingOnly, isEmpty);

      final crossRemoved = await repository.removeOverlaps(
        'book-a',
        'chap-a-0',
        _range(0, 12, 1, 1),
      );
      expect(crossRemoved.map((h) => h.id).toList(), [third.id]);
      expect(await repository.listForBook('book-a'), [untouched]);

      expect(await repository.remove(untouched.id), isTrue);
      expect(await repository.findById(untouched.id), isNull);
      expect(await repository.remove(untouched.id), isFalse);
      expect(await repository.remove('no-such-id'), isFalse);
    });

    test('watchForChapter and watchForBook emit sorted snapshots after add, toggle and remove', () async {
      final chapterEvents = <List<String>>[];
      final bookEvents = <List<String>>[];
      final chapterSubscription = repository
          .watchForChapter('book-a', 'chap-a-0')
          .listen((rows) => chapterEvents.add(rows.map((h) => h.id).toList()));
      final bookSubscription = repository
          .watchForBook('book-a')
          .listen((rows) => bookEvents.add(rows.map((h) => h.id).toList()));
      addTearDown(() async {
        await chapterSubscription.cancel();
        await bookSubscription.cancel();
      });

      await _eventually(
        () async => chapterEvents.isNotEmpty && bookEvents.isNotEmpty,
      );
      expect(chapterEvents.last, isEmpty);
      expect(bookEvents.last, isEmpty);

      final later = await repository.add(
        _draft('chap-a-0', _range(0, 8, 0, 12)),
      );
      await _eventually(
        () async =>
            chapterEvents.last.length == 1 && bookEvents.last.length == 1,
      );
      expect(chapterEvents.last, [later.id]);
      expect(bookEvents.last, [later.id]);

      final earlier = await repository.add(
        _draft('chap-a-0', _range(0, 1, 0, 3)),
      );
      await _eventually(
        () async =>
            chapterEvents.last.length == 2 && bookEvents.last.length == 2,
      );
      expect(chapterEvents.last, [earlier.id, later.id]);
      expect(bookEvents.last.toSet(), {earlier.id, later.id});

      // 另一章的新增高亮只更新整书流，不更新本章节流。
      final otherChapter = await repository.add(
        _draft('chap-a-1', _range(0, 0, 0, 5)),
      );
      await _eventually(() async => bookEvents.last.length == 3);
      expect(chapterEvents.last, [earlier.id, later.id]);
      expect(bookEvents.last.toSet(), {earlier.id, later.id, otherChapter.id});

      // 切换取消 later；只影响 chap-a-0 的流。
      final cancelled = await repository.toggle(
        _draft('chap-a-0', _range(0, 8, 0, 12)),
      );
      expect(cancelled.removed.single.id, later.id);
      await _eventually(() async => chapterEvents.last.length == 1);
      expect(chapterEvents.last, [earlier.id]);
      expect(bookEvents.last.toSet(), {earlier.id, otherChapter.id});

      await repository.remove(earlier.id);
      await _eventually(() async => chapterEvents.last.isEmpty);
      expect(bookEvents.last, [otherChapter.id]);
    });

    test(
      'book deletion cascades its highlights (FK owned by chapter)',
      () async {
        final a = await repository.add(_draft('chap-a-0', _range(0, 0, 0, 4)));
        final b = await repository.add(_draft('chap-a-1', _range(1, 0, 1, 2)));
        final other = await repository.add(
          _draft('chap-b-0', _range(0, 0, 0, 4), bookId: 'book-b'),
        );

        await (db.delete(db.books)..where((t) => t.id.equals('book-a'))).go();
        expect(await repository.findById(a.id), isNull);
        expect(await repository.findById(b.id), isNull);
        expect(await repository.findById(other.id), other);
        expect(await db.select(db.chapters).get(), hasLength(1));
      },
    );
  });

  group('HighlightRepository persistence', () {
    late Directory tempDir;
    final openDatabases = <AppDatabase>[];

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('reader_highlight_');
    });

    tearDown(() async {
      for (final database in openDatabases) {
        await database.close();
      }
      openDatabases.clear();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    AppDatabase open() {
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}highlights.sqlite',
      );
      final database = AppDatabase.forTesting(NativeDatabase(file));
      openDatabases.add(database);
      return database;
    }

    test('rows survive closing and reopening the database file, then cancel normally', () async {
      final range = _range(0, 2, 0, 9);
      final crossRange = _range(1, 3, 3, 5);

      final db1 = open();
      await db1.ensureReady();
      await _seedBook(
        db1,
        bookId: 'book-a',
        title: '持久化测试书',
        fileHash: 'highlight-persist-hash',
        chapters: _chaptersA,
      );
      final repo1 = HighlightRepository(db1);
      final first = await repo1.add(
        _draft('chap-a-0', range, excerpt: '重启后仍在'),
      );
      final second = await repo1.add(
        _draft(
          'chap-a-1',
          crossRange,
          excerpt: '跨段摘录\n第二段',
          style: HighlightStyle.underline,
        ),
      );
      await db1.close();
      openDatabases.remove(db1);

      // 重新打开同一个文件（相当于应用重启）。
      final db2 = open();
      await db2.ensureReady();
      final repo2 = HighlightRepository(db2);
      final rows = await repo2.listForBook('book-a');
      expect(rows, [first, second]);
      final restored = await repo2.findById(first.id);
      expect(restored!.startParagraph, 0);
      expect(restored.startOffset, 2);
      expect(restored.endParagraph, 0);
      expect(restored.endOffset, 9);
      expect(restored.excerpt, '重启后仍在');
      expect(restored.style, HighlightStyle.highlight);
      final restoredCross = await repo2.findById(second.id);
      expect(restoredCross!.range, crossRange);
      expect(restoredCross.style, HighlightStyle.underline);
      expect(restoredCross.excerpt, '跨段摘录\n第二段');

      // 重启后在同一位置长按取消，仍然生效并落盘。
      final cancelled = await repo2.toggle(_draft('chap-a-0', range));
      expect(cancelled.removed.map((h) => h.id).toList(), [first.id]);
      expect((await repo2.listForBook('book-a')).map((h) => h.id), [second.id]);
      await db2.close();
      openDatabases.remove(db2);

      final db3 = open();
      await db3.ensureReady();
      final repo3 = HighlightRepository(db3);
      expect(await repo3.findById(first.id), isNull);
      expect(await repo3.findById(second.id), second);
      expect(
        (await repo3.listForChapter(
          'book-a',
          'chap-a-1',
        )).map((h) => h.id).toList(),
        [second.id],
      );
    });
  });
}
