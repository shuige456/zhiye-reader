import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../models/document.dart';
import 'app_database.dart';

const int _maxChapterIdLength = 64;
const int _maxChapterTitleLength = 512;
const String _fallbackChapterTitle = '未命名章节';

/// Maps a document-source chapter id to a value accepted by `chapter.id`.
///
/// * Empty ids are rejected with an [ArgumentError]: a chapter row cannot have
///   an empty primary key.
/// * Ids of at most [ChapterCatalogRepository.maxChapterIdLength] UTF-16 code
///   units are returned unchanged, so callers can keep using the source id
///   directly.
/// * Longer ids are replaced by the SHA-256 hex digest of their UTF-8 bytes
///   (exactly 64 characters). The mapping is deterministic across runs and
///   never truncates two ids to the same prefix.
///
/// This is a pure length mapping only. When two books expose the same short
/// source id (for example PDFs both use `page-1`), the chapter table's global
/// primary key forces [ChapterCatalogRepository.ensureChapter] to derive a
/// book-scoped id for the later book. Callers writing foreign keys should use
/// the value returned by [ChapterCatalogRepository.ensureChapter] as the
/// authoritative chapter id.
String effectiveChapterId(String sourceId) => _effectiveChapterId(sourceId);

/// Persists the chapter catalog that bookmarks, highlights and positions point
/// at through `chapter_id`.
///
/// Document sources own chapter metadata ([DocumentChapterInfo]) and are
/// immutable files; the database only needs a lightweight, stable row per
/// chapter. This repository reconciles those rows without rebuilding the
/// catalog: existing rows are updated in place (keeping their rowid and all
/// foreign keys intact), rows that disappeared from the source are retained,
/// and the full pass runs in one transaction with a bulk [Batch].
class ChapterCatalogRepository {
  ChapterCatalogRepository(this.db);

  final AppDatabase db;

  /// Maximum length of `chapter.id` enforced by the schema.
  static const int maxChapterIdLength = _maxChapterIdLength;

  /// Maximum length of `chapter.title` enforced by the schema.
  static const int maxChapterTitleLength = _maxChapterTitleLength;

  /// Title stored when the source exposes an empty or whitespace-only title.
  static const String fallbackChapterTitle = _fallbackChapterTitle;

  /// See the top-level [effectiveChapterId].
  static String effectiveChapterId(String sourceId) =>
      _effectiveChapterId(sourceId);

  /// Ensures one row per source chapter for [bookId].
  ///
  /// The book row must already exist. The pass is idempotent: when nothing
  /// changed it performs reads only. Existing rows are matched by effective
  /// chapter id and updated in place when title, character count or chapter
  /// order changed. Their `content` and any bookmark, highlight or position
  /// rows referencing them are left untouched.
  ///
  /// Source ids that collide across books are mapped to a deterministic
  /// book-scoped id for the second book instead of taking over the first
  /// book's row.
  ///
  /// If the source contains duplicate chapter indexes or duplicate ids, the
  /// last entry wins (the catalog cannot hold both under the schema's unique
  /// constraints).
  Future<void> ensureFromSource(
    String bookId,
    Iterable<DocumentChapterInfo> chapters,
  ) async {
    final desired = _normalizeDesired(chapters);
    await db.transaction(() async {
      await _requireBook(bookId);
      if (desired.isEmpty) return;
      await _reconcile(bookId, desired);
    });
  }

  /// Ensures [chapter] exists for [bookId] and returns its chapter-table id.
  ///
  /// Use the returned value as `chapter_id` when writing bookmarks, highlights
  /// or positions. It equals `effectiveChapterId(chapter.id)` for ordinary
  /// short ids and deterministic hashes for oversized or cross-book-colliding
  /// ids.
  Future<String> ensureChapter(
    String bookId,
    DocumentChapterInfo chapter,
  ) async {
    final desired = _normalizeDesired([chapter]);
    await db.transaction(() async {
      await _requireBook(bookId);
      await _reconcile(bookId, desired);
    });
    return desired.single.id;
  }

  Future<void> _requireBook(String bookId) async {
    final book = await (db.select(
      db.books,
    )..where((table) => table.id.equals(bookId))).getSingleOrNull();
    if (book == null) {
      throw StateError(
        'Book "$bookId" must exist before ensuring its chapter catalog.',
      );
    }
  }

