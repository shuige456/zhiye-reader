import 'dart:io';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';

const _tableNames = [
  'book',
  'bookmark',
  'chapter',
  'highlight',
  'position',
  'setting',
];

Future<void> _addBook(
  AppDatabase db, {
  String id = 'book-1',
  String hash = 'hash-1',
  BookFormat format = BookFormat.epub,
}) async {
  await db
      .into(db.books)
      .insert(
        BooksCompanion.insert(
          id: id,
          title: '测试书',
          author: const Value('作者'),
          format: format,
          filePath: '/books/$id.epub',
          fileHash: hash,
          fileSize: 2048,
          coverPath: const Value('/covers/book-1.jpg'),
          addedAt: DateTime.utc(2026, 12, 30, 8),
          lastOpenedAt: Value(DateTime.utc(2026, 12, 30, 8, 5)),
        ),
      );
}

Future<void> _addChapter(
  AppDatabase db, {
  String id = 'chapter-1',
  String bookId = 'book-1',
  int index = 0,
}) async {
  const content = '第一段。\n第二段。';
  await db
      .into(db.chapters)
      .insert(
        ChaptersCompanion.insert(
          id: id,
          bookId: bookId,
          chapterIndex: index,
          title: '第一章',
          content: content,
          charCount: content.length,
        ),
      );
}

Future<void> _addPosition(AppDatabase db) async {
  await db
      .into(db.positions)
      .insert(
        PositionsCompanion.insert(
          bookId: 'book-1',
          chapterId: 'chapter-1',
          paragraphIndex: 1,
          charOffset: 2,
          updatedAt: DateTime.utc(2026, 12, 30, 8, 5),
        ),
      );
}

Future<void> _addBookmark(
  AppDatabase db, {
  String id = 'bm-1',
  int paragraphIndex = 1,
  int charOffset = 2,
}) async {
  await db
      .into(db.bookmarks)
      .insert(
        BookmarksCompanion.insert(
          id: id,
          bookId: 'book-1',
          chapterId: 'chapter-1',
          paragraphIndex: paragraphIndex,
          charOffset: charOffset,
          excerpt: '第二段',
          createdAt: DateTime.utc(2026, 12, 30, 8, 5),
        ),
      );
}

Future<void> _addHighlight(
  AppDatabase db, {
  String id = 'hl-1',
  int startParagraph = 0,
  int startOffset = 2,
  int endParagraph = 0,
  int endOffset = 5,
  HighlightStyle style = HighlightStyle.highlight,
}) async {
  await db
      .into(db.highlights)
      .insert(
        HighlightsCompanion.insert(
          id: id,
          bookId: 'book-1',
          chapterId: 'chapter-1',
          startParagraph: startParagraph,
          startOffset: startOffset,
          endParagraph: endParagraph,
          endOffset: endOffset,
          excerpt: '第一段',
          style: style,
          createdAt: DateTime.utc(2026, 12, 30, 8, 5),
        ),
      );
}

Future<void> _expectRejected(Future<void> Function() action) async {
  Object? error;
  try {
    await action();
  } catch (caught) {
    error = caught;
  }
  expect(error, isNotNull, reason: 'SQLite must reject the invalid write');
}

String _repeatX(int length) => List.filled(length, 'x').join();

Future<List<String>> _userTables(AppDatabase db) async {
  final rows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' "
        "AND name NOT LIKE 'sqlite_%' ORDER BY name",
      )
      .get();
  return rows.map((row) => row.read<String>('name')).toList();
}

