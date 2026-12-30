import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/chapter_catalog_repository.dart';
import 'package:reader_app/data/highlight_repository.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/reading/highlight_controller.dart';

import 'support/text_fixtures.dart';

HighlightRange _range(int sp, int so, int ep, int eo) => HighlightRange(
  startParagraph: sp,
  startOffset: so,
  endParagraph: ep,
  endOffset: eo,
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

Future<void> _seedBookRow(
  AppDatabase db, {
  String bookId = 'memory-text',
  String title = '纸页测试书',
}) async {
  await db
      .into(db.books)
      .insert(
        BooksCompanion.insert(
          id: bookId,
          title: title,
          format: BookFormat.txt,
          filePath: '/books/$bookId.txt',
          fileHash: 'highlight-controller-$bookId',
          fileSize: 4096,
          addedAt: DateTime.utc(2026, 12, 30, 10),
        ),
      );
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('excerptForRange', () {
    final source = MemoryTextSource(chapterCount: 2, paragraphsPerChapter: 4);
    final chapter = source.chapterAt(0);
    final blocks = chapter.textBlocks.toList();

    test(
      'same-paragraph excerpt is the exact UTF-16 slice of original text',
      () {
        final range = _range(1, 3, 1, 11);
        expect(
          excerptForRange(chapter, range),
          blocks[1].text.substring(3, 11),
        );
        // 含非 BMP 字符时按 UTF-16 code unit 计数。
        final emojiRange = _range(0, 0, 0, blocks[0].text.length);
        expect(excerptForRange(chapter, emojiRange), blocks[0].text);
      },
    );

    test('cross-paragraph excerpt joins covered paragraphs with newlines', () {
      final range = _range(0, 5, 2, 4);
      final expected =
          '${blocks[0].text.substring(5)}\n'
          '${blocks[1].text}\n'
          '${blocks[2].text.substring(0, 4)}';
      final excerpt = excerptForRange(chapter, range);
      expect(excerpt, expected);
      expect(excerpt.split('\n'), hasLength(3));
    });

    test(
      'empty, invalid, unknown or out-of-range positions are clamped or empty',
      () {
        expect(excerptForRange(chapter, _range(0, 3, 0, 3)), '');
        expect(excerptForRange(chapter, _range(0, 5, 0, 3)), '');
        expect(excerptForRange(chapter, _range(0, -1, 0, 3)), '');
        expect(excerptForRange(chapter, _range(2, 0, 1, 0)), '');
        expect(excerptForRange(chapter, _range(99, 0, 99, 3)), '');
        expect(excerptForRange(chapter, _range(0, 0, 99, 3)), '');
        // 越界偏移被夹到段落长度内。
        final text0 = blocks[0].text;
        expect(
          excerptForRange(chapter, _range(0, 4, 0, 999999)),
          text0.substring(4),
        );
        expect(
          excerptForRange(chapter, _range(0, 999999, 1, 2)),
          '\n${blocks[1].text.substring(0, 2)}',
        );
        expect(
          excerptForRange(chapter, _range(0, 0, 0, 1)),
          text0.substring(0, 1),
        );
      },
    );
  });

  group('HighlightController', () {
    late AppDatabase db;
    late HighlightRepository repository;
    late MemoryTextSource source;
    final controllers = <HighlightController>[];

    HighlightController newController({HighlightStyle? style}) {
      final controller = HighlightController(
        repository: repository,
        source: source,
        style: style ?? HighlightStyle.highlight,
      );
      controllers.add(controller);
      return controller;
    }

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.ensureReady();
      repository = HighlightRepository(db);
      source = MemoryTextSource(chapterCount: 3, paragraphsPerChapter: 4);
      await _seedBookRow(db);
    });

    tearDown(() async {
      for (final controller in controllers) {
        controller.dispose();
      }
      controllers.clear();
      await db.close();
    });

    test('toggleAt persists a highlight, maps it back to the chapter index and exposes overlap lookup', () async {
      final controller = newController();
      final range = _range(0, 2, 0, 7);
      final originalText = source.chapterAt(0).textBlocks.first.text;

      final result = await controller.toggleAt(chapterIndex: 0, range: range);
      expect(result.isActive, isTrue);
      expect(result.removed, isEmpty);
      final added = result.added!;
      expect(added.bookId, 'memory-text');
      expect(added.chapterId, 'chapter-0');
      expect(added.range, range);
      expect(added.excerpt, originalText.substring(2, 7));
      expect(added.style, HighlightStyle.highlight);
      // toggleAt 先从 source 读取原文再写库。
      expect(source.loadedIndexes, contains(0));

      // 数据库 chapter 表由 ChapterCatalogRepository 建行，FK 有效。
      final chapterRow = await (db.select(
        db.chapters,
      )..where((t) => t.id.equals('chapter-0'))).getSingleOrNull();
      expect(chapterRow, isNotNull);
      expect(chapterRow!.bookId, 'memory-text');
      expect(chapterRow.chapterIndex, 0);
      expect(await repository.listForChapter('memory-text', 'chapter-0'), [
        added,
      ]);

      await _eventually(
        () async => controller.highlightsForChapter(0).length == 1,
      );
      expect(controller.highlightsForChapter(0).single, added);
      expect(controller.highlightsForChapter(1), isEmpty);

      // G4 锚点：按段落号 + 段落内偏移命中，而不是按页/行/像素。
      expect(controller.highlightOverlapping(0, range), added);
      expect(controller.highlightOverlapping(0, _range(0, 5, 0, 20)), added);
      expect(controller.highlightOverlapping(0, _range(0, 0, 0, 2)), isNull);
      expect(controller.highlightOverlapping(0, _range(0, 7, 0, 9)), isNull);
      expect(controller.highlightOverlapping(1, range), isNull);
    });

    test('same position toggled twice cancels the highlight and notifies listeners', () async {
      final controller = newController();
      final range = _range(1, 4, 1, 9);
      final first = await controller.toggleAt(chapterIndex: 0, range: range);
      await _eventually(
        () async => controller.highlightsForChapter(0).length == 1,
      );

      var notifications = 0;
      controller.addListener(() => notifications++);
      final second = await controller.toggleAt(chapterIndex: 0, range: range);
      expect(second.isActive, isFalse);
      expect(second.added, isNull);
      expect(second.removed.map((h) => h.id).toList(), [first.added!.id]);
      await _eventually(() async => controller.highlightsForChapter(0).isEmpty);
      expect(notifications, greaterThan(0));
      expect(controller.highlightOverlapping(0, range), isNull);
      expect(await repository.listForBook('memory-text'), isEmpty);

      // 取消后再切换 → 重新新增。
      final third = await controller.toggleAt(chapterIndex: 0, range: range);
      expect(third.isActive, isTrue);
      await _eventually(
        () async => controller.highlightsForChapter(0).length == 1,
      );
      expect(controller.highlightsForChapter(0).single.id, third.added!.id);
      expect(third.added!.id, isNot(first.added!.id));
    });

    test(
      'long-pressing inside an existing highlight cancels the covering row',
      () async {
        final controller = newController();
        final stored = await controller.toggleAt(
          chapterIndex: 0,
          range: _range(0, 1, 0, 12),
        );
        await _eventually(
          () async => controller.highlightsForChapter(0).length == 1,
        );

        // UI 用 highlightOverlapping 决定气泡显示「高亮」还是「取消高亮」。
        final inside = _range(0, 4, 0, 6);
        expect(controller.highlightOverlapping(0, inside), isNotNull);

        final cancelled = await controller.toggleAt(
          chapterIndex: 0,
          range: inside,
        );
        expect(cancelled.removed.map((h) => h.id).toList(), [stored.added!.id]);
        expect(cancelled.added, isNull);
        await _eventually(
          () async => controller.highlightsForChapter(0).isEmpty,
        );
        expect(controller.highlightOverlapping(0, inside), isNull);
        expect(await repository.listForBook('memory-text'), isEmpty);
      },
    );

    test('cross-paragraph highlight stores the full range and an excerpt joined by newlines', () async {
      final controller = newController();
      final chapter = source.chapterAt(0);
      final blocks = chapter.textBlocks.toList();
      final range = _range(0, 6, 2, 5);

      final result = await controller.toggleAt(chapterIndex: 0, range: range);
      final added = result.added!;
      expect(added.startParagraph, 0);
      expect(added.startOffset, 6);
      expect(added.endParagraph, 2);
      expect(added.endOffset, 5);
      expect(
        added.excerpt,
        '${blocks[0].text.substring(6)}\n${blocks[1].text}\n'
        '${blocks[2].text.substring(0, 5)}',
      );

      await _eventually(
        () async => controller.highlightsForChapter(0).length == 1,
      );
      expect(controller.highlightsForChapter(0).single.id, added.id);
      // 跨段高亮在中间段任意位置也能被识别为“已高亮”。
      expect(controller.highlightOverlapping(0, _range(1, 0, 1, 2)), added);
      expect(controller.highlightOverlapping(0, _range(2, 4, 2, 9)), added);
      expect(controller.highlightOverlapping(0, _range(3, 0, 3, 2)), isNull);

      // 再次切换同一跨段范围 → 取消整条高亮。
      final cancelled = await controller.toggleAt(
        chapterIndex: 0,
        range: range,
      );
      expect(cancelled.removed.map((h) => h.id).toList(), [added.id]);
      await _eventually(() async => controller.highlightsForChapter(0).isEmpty);
    });

    test('highlightsForChapter returns rows in reading order and never leaks other chapters or books', () async {
      final controller = newController();
      final later = await controller.toggleAt(
        chapterIndex: 0,
        range: _range(2, 3, 2, 8),
      );
      await _eventually(
        () async => controller.highlightsForChapter(0).length == 1,
      );
      final earlier = await controller.toggleAt(
        chapterIndex: 0,
        range: _range(0, 1, 0, 4),
      );
      await _eventually(
        () async => controller.highlightsForChapter(0).length == 2,
      );
      final otherChapter = await controller.toggleAt(
        chapterIndex: 1,
        range: _range(0, 0, 0, 3),
      );
      await _eventually(
        () async => controller.highlightsForChapter(1).length == 1,
      );

      // 另一本书的章节与高亮不应出现在当前控制器的索引里。
      await _seedBookRow(db, bookId: 'other-book', title: '别的书');
      final otherChapterId = await ChapterCatalogRepository(db).ensureChapter(
        'other-book',
        const DocumentChapterInfo(
          index: 0,
          id: 'other-chapter-0',
          title: '别的书章节',
          charCount: 0,
        ),
      );

      expect(controller.highlightsForChapter(0).map((h) => h.id).toList(), [
        earlier.added!.id,
        later.added!.id,
      ]);
      expect(controller.highlightsForChapter(1).map((h) => h.id).toList(), [
        otherChapter.added!.id,
      ]);
      expect(controller.highlightsForChapter(2), isEmpty);
      // 返回值是只读视图，外部无法改写控制器内部列表。
      expect(
        () => controller.highlightsForChapter(0).add(later.added!),
        throwsUnsupportedError,
      );
      // 其他书写入不影响当前书的数据。
      await repository.add(
        HighlightDraft(
          bookId: 'other-book',
          chapterId: otherChapterId,
          range: _range(0, 0, 0, 2),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(controller.highlightsForChapter(0), hasLength(2));
      expect(controller.highlightsForChapter(1), hasLength(1));
    });

    test(
      'toggleAt validates against the loaded chapter text before writing',
      () async {
        final controller = newController();
        final chapter = source.chapterAt(0);
        final text0 = chapter.textBlocks.first.text;
        final badRanges = <HighlightRange>[
          _range(0, 3, 0, 3), // 空
          _range(0, 5, 0, 2), // 逆序
          _range(0, -1, 0, 2), // 负偏移
          _range(0, 0, 0, text0.length + 1), // 末尾越界
          _range(0, 0, 0, text0.length + 99),
          _range(0, 0, 99, 1), // 不存在的段落
          _range(98, 0, 99, 1),
        ];
        for (final range in badRanges) {
          await expectLater(
            controller.toggleAt(chapterIndex: 0, range: range),
            throwsA(isA<ArgumentError>()),
            reason: '应拒绝越界范围 $range',
          );
        }
        await expectLater(
          controller.toggleAt(chapterIndex: -1, range: _range(0, 0, 0, 2)),
          throwsA(isA<RangeError>()),
        );
        await expectLater(
          controller.toggleAt(chapterIndex: 3, range: _range(0, 0, 0, 2)),
          throwsA(isA<RangeError>()),
        );

        // 恰好到段落末尾是合法范围。
        final edge = _range(0, text0.length - 2, 0, text0.length);
        final result = await controller.toggleAt(chapterIndex: 0, range: edge);
        expect(result.isActive, isTrue);
        expect(result.added!.excerpt, text0.substring(text0.length - 2));
        await _eventually(
          () async => controller.highlightsForChapter(0).length == 1,
        );
        expect(await repository.listForBook('memory-text'), [result.added]);
        expect(await repository.listForChapter('memory-text', 'chapter-0'), [
          result.added,
        ]);
      },
    );

    test('colliding source chapter ids get a book-scoped FK and still map back by chapter index', () async {
      // 另一本书先占用了 'chapter-0' 这个主键。
      await _seedBookRow(db, bookId: 'other-book', title: '先来的书');
      await db
          .into(db.chapters)
          .insert(
            ChaptersCompanion.insert(
              id: 'chapter-0',
              bookId: 'other-book',
              chapterIndex: 0,
              title: '别的书第一章',
              content: '',
              charCount: 0,
            ),
          );

      final controller = newController();
      final range = _range(0, 1, 0, 5);
      final result = await controller.toggleAt(chapterIndex: 0, range: range);
      final added = result.added!;

      // 不得抢占别的书的 chapter 行：FK 是 ChapterCatalogRepository 返回的
      // book-scoped 哈希 id，controller 依 chapter 表把它映射回索引 0。
      expect(added.chapterId, isNot('chapter-0'));
      expect(added.chapterId, hasLength(64));
      expect(
        added.chapterId,
        sha256.convert(utf8.encode('memory-text\u0000chapter-0')).toString(),
        reason: 'ChapterCatalogRepository 对跨书冲突 id 使用 book-scoped sha256',
      );
      final foreignRow = await (db.select(
        db.chapters,
      )..where((t) => t.id.equals('chapter-0'))).getSingleOrNull();
      expect(foreignRow!.bookId, 'other-book');

      final ownRow = await (db.select(
        db.chapters,
      )..where((t) => t.id.equals(added.chapterId))).getSingleOrNull();
      expect(ownRow!.bookId, 'memory-text');
      expect(ownRow.chapterIndex, 0);

      await _eventually(
        () async => controller.highlightsForChapter(0).length == 1,
      );
      expect(controller.highlightsForChapter(0).single.id, added.id);
      expect(controller.highlightOverlapping(0, range), added);

      // 同一位置再次切换取消；两个 book 的 chapter 行都保持完好。
      final cancelled = await controller.toggleAt(
        chapterIndex: 0,
        range: range,
      );
      expect(cancelled.removed.map((h) => h.id).toList(), [added.id]);
      await _eventually(() async => controller.highlightsForChapter(0).isEmpty);
      expect(await db.select(db.chapters).get(), hasLength(2));
    });

    test(
      'dispose cancels subscriptions without throwing on later writes',
      () async {
        final controller = newController();
        final first = await controller.toggleAt(
          chapterIndex: 0,
          range: _range(0, 0, 0, 3),
        );
        await _eventually(
          () async => controller.highlightsForChapter(0).length == 1,
        );
        var notifications = 0;
        controller.addListener(() => notifications++);
        controller.dispose();
        controllers.remove(controller);

        final second = await repository.add(
          HighlightDraft(
            bookId: 'memory-text',
            chapterId: 'chapter-0',
            range: _range(0, 4, 0, 6),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(notifications, 0);
        expect(await repository.listForBook('memory-text'), hasLength(2));
        expect(first.added!.id, isNot(second.id));
      },
    );
  });
}
