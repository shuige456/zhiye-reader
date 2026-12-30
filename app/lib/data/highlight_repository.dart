import 'dart:math';

import 'package:drift/drift.dart';

import 'app_database.dart';

/// A half-open text range inside one chapter: `[start, end)`.
///
/// A position is a `(paragraph, offset)` pair. Paragraphs are the zero-based
/// `DocumentBlock.paragraphIndex` values of text blocks; offsets are UTF-16
/// code-unit offsets inside that paragraph's display text. When the range
/// spans paragraphs, only the start paragraph's tail and the end paragraph's
/// head carry characters; every paragraph in between is covered completely.
///
/// The range is expressed against the chapter's original paragraph text, not
/// against lines or pixels, so it survives page/line reflow.
class HighlightRange {
  const HighlightRange({
    required this.startParagraph,
    required this.startOffset,
    required this.endParagraph,
    required this.endOffset,
  });

  final int startParagraph;
  final int startOffset;
  final int endParagraph;
  final int endOffset;

  /// Non-negative positions in non-decreasing order.
  bool get isValid =>
      startParagraph >= 0 &&
      startOffset >= 0 &&
      endParagraph >= 0 &&
      endOffset >= 0 &&
      comparePosition(startParagraph, startOffset, endParagraph, endOffset) <=
          0;

  /// True when the range selects no character at all.
  bool get isEmpty =>
      startParagraph == endParagraph && startOffset == endOffset;

  bool get isCrossParagraph => endParagraph > startParagraph;

  /// Lexicographic comparison of two paragraph positions.
  static int comparePosition(int p1, int o1, int p2, int o2) {
    if (p1 != p2) return p1 < p2 ? -1 : 1;
    return o1.compareTo(o2);
  }

  int compareTo(HighlightRange other) {
    final start = comparePosition(
      startParagraph,
      startOffset,
      other.startParagraph,
      other.startOffset,
    );
    if (start != 0) return start;
    return comparePosition(
      endParagraph,
      endOffset,
      other.endParagraph,
      other.endOffset,
    );
  }

  /// Half-open overlap: touching at one boundary is not an overlap.
  bool overlaps(HighlightRange other) =>
      comparePosition(
            startParagraph,
            startOffset,
            other.endParagraph,
            other.endOffset,
          ) <
          0 &&
      comparePosition(
            other.startParagraph,
            other.startOffset,
            endParagraph,
            endOffset,
          ) <
          0;

  /// True when this range contains [other] completely.
  bool contains(HighlightRange other) =>
      comparePosition(
            startParagraph,
            startOffset,
            other.startParagraph,
            other.startOffset,
          ) <=
          0 &&
      comparePosition(
            other.endParagraph,
            other.endOffset,
            endParagraph,
            endOffset,
          ) <=
          0;

  bool sameSpan(HighlightRange other) =>
      startParagraph == other.startParagraph &&
      startOffset == other.startOffset &&
      endParagraph == other.endParagraph &&
      endOffset == other.endOffset;

  /// Smallest range covering both this range and [other].
  HighlightRange merge(HighlightRange other) {
    final takeOtherStart =
        comparePosition(
          other.startParagraph,
          other.startOffset,
          startParagraph,
          startOffset,
        ) <
        0;
    final takeOtherEnd =
        comparePosition(
          other.endParagraph,
          other.endOffset,
          endParagraph,
          endOffset,
        ) >
        0;
    return HighlightRange(
      startParagraph: takeOtherStart ? other.startParagraph : startParagraph,
      startOffset: takeOtherStart ? other.startOffset : startOffset,
      endParagraph: takeOtherEnd ? other.endParagraph : endParagraph,
      endOffset: takeOtherEnd ? other.endOffset : endOffset,
    );
  }

  @override
  bool operator ==(Object other) => other is HighlightRange && sameSpan(other);

  @override
  int get hashCode =>
      Object.hash(startParagraph, startOffset, endParagraph, endOffset);

  @override
  String toString() =>
      'HighlightRange($startParagraph:$startOffset-$endParagraph:$endOffset)';
}

/// The durable range of a stored `highlight` row.
extension HighlightRowRange on Highlight {
  HighlightRange get range => HighlightRange(
    startParagraph: startParagraph,
    startOffset: startOffset,
    endParagraph: endParagraph,
    endOffset: endOffset,
  );
}

/// Everything needed to create one highlight row.
class HighlightDraft {
  const HighlightDraft({
    required this.bookId,
    required this.chapterId,
    required this.range,
    this.excerpt = '',
    this.style = HighlightStyle.highlight,
  });