void main() {
  late AppDatabase db;

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
  });

  tearDown(() => db.close());

  test(
    'fresh database has exactly six tables, schema version 1, FK on',
    () async {
      expect(await _userTables(db), _tableNames);
      var pragma = await db.customSelect('PRAGMA user_version').getSingle();
      expect(pragma.data['user_version'], 1);
      pragma = await db.customSelect('PRAGMA foreign_keys').getSingle();
      expect(pragma.data['foreign_keys'], 1);
    },
  );

  test('round-trips all six tables, nullable fields, and both enums', () async {
    await _addBook(db);
    await _addChapter(db);
    await _addPosition(db);
    await _addBookmark(db);
    await _addHighlight(db);
    await _addHighlight(
      db,
      id: 'hl-2',
      startOffset: 3,
      endOffset: 4,
      style: HighlightStyle.underline,
    );
    await db
        .into(db.settings)
        .insert(
          SettingsCompanion.insert(
            key: 'typography',
            valueJson: '{"fontSize":18}',
          ),
        );

    final book = await db.select(db.books).getSingle();
    expect(book.id, 'book-1');
    expect(book.title, '测试书');
    expect(book.author, '作者');
    expect(book.format, BookFormat.epub);
    expect(book.filePath, '/books/book-1.epub');
    expect(book.fileHash, 'hash-1');
    expect(book.fileSize, 2048);
    expect(book.coverPath, '/covers/book-1.jpg');
    expect(book.addedAt.toUtc(), DateTime.utc(2026, 12, 30, 8));
    expect(book.lastOpenedAt?.toUtc(), DateTime.utc(2026, 12, 30, 8, 5));

    final chapter = await db.select(db.chapters).getSingle();
    expect(chapter.title, '第一章');
    expect(chapter.content, '第一段。\n第二段。');
    expect(chapter.charCount, chapter.content.length);

    final position = await db.select(db.positions).getSingle();
    expect(position.chapterId, 'chapter-1');
    expect(position.paragraphIndex, 1);
    expect(position.charOffset, 2);
    expect(position.updatedAt.toUtc(), DateTime.utc(2026, 12, 30, 8, 5));

    final bookmark = await db.select(db.bookmarks).getSingle();
    expect(bookmark.excerpt, '第二段');
    expect(bookmark.paragraphIndex, 1);
    expect(bookmark.charOffset, 2);

    final highlights = await db.select(db.highlights).get();
    expect(highlights.map((h) => h.id), containsAll(['hl-1', 'hl-2']));
    expect(
      highlights.firstWhere((h) => h.id == 'hl-1').style,
      HighlightStyle.highlight,
    );
    expect(
      highlights.firstWhere((h) => h.id == 'hl-2').style,
      HighlightStyle.underline,
    );
    final setting = await db.select(db.settings).getSingle();
    expect(setting.key, 'typography');
    expect(setting.valueJson, '{"fontSize":18}');
  });

  test(
    'reopening the same file keeps data and does not recreate schema',
    () async {
      final dir = await Directory.systemTemp.createTemp('reader_t0_5_');
      addTearDown(() async {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      });
      final file = File('${dir.path}${Platform.pathSeparator}reader.sqlite');
      final first = AppDatabase.forTesting(NativeDatabase(file));
      await first.ensureReady();
      await _addBook(first);
      await first.close();

      final second = AppDatabase.forTesting(NativeDatabase(file));
      await second.ensureReady();
      try {
        expect(await _userTables(second), _tableNames);
        final pragma = await second
            .customSelect('PRAGMA user_version')
            .getSingle();
        expect(pragma.data['user_version'], 1);
        final books = await second.select(second.books).get();
        expect(books, hasLength(1));
        expect(books.single.title, '测试书');
      } finally {
        await second.close();
      }
    },
  );

  test(
    'deleting a book cascades to its chapters, position, bookmarks, highlights',
    () async {
      await _addBook(db);
      await _addBook(db, id: 'book-2', hash: 'hash-2', format: BookFormat.pdf);
      await _addChapter(db);
      await _addChapter(db, id: 'chapter-b', bookId: 'book-2');
      await _addPosition(db);
      await _addBookmark(db);
      await _addHighlight(db);
      await db
          .into(db.settings)
          .insert(SettingsCompanion.insert(key: 'theme', valueJson: '"paper"'));

      await (db.delete(
        db.books,
      )..where((table) => table.id.equals('book-1'))).go();

      expect((await db.select(db.books).get()).map((b) => b.id), ['book-2']);
      expect((await db.select(db.chapters).get()).map((c) => c.id), [
        'chapter-b',
      ]);
      expect(await db.select(db.positions).get(), isEmpty);
      expect(await db.select(db.bookmarks).get(), isEmpty);
      expect(await db.select(db.highlights).get(), isEmpty);
      expect(await db.select(db.settings).get(), hasLength(1));
    },
  );

  test(
    'rejects duplicate book hash, chapter index, and bookmark anchor',
    () async {
      await _addBook(db);
      await _expectRejected(() => _addBook(db, id: 'book-dup', hash: 'hash-1'));
      expect(await db.select(db.books).get(), hasLength(1));

      await _addChapter(db);
      await _expectRejected(() => _addChapter(db, id: 'chapter-dup', index: 0));
      expect(await db.select(db.chapters).get(), hasLength(1));

      await _addBookmark(db);
      await _expectRejected(() => _addBookmark(db, id: 'bm-dup'));
      expect(await db.select(db.bookmarks).get(), hasLength(1));
    },
  );

  test('enforces enum, count, and highlight-range checks', () async {
    await _addBook(db);
    await _addChapter(db);

    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO book (id, title, format, file_path, file_hash, file_size, "
        "added_at) VALUES ('bad', 'Bad', 'mobi', '/bad', 'bad-hash', 1, 0)",
      ),
    );
    await _expectRejected(
      () => db
          .into(db.chapters)
          .insert(
            ChaptersCompanion.insert(
              id: 'bad-chapter',
              bookId: 'book-1',
              chapterIndex: 1,
              title: 'Bad',
              content: 'x',
              charCount: -1,
            ),
          ),
    );
    await _expectRejected(
      () => _addHighlight(
        db,
        id: 'reversed',
        startParagraph: 0,
        startOffset: 5,
        endParagraph: 0,
        endOffset: 3,
      ),
    );
    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO highlight (id, book_id, chapter_id, start_paragraph, "
        "start_offset, end_paragraph, end_offset, excerpt, style, created_at) "
        "VALUES ('bad-style', 'book-1', 'chapter-1', 0, 0, 0, 1, 'x', 'red', 0)",
      ),
    );
    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO setting (key, value_json) VALUES ('', '{}')",
      ),
    );
    expect(await db.select(db.highlights).get(), isEmpty);
    expect(await db.select(db.settings).get(), isEmpty);

    await _addHighlight(
      db,
      id: 'valid-boundary',
      startParagraph: 0,
      startOffset: 5,
      endParagraph: 1,
      endOffset: 2,
      style: HighlightStyle.underline,
    );
    expect(await db.select(db.highlights).get(), hasLength(1));
  });

  test('rejects text values outside documented length bounds', () async {
    await _addBook(db);
    await _addChapter(db);

    Future<void> rejectBook(String values) => _expectRejected(
      () => db.customStatement(
        'INSERT INTO book (id, title, format, file_path, file_hash, file_size, '
        'cover_path, added_at) VALUES ($values)',
      ),
    );
    await rejectBook(
      "('${_repeatX(65)}', 'T', 'epub', '/a', 'h1', 1, NULL, 0)",
    );
    await rejectBook("('', 'T', 'epub', '/a', 'h2', 1, NULL, 0)");
    await rejectBook(
      "('id2', '${_repeatX(513)}', 'epub', '/a', 'h3', 1, NULL, 0)",
    );
    await rejectBook("('id3', '', 'epub', '/a', 'h4', 1, NULL, 0)");
    await rejectBook(
      "('id4', 'T', 'epub', '/${_repeatX(2048)}', 'h5', 1, NULL, 0)",
    );
    await rejectBook(
      "('id5', 'T', 'epub', '/a', '${_repeatX(129)}', 1, NULL, 0)",
    );
    await rejectBook(
      "('id6', 'T', 'epub', '/a', 'h6', 1, '/${_repeatX(2048)}', 0)",
    );

    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO chapter (id, book_id, chapter_index, title, content, "
        "char_count) VALUES ('${_repeatX(65)}', 'book-1', 1, 'T', '', 0)",
      ),
    );
    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO chapter (id, book_id, chapter_index, title, content, "
        "char_count) VALUES ('chapter-long-title', 'book-1', 1, "
        "'${_repeatX(513)}', '', 0)",
      ),
    );
    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO bookmark (id, book_id, chapter_id, paragraph_index, "
        "char_offset, excerpt, created_at) VALUES ('${_repeatX(65)}', "
        "'book-1', 'chapter-1', 0, 0, '', 0)",
      ),
    );
    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO highlight (id, book_id, chapter_id, start_paragraph, "
        "start_offset, end_paragraph, end_offset, excerpt, style, created_at) "
        "VALUES ('${_repeatX(65)}', 'book-1', 'chapter-1', 0, 0, 0, 1, '', "
        "'highlight', 0)",
      ),
    );
    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO setting (key, value_json) VALUES ('${_repeatX(129)}', '{}')",
      ),
    );
    await _expectRejected(
      () => db.customStatement(
        "INSERT INTO setting (key, value_json) VALUES ('big', '${_repeatX(65536)}')",
      ),
    );

    expect(await db.select(db.books).get(), hasLength(1));
    expect(await db.select(db.chapters).get(), hasLength(1));
    expect(await db.select(db.bookmarks).get(), isEmpty);
    expect(await db.select(db.highlights).get(), isEmpty);
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test('rejects invalid foreign keys and negative anchors', () async {
    await _expectRejected(
      () => db
          .into(db.chapters)
          .insert(
            ChaptersCompanion.insert(
              id: 'orphan-chapter',
              bookId: 'missing-book',
              chapterIndex: 0,
              title: 'Orphan',
              content: '',
              charCount: 0,
            ),
          ),
    );
    expect(await db.select(db.chapters).get(), isEmpty);

    await _addBook(db);
    await _addChapter(db);

    await _expectRejected(
      () => db
          .into(db.bookmarks)
          .insert(
            BookmarksCompanion.insert(
              id: 'orphan-bookmark',
              bookId: 'book-1',
              chapterId: 'missing-chapter',
              paragraphIndex: 0,
              charOffset: 0,
              excerpt: '',
              createdAt: DateTime.utc(2026, 12, 30, 8),
            ),
          ),
    );
    await _expectRejected(
      () => db
          .into(db.positions)
          .insert(
            PositionsCompanion.insert(
              bookId: 'book-1',
              chapterId: 'chapter-1',
              paragraphIndex: -1,
              charOffset: 0,
              updatedAt: DateTime.utc(2026, 12, 30, 8),
            ),
          ),
    );
    await _expectRejected(
      () => db
          .into(db.positions)
          .insert(
            PositionsCompanion.insert(
              bookId: 'book-1',
              chapterId: 'chapter-1',
              paragraphIndex: 0,
              charOffset: -1,
              updatedAt: DateTime.utc(2026, 12, 30, 8),
            ),
          ),
    );
    await _expectRejected(() => _addBookmark(db, paragraphIndex: -1));
    await _expectRejected(
      () => _addHighlight(
        db,
        id: 'negative-start',
        startParagraph: -1,
        startOffset: 0,
      ),
    );
    await _expectRejected(
      () => _addHighlight(
        db,
        id: 'negative-end',
        startParagraph: 0,
        startOffset: 0,
        endParagraph: 0,
        endOffset: -1,
      ),
    );

    expect(await db.select(db.positions).get(), isEmpty);
    expect(await db.select(db.bookmarks).get(), isEmpty);
    expect(await db.select(db.highlights).get(), isEmpty);
  });
}