  Future<void> _reconcile(String bookId, List<_DesiredChapter> desired) async {
    final existing = await (db.select(
      db.chapters,
    )..where((table) => table.bookId.equals(bookId))).get();
    final existingById = <String, Chapter>{
      for (final row in existing) row.id: row,
    };

    await _resolveCollisions(bookId, desired, existingById);

    final desiredById = <String, _DesiredChapter>{};
    for (final entry in desired) {
      if (desiredById.containsKey(entry.id)) {
        throw StateError(
          'Chapter id "${entry.id}" is ambiguous for book "$bookId" after '
          'normalization; the document source must not map two chapters to '
          'the same id.',
        );
      }
      desiredById[entry.id] = entry;
    }

    final desiredIndexes = <int>{for (final entry in desired) entry.index};
    var highestIndex = -1;
    for (final row in existing) {
      if (row.chapterIndex > highestIndex) highestIndex = row.chapterIndex;
    }
    for (final entry in desired) {
      if (entry.index > highestIndex) highestIndex = entry.index;
    }

    // Every existing row gets a final position. Rows still present in the
    // source take their new metadata; stale rows keep their position unless a
    // source chapter claims that index, in which case they are parked beyond
    // the active catalog so their foreign keys stay valid.
    final targets = <String, _RowTarget>{};
    var nextTailIndex = highestIndex + 1;
    for (final row in existing) {
      final wanted = desiredById[row.id];
      if (wanted != null) {
        targets[row.id] = _RowTarget(
          index: wanted.index,
          title: wanted.title,
          charCount: wanted.charCount ?? row.charCount,
        );
      } else if (desiredIndexes.contains(row.chapterIndex)) {
        targets[row.id] = _RowTarget(
          index: nextTailIndex++,
          title: row.title,
          charCount: row.charCount,
        );
      } else {
        targets[row.id] = _RowTarget(
          index: row.chapterIndex,
          title: row.title,
          charCount: row.charCount,
        );
      }
    }

    final movers = <Chapter>[];
    final metadataUpdates = <Chapter>[];
    for (final row in existing) {
      final target = targets[row.id]!;
      if (target.index != row.chapterIndex) {
        movers.add(row);
      } else if (target.title != row.title ||
          target.charCount != row.charCount) {
        metadataUpdates.add(row);
      }
    }
    final inserts = desired
        .where((entry) => !existingById.containsKey(entry.id))
        .toList(growable: false);

    if (movers.isEmpty && metadataUpdates.isEmpty && inserts.isEmpty) return;

    // Phase 1: move every row whose index changes to a unique temporary index
    // above all active and parked indexes. This breaks the cycles and chains
    // that a direct reorder would hit on UNIQUE(book_id, chapter_index).
    var nextTempIndex = nextTailIndex;
    final temporaryIndexes = <String, int>{
      for (final row in movers) row.id: nextTempIndex++,
    };
    if (movers.isNotEmpty) {
      await db.batch((batch) {
        for (final row in movers) {
          batch.update(
            db.chapters,
            ChaptersCompanion(chapterIndex: Value(temporaryIndexes[row.id]!)),
            where: (table) => table.id.equals(row.id),
          );
        }
      });
    }

    // Phase 2: place movers at their final index with updated metadata, patch
    // metadata-only rows, and insert brand-new chapters. All statements reuse
    // prepared statements through a single batch inside the transaction.
    await db.batch((batch) {
      for (final row in movers) {
        final target = targets[row.id]!;
        batch.update(
          db.chapters,
          ChaptersCompanion(
            chapterIndex: Value(target.index),
            title: Value(target.title),
            charCount: Value(target.charCount),
          ),
          where: (table) => table.id.equals(row.id),
        );
      }
      for (final row in metadataUpdates) {
        final target = targets[row.id]!;
        batch.update(
          db.chapters,
          ChaptersCompanion(
            title: Value(target.title),
            charCount: Value(target.charCount),
          ),
          where: (table) => table.id.equals(row.id),
        );
      }
      for (final entry in inserts) {
        batch.insert(
          db.chapters,
          ChaptersCompanion.insert(
            id: entry.id,
            bookId: bookId,
            chapterIndex: entry.index,
            title: entry.title,
            // The catalog never stores chapter bodies. Content is filled in
            // later by whatever loads the chapter, if anything.
            content: '',
            charCount: entry.charCount ?? 0,
          ),
        );
      }
    });
  }