  final String bookId;

  /// The `chapter.id` primary key, never a source/provider chapter id.
  final String chapterId;
  final HighlightRange range;
  final String excerpt;
  final HighlightStyle style;
}

/// Outcome of [HighlightRepository.toggle].
class HighlightToggleResult {
  const HighlightToggleResult._({this.added, this.removed = const []});

  /// The row created by the toggle, or null when existing rows were removed.
  final Highlight? added;

  /// Rows that were cancelled by the toggle (usually exactly one).
  final List<Highlight> removed;

  bool get isActive => added != null;
  bool get changed => added != null || removed.isNotEmpty;
}

/// Single-colour highlight persistence over the existing `highlight` table.
///
/// Only `highlight` and `underline` styles are stored; there is no note,
/// annotation, colour or tag column and this repository never writes one.
/// Rows are always filtered by both `bookId` and `chapterId`, so a stray row
/// from another chapter/book can never be matched or cancelled.
class HighlightRepository {
  HighlightRepository(this.db);

  final AppDatabase db;
  final Random _random = Random();
  static int _idSequence = 0;

  SimpleSelectStatement<$HighlightsTable, Highlight> _selectForChapter(
    String bookId,
    String chapterId,
  ) {
    return db.select(db.highlights)
      ..where(
        (table) =>
            table.bookId.equals(bookId) & table.chapterId.equals(chapterId),
      )
      ..orderBy([
        (table) => OrderingTerm.asc(table.startParagraph),
        (table) => OrderingTerm.asc(table.startOffset),
        (table) => OrderingTerm.asc(table.endParagraph),
        (table) => OrderingTerm.asc(table.endOffset),
        (table) => OrderingTerm.asc(table.createdAt),
        (table) => OrderingTerm.asc(table.id),
      ]);
  }

  SimpleSelectStatement<$HighlightsTable, Highlight> _selectForBook(
    String bookId,
  ) {
    return db.select(db.highlights)
      ..where((table) => table.bookId.equals(bookId))
      ..orderBy([
        (table) => OrderingTerm.asc(table.chapterId),
        (table) => OrderingTerm.asc(table.startParagraph),
        (table) => OrderingTerm.asc(table.startOffset),
        (table) => OrderingTerm.asc(table.endParagraph),
        (table) => OrderingTerm.asc(table.endOffset),
        (table) => OrderingTerm.asc(table.createdAt),
        (table) => OrderingTerm.asc(table.id),
      ]);
  }

  /// Live highlights of one chapter, in reading order.
  Stream<List<Highlight>> watchForChapter(String bookId, String chapterId) =>
      _selectForChapter(bookId, chapterId).watch();

  /// Live highlights of a whole book, ordered by chapter id then position.
  /// Callers that need chapter reading order should group by `chapterId`
  /// through the `chapter` table (see `HighlightController`).
  Stream<List<Highlight>> watchForBook(String bookId) =>
      _selectForBook(bookId).watch();

  Future<List<Highlight>> listForChapter(String bookId, String chapterId) =>
      _selectForChapter(bookId, chapterId).get();

  Future<List<Highlight>> listForBook(String bookId) =>
      _selectForBook(bookId).get();

  Future<Highlight?> findById(String id) {
    return (db.select(
      db.highlights,
    )..where((table) => table.id.equals(id))).getSingleOrNull();
  }

  /// Stored highlights of [bookId]/[chapterId] that overlap [range].
  ///
  /// Overlap is half-open: a highlight ending exactly where [range] starts
  /// (or starting exactly where it ends) is not reported.
  Future<List<Highlight>> overlapping(
    String bookId,
    String chapterId,
    HighlightRange range,
  ) async {
    final rows = await _selectForChapter(bookId, chapterId).get();
    return rows.where((row) => row.range.overlaps(range)).toList();
  }

  /// Inserts [draft] as a new row without touching existing highlights.
  ///
  /// Throws [ArgumentError] when the range is invalid/empty or when the
  /// chapter row does not exist for [HighlightDraft.bookId]. The chapter row
  /// must be created beforehand (for example through
  /// `ChapterCatalogRepository.ensureChapter`); this repository never inserts
  /// chapter rows.
  Future<Highlight> add(HighlightDraft draft) async {
    _validateDraft(draft);
    return db.transaction(() async {
      await _ensureChapterOwnedByBook(draft.bookId, draft.chapterId);
      final highlight = _newRow(draft);
      await db.into(db.highlights).insert(highlight);
      return highlight;
    });
  }

