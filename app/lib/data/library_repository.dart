import 'package:drift/drift.dart';

import '../models/reading_progress.dart';
import '../models/shelf_entry.dart';
import 'app_database.dart';

/// Local library reads/writes. No network, no account, no remote source.
class LibraryRepository {
  LibraryRepository(this.db);

  final AppDatabase db;

  static const progressKeyPrefix = 'reading.progress.';

  static String progressKeyFor(String bookId) => '$progressKeyPrefix$bookId';

  Stream<List<Book>> watchBooks() {
    final query = db.select(db.books)
      ..orderBy([(table) => OrderingTerm.desc(table.addedAt)]);
    return query.watch();
  }

  /// Reactive shelf: recently opened books first, with saved reading progress.
  ///
  /// Progress snapshots live in the key-value settings table, so the shelf must
  /// watch both tables. A reader can keep updating progress while the shelf is
  /// still mounted underneath it; watching only [Books] would leave the
  /// "continue reading" card showing a stale percentage until the next open.
  Stream<List<ShelfEntry>> watchShelfEntries() {
    // One joined query keeps this a single drift subscription: drift then
    // handles invalidation from both tables and the stream tears down with the
    // same one-timer lifecycle as the previous books-only watcher.
    final query = db.select(db.books).join([
      leftOuterJoin(
        db.settings,
        db.settings.key.equalsExp(
          CustomExpression<String>(
            "'$progressKeyPrefix' || "
            '${db.books.actualTableName}.${db.books.id.name}',
          ),
        ),
      ),
    ]);
    return query.watch().map((rows) {
      final entries = rows
          .map(
            (row) => ShelfEntry(
              book: row.readTable(db.books),
              progress: switch (row.readTableOrNull(db.settings)) {
                null => null,
                final setting => ReadingProgress.tryParse(setting.valueJson),
              },
            ),
          )
          .toList();
      entries.sort(compareShelfEntries);
      return entries;
    });
  }

  /// Saves the small, shelf-facing reading snapshot atomically as one setting.
  ///
  /// The long-form position table is intentionally not written here yet; T2.5
  /// only guarantees the last known page/chapter and percentage survive.
  Future<void> saveReadingProgress(
    String bookId,
    ReadingProgress progress,
  ) async {
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: progressKeyFor(bookId),
            valueJson: progress.toJsonString(),
          ),
        );
  }

  Future<Map<String, ReadingProgress>> readProgressFor(
    Iterable<String> bookIds,
  ) async {
    final ids = bookIds.toList(growable: false);
    if (ids.isEmpty) return const {};
    final keys = ids.map(progressKeyFor).toList(growable: false);
    final rows = await (db.select(
      db.settings,
    )..where((table) => table.key.isIn(keys))).get();
    final parsed = <String, ReadingProgress>{};
    for (final row in rows) {
      final bookId = row.key.substring(progressKeyPrefix.length);
      final value = ReadingProgress.tryParse(row.valueJson);
      if (value != null) parsed[bookId] = value;
    }
    return parsed;
  }

  Future<Book?> findBookById(String id) {
    return (db.select(
      db.books,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  Future<Book?> findBookByHash(String hash) {
    return (db.select(
      db.books,
    )..where((t) => t.fileHash.equals(hash))).getSingleOrNull();
  }

  Future<Book> addImportedBook(BooksCompanion entry) {
    return db.into(db.books).insertReturning(entry);
  }

  Future<List<Chapter>> chaptersOf(String bookId) {
    final query = db.select(db.chapters)
      ..where((t) => t.bookId.equals(bookId))
      ..orderBy([(t) => OrderingTerm.asc(t.chapterIndex)]);
    return query.get();
  }

  Future<int> chapterCount(String bookId) async {
    final count = db.chapters.id.count();
    final query = db.selectOnly(db.chapters)
      ..addColumns([count])
      ..where(db.chapters.bookId.equals(bookId));
    return (await query.getSingle()).read(count) ?? 0;
  }

  Future<void> replaceChapters(
    String bookId,
    List<ChaptersCompanion> chapters,
  ) async {
    await db.transaction(() async {
      await (db.delete(
        db.chapters,
      )..where((t) => t.bookId.equals(bookId))).go();
      if (chapters.isNotEmpty) {
        await db.batch((batch) => batch.insertAll(db.chapters, chapters));
      }
    });
  }

  Future<void> updateBookMetadata(
    String bookId, {
    String? title,
    String? author,
    String? coverPath,
  }) {
    return (db.update(db.books)..where((t) => t.id.equals(bookId))).write(
      BooksCompanion(
        title: title == null ? const Value.absent() : Value(title),
        author: author == null ? const Value.absent() : Value(author),
        coverPath: coverPath == null ? const Value.absent() : Value(coverPath),
      ),
    );
  }

  Future<void> touchLastOpened(String bookId, DateTime at) {
    return (db.update(db.books)..where((t) => t.id.equals(bookId))).write(
      BooksCompanion(lastOpenedAt: Value(at.toUtc())),
    );
  }

  /// Removes a book from the shelf without touching any file on disk.
  ///
  /// Chapters, saved position, bookmarks and highlights are removed by the
  /// schema's cascading foreign keys. The reading-progress snapshot lives in
  /// the settings table, so it is cleared explicitly in the same transaction.
  Future<void> removeFromShelf(String bookId) {
    return db.transaction(() async {
      await (db.delete(db.books)..where((t) => t.id.equals(bookId))).go();
      await (db.delete(
        db.settings,
      )..where((t) => t.key.equals(progressKeyFor(bookId)))).go();
    });
  }
}