  /// Assigns a final, globally unique-looking chapter id to each entry.
  ///
  /// The source id is used verbatim unless it is already owned by another
  /// book. In that case (or when this book previously had to fall back to the
  /// scoped id) a deterministic SHA-256 of `bookId + NUL + baseId` is used.
  Future<void> _resolveCollisions(
    String bookId,
    List<_DesiredChapter> desired,
    Map<String, Chapter> existingById,
  ) async {
    final baseIds = <String>{for (final entry in desired) entry.id};
    final maybeForeign = baseIds
        .where((id) => !existingById.containsKey(id))
        .toList(growable: false);
    final foreignOwned = <String>{};
    for (final chunk in _chunked(maybeForeign)) {
      final rows = await (db.select(
        db.chapters,
      )..where((table) => table.id.isIn(chunk))).get();
      for (final row in rows) {
        if (row.bookId != bookId) foreignOwned.add(row.id);
      }
    }

    for (final entry in desired) {
      final base = entry.id;
      if (existingById.containsKey(base)) continue;
      final scoped = _scopedChapterId(bookId, base);
      if (!foreignOwned.contains(base)) {
        // The base id is free. Keep using a previously issued scoped id if we
        // already own one, so ids stay sticky after a collision disappears.
        if (existingById.containsKey(scoped)) entry.id = scoped;
        continue;
      }
      // Another book owns the plain id: never steal or mutate its row.
      if (!existingById.containsKey(scoped)) {
        final foreignScoped = await (db.select(
          db.chapters,
        )..where((table) => table.id.equals(scoped))).get();
        if (foreignScoped.isNotEmpty) {
          throw StateError(
            'Cannot allocate a chapter id for book "$bookId" and source id '
            '"$base": both candidate ids are already in use.',
          );
        }
      }
      entry.id = scoped;
    }
  }
}

final class _DesiredChapter {
  _DesiredChapter({
    required this.id,
    required this.index,
    required this.title,
    required this.charCount,
  });

  /// Effective id; may be replaced by a book-scoped id during reconciliation.
  String id;
  final int index;
  final String title;

  /// Null when the source does not know the count yet; existing rows keep
  /// their stored count in that case and new rows store zero.
  final int? charCount;
}

final class _RowTarget {
  const _RowTarget({
    required this.index,
    required this.title,
    required this.charCount,
  });

  final int index;
  final String title;
  final int charCount;
}

List<_DesiredChapter> _normalizeDesired(
  Iterable<DocumentChapterInfo> chapters,
) {
  final all = <_DesiredChapter>[];
  for (final info in chapters) {
    final id = _effectiveChapterId(info.id);
    if (info.index < 0) {
      throw ArgumentError.value(
        info.index,
        'chapter.index',
        'Chapter index must not be negative (chapter "$id").',
      );
    }
    final rawCount = info.charCount;
    all.add(
      _DesiredChapter(
        id: id,
        index: info.index,
        title: _normalizedTitle(info.title),
        charCount: rawCount == null ? null : (rawCount < 0 ? 0 : rawCount),
      ),
    );
  }
  if (all.length < 2) return all;

  // Last entry wins for both chapter index and effective id so the catalog
  // never tries to violate PRIMARY KEY(id) or UNIQUE(book_id, chapter_index).
  final seenIds = <String>{};
  final seenIndexes = <int>{};
  final kept = <_DesiredChapter>[];
  for (var i = all.length - 1; i >= 0; i--) {
    final entry = all[i];
    if (seenIds.contains(entry.id) || seenIndexes.contains(entry.index)) {
      continue;
    }
    seenIds.add(entry.id);
    seenIndexes.add(entry.index);
    kept.add(entry);
  }
  return kept.reversed.toList(growable: false);
}

String _effectiveChapterId(String sourceId) {
  if (sourceId.isEmpty) {
    throw ArgumentError.value(sourceId, 'sourceId', 'must not be empty');
  }
  if (sourceId.length <= _maxChapterIdLength) return sourceId;
  return _sha256Hex(sourceId);
}

String _scopedChapterId(String bookId, String baseId) =>
    _sha256Hex('$bookId\u0000$baseId');

String _sha256Hex(String value) =>
    sha256.convert(utf8.encode(value)).toString();

String _normalizedTitle(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return _fallbackChapterTitle;
  return _truncateUtf16(trimmed, _maxChapterTitleLength);
}

/// Cuts [value] to at most [maxUnits] UTF-16 code units without leaving a
/// dangling high surrogate behind.
String _truncateUtf16(String value, int maxUnits) {
  if (value.length <= maxUnits) return value;
  var end = maxUnits;
  final last = value.codeUnitAt(end - 1);
  if (last >= 0xD800 && last <= 0xDBFF) end -= 1;
  return value.substring(0, end);
}

Iterable<List<T>> _chunked<T>(List<T> items, {int size = 400}) sync* {
  for (var start = 0; start < items.length; start += size) {
    final end = start + size < items.length ? start + size : items.length;
    yield items.sublist(start, end);
  }
}
