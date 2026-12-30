import 'dart:math';

import 'package:drift/drift.dart';

import 'app_database.dart';

/// A saved position joined with the chapter metadata needed to list it and
/// jump back to it.
///
/// The `bookmark` table only stores ids and offsets. [chapterIndex] and
/// [chapterTitle] therefore always come from the joined `chapter` row, never
/// from the caller's memory or from columns on the bookmark itself.
class BookmarkEntry {
  const BookmarkEntry({
    required this.bookmark,
    required this.chapterIndex,
    required this.chapterTitle,
  });

  final Bookmark bookmark;

  /// Zero-based chapter (or PDF page) index as stored on the chapter row.
  final int chapterIndex;

  /// Display title as stored on the chapter row.
  final String chapterTitle;
}

/// Local-only bookmark store backed by the existing `bookmark` table.
///
/// Every read joins `chapter` so that listings are sorted by the durable
/// (chapterIndex, paragraphIndex, charOffset) anchor instead of by when the
/// bookmark happened to be created. Queries always constrain both the bookmark
/// and its chapter to the requested book, so a stray row from another book can
/// never leak into the list.
class BookmarkRepository {
  BookmarkRepository(this.db);

  final AppDatabase db;

  static int _idSequence = 0;
  final Random _random = Random();

  /// Bookmarks of [bookId], ordered by chapter index, then paragraph index,
  /// then character offset. Emits again whenever the book's bookmarks or
  /// chapter metadata change.
  Stream<List<BookmarkEntry>> watchForBook(String bookId) {
    return _joinedForBook(bookId).watch().map(_mapRows);
  }

  /// One-shot version of [watchForBook] with the same ordering.
  Future<List<BookmarkEntry>> listForBook(String bookId) async {
    final rows = await _joinedForBook(bookId).get();
    return _mapRows(rows);
  }

  /// Adds a bookmark or returns the bookmark already saved at the same
  /// (book, chapter, paragraph, offset) position.
  ///
  /// The schema's unique key makes the position unique per book; repeating the
  /// call for an already bookmarked position is a no-op that returns the
  /// existing row (keeping its id, excerpt and creation time), so it never
  /// throws a constraint error.
  ///
  /// [chapterIndex] and [chapterTitle] are accepted because the reader already
  /// knows them, but the `chapter` row is authoritative: the returned entry
  /// carries the values joined from that row. The chapter must already exist
  /// and belong to [bookId]; otherwise an [ArgumentError] is thrown before any
  /// row is written.
  Future<BookmarkEntry> add({
    required String bookId,
    required String chapterId,
    required int chapterIndex,
    required String chapterTitle,
    required int paragraphIndex,
    required int charOffset,
    required String excerpt,
  }) {
    return db.transaction(() async {
      final chapter = await (db.select(
        db.chapters,
      )..where((table) => table.id.equals(chapterId))).getSingleOrNull();
      if (chapter == null || chapter.bookId != bookId) {
        throw ArgumentError.value(
          chapterId,
          'chapterId',
          '章节不存在或不属于书籍 $bookId，无法添加书签',
        );
      }

      final existingQuery = _joinedForBook(bookId)
        ..where(
          db.bookmarks.chapterId.equals(chapterId) &
              db.bookmarks.paragraphIndex.equals(paragraphIndex) &
              db.bookmarks.charOffset.equals(charOffset),
        )
        ..limit(1);
      final existingRows = await existingQuery.get();
      if (existingRows.isNotEmpty) return _mapRow(existingRows.first);

      final bookmark = Bookmark(
        id: _newId(),
        bookId: bookId,
        chapterId: chapterId,
        paragraphIndex: paragraphIndex,
        charOffset: charOffset,
        excerpt: excerpt,
        createdAt: _wholeSecond(DateTime.now()),
      );
      await db.into(db.bookmarks).insert(bookmark);
      return BookmarkEntry(
        bookmark: bookmark,
        chapterIndex: chapter.chapterIndex,
        chapterTitle: chapter.title,
      );
    });
  }

  /// Removes one bookmark by id. Removing an id that is already gone is a
  /// no-op, which keeps delete gestures safe to repeat.
  Future<void> remove(String id) async {
    await (db.delete(db.bookmarks)..where((table) => table.id.equals(id))).go();
  }

  /// Finds the bookmark at an exact position, or null when the position is
  /// not bookmarked in [bookId]. Used by the reader to show/toggle the bookmark
  /// state of the current offset.
  Future<BookmarkEntry?> findAt({
    required String bookId,
    required String chapterId,
    required int paragraphIndex,
    required int charOffset,
  }) async {
    final query = _joinedForBook(bookId)
      ..where(
        db.bookmarks.chapterId.equals(chapterId) &
            db.bookmarks.paragraphIndex.equals(paragraphIndex) &
            db.bookmarks.charOffset.equals(charOffset),
      )
      ..limit(1);
    final rows = await query.get();
    return rows.isEmpty ? null : _mapRow(rows.first);
  }

  JoinedSelectStatement<HasResultSet, dynamic> _joinedForBook(String bookId) {
    final query = db.select(db.bookmarks).join([
      innerJoin(db.chapters, db.chapters.id.equalsExp(db.bookmarks.chapterId)),
    ]);
    query
      ..where(
        db.bookmarks.bookId.equals(bookId) & db.chapters.bookId.equals(bookId),
      )
      ..orderBy([
        OrderingTerm.asc(db.chapters.chapterIndex),
        OrderingTerm.asc(db.bookmarks.paragraphIndex),
        OrderingTerm.asc(db.bookmarks.charOffset),
        OrderingTerm.asc(db.bookmarks.createdAt),
        OrderingTerm.asc(db.bookmarks.id),
      ]);
    return query;
  }

  BookmarkEntry _mapRow(TypedResult row) {
    final bookmark = row.readTable(db.bookmarks);
    final chapter = row.readTable(db.chapters);
    return BookmarkEntry(
      bookmark: bookmark,
      chapterIndex: chapter.chapterIndex,
      chapterTitle: chapter.title,
    );
  }

  List<BookmarkEntry> _mapRows(List<TypedResult> rows) {
    return rows.map(_mapRow).toList(growable: false);
  }

  String _newId() {
    final micros = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final sequence = (_idSequence++).toRadixString(36);
    final salt = _random.nextInt(0x7fffffff).toRadixString(36);
    return 'bm-$micros-$sequence-$salt';
  }

  /// Drift stores DateTime with second precision and reads it back as a local
  /// DateTime; normalizing here keeps the entry returned by [add] equal to the
  /// one a later query reads from the database.
  static DateTime _wholeSecond(DateTime value) {
    final local = value.toLocal();
    return DateTime.fromMillisecondsSinceEpoch(
      (local.millisecondsSinceEpoch ~/ 1000) * 1000,
    );
  }
}