  /// Highlights [draft.range], or cancels the highlight(s) already covering
  /// that text.
  ///
  /// * No overlapping highlight in the same book/chapter: inserts one row and
  ///   returns it in [HighlightToggleResult.added].
  /// * One or more overlapping highlights: deletes all of them and returns
  ///   them in [HighlightToggleResult.removed]; nothing is inserted. This is
  ///   the G3 "long-press highlighted text again to cancel" path.
  /// * Invalid/empty range or a chapter that does not belong to the book:
  ///   throws [ArgumentError] and writes nothing.
  Future<HighlightToggleResult> toggle(HighlightDraft draft) async {
    _validateDraft(draft);
    return db.transaction(() async {
      await _ensureChapterOwnedByBook(draft.bookId, draft.chapterId);
      final rows = await _selectForChapter(draft.bookId, draft.chapterId).get();
      final hits = rows
          .where((row) => row.range.overlaps(draft.range))
          .toList(growable: false);
      if (hits.isNotEmpty) {
        final ids = hits.map((row) => row.id).toList(growable: false);
        await (db.delete(
          db.highlights,
        )..where((table) => table.id.isIn(ids))).go();
        return HighlightToggleResult._(removed: hits);
      }
      final highlight = _newRow(draft);
      await db.into(db.highlights).insert(highlight);
      return HighlightToggleResult._(added: highlight);
    });
  }

  /// Deletes every highlight in the same book/chapter that overlaps [range]
  /// and returns the removed rows.
  Future<List<Highlight>> removeOverlaps(
    String bookId,
    String chapterId,
    HighlightRange range,
  ) async {
    return db.transaction(() async {
      final rows = await _selectForChapter(bookId, chapterId).get();
      final hits = rows
          .where((row) => row.range.overlaps(range))
          .toList(growable: false);
      if (hits.isEmpty) return const <Highlight>[];
      final ids = hits.map((row) => row.id).toList(growable: false);
      await (db.delete(
        db.highlights,
      )..where((table) => table.id.isIn(ids))).go();
      return hits;
    });
  }

  /// Deletes the highlight [id]. Returns true when a row was removed.
  /// Removing an id that is already gone is a harmless no-op.
  Future<bool> remove(String id) async {
    final count = await (db.delete(
      db.highlights,
    )..where((table) => table.id.equals(id))).go();
    return count > 0;
  }

  void _validateDraft(HighlightDraft draft) {
    final range = draft.range;
    if (!range.isValid) {
      throw ArgumentError.value(range, 'range', '高亮范围必须是非负且有序的段落/偏移位置');
    }
    if (range.isEmpty) {
      throw ArgumentError.value(range, 'range', '高亮范围不能为空');
    }
    if (draft.bookId.isEmpty) {
      throw ArgumentError.value(draft.bookId, 'bookId', 'bookId 不能为空');
    }
    if (draft.chapterId.isEmpty) {
      throw ArgumentError.value(draft.chapterId, 'chapterId', 'chapterId 不能为空');
    }
  }

  Future<void> _ensureChapterOwnedByBook(
    String bookId,
    String chapterId,
  ) async {
    final chapter =
        await (db.select(db.chapters)..where(
              (table) =>
                  table.id.equals(chapterId) & table.bookId.equals(bookId),
            ))
            .getSingleOrNull();
    if (chapter == null) {
      throw ArgumentError.value(
        chapterId,
        'chapterId',
        '章节不存在或不属于书籍 $bookId，无法保存高亮',
      );
    }
  }

  Highlight _newRow(HighlightDraft draft) {
    // Drift maps `dateTime()` columns to unix seconds and materialises rows
    // in local time. Building the same representation here keeps the row
    // returned by [add]/[toggle] equal to the one later read from the table.
    final now = DateTime.now();
    final createdAt = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute,
      now.second,
    );
    return Highlight(
      id: _newId(),
      bookId: draft.bookId,
      chapterId: draft.chapterId,
      startParagraph: draft.range.startParagraph,
      startOffset: draft.range.startOffset,
      endParagraph: draft.range.endParagraph,
      endOffset: draft.range.endOffset,
      excerpt: draft.excerpt,
      style: draft.style,
      // Whole seconds keep SQLite round-trips deterministic for equality.
      createdAt: createdAt,
    );
  }

  String _newId() {
    final time = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final seq = (_idSequence++).toRadixString(16);
    final random = List.generate(
      6,
      (_) => _random.nextInt(0x10000).toRadixString(16).padLeft(4, '0'),
    ).join();
    return 'hl-$time-$seq-$random';
  }
}
