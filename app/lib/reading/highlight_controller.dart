import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../data/chapter_catalog_repository.dart';
import '../data/highlight_repository.dart';
import '../models/document.dart';

/// Extracts the selected original text for an excerpt.
///
/// Positions are paragraph-relative UTF-16 offsets. Offsets outside the
/// paragraph are clamped; a range that covers no character yields `''`.
/// Cross-paragraph excerpts keep the paragraph separator as `\n`.
String excerptForRange(ParsedChapter chapter, HighlightRange range) {
  if (range.isEmpty || !range.isValid) return '';
  final startBlock = _textBlockAt(chapter, range.startParagraph);
  final endBlock = _textBlockAt(chapter, range.endParagraph);
  if (startBlock == null || endBlock == null) return '';
  final startOffset = range.startOffset.clamp(0, startBlock.text.length);
  final endOffset = range.endOffset.clamp(0, endBlock.text.length);
  if (range.startParagraph == range.endParagraph) {
    if (endOffset <= startOffset) return '';
    return startBlock.text.substring(startOffset, endOffset);
  }
  final buffer = StringBuffer(startBlock.text.substring(startOffset));
  for (final block in chapter.textBlocks) {
    if (block.paragraphIndex > range.startParagraph &&
        block.paragraphIndex < range.endParagraph) {
      buffer
        ..write('\n')
        ..write(block.text);
    }
  }
  buffer
    ..write('\n')
    ..write(endBlock.text.substring(0, endOffset));
  return buffer.toString();
}

DocumentBlock? _textBlockAt(ParsedChapter chapter, int paragraphIndex) {
  for (final block in chapter.textBlocks) {
    if (block.paragraphIndex == paragraphIndex) return block;
  }
  return null;
}

void _validateRangeInChapter(ParsedChapter chapter, HighlightRange range) {
  if (!range.isValid) {
    throw ArgumentError.value(range, 'range', '高亮范围必须是非负且有序的段落/偏移位置');
  }
  if (range.isEmpty) {
    throw ArgumentError.value(range, 'range', '高亮范围不能为空');
  }
  final startBlock = _textBlockAt(chapter, range.startParagraph);
  final endBlock = _textBlockAt(chapter, range.endParagraph);
  if (startBlock == null || endBlock == null) {
    throw ArgumentError.value(range, 'range', '高亮段落不在当前章节的文本块中');
  }
  if (range.startOffset > startBlock.text.length ||
      range.endOffset > endBlock.text.length) {
    throw ArgumentError.value(range, 'range', '高亮偏移超出了段落长度');
  }
}

/// Holds the highlights of the book currently open in the reader.
///
/// The controller listens to the `chapter` and `highlight` tables, resolves
/// each row's chapter primary key to the chapter's reading index, and exposes
/// the highlights grouped by chapter index. Writing a highlight always goes
/// through [ChapterCatalogRepository.ensureChapter] so the stored
/// `chapter_id` is the authoritative `chapter.id` (never a raw provider id).
class HighlightController extends ChangeNotifier {
  HighlightController({
    required this.repository,
    required this.source,
    ChapterCatalogRepository? catalog,
    this.style = HighlightStyle.highlight,
  }) : _catalog = catalog ?? ChapterCatalogRepository(repository.db) {
    _chapterSubscription = _watchChapters().listen(_onChapters);
    _highlightSubscription = repository
        .watchForBook(source.bookId)
        .listen(_onHighlights);
  }

  final HighlightRepository repository;
  final DocumentSource source;

  /// The only style written by this controller. T3.8 uses a single theme
  /// colour; `underline` remains supported by the repository and renderer.
  final HighlightStyle style;

  final ChapterCatalogRepository _catalog;

  StreamSubscription<List<Chapter>>? _chapterSubscription;
  StreamSubscription<List<Highlight>>? _highlightSubscription;
  bool _disposed = false;

  List<Highlight> _highlights = const [];
  Map<String, int> _chapterIndexByDatabaseId = const {};
  Map<int, List<Highlight>> _byChapterIndex = const {};

  Stream<List<Chapter>> _watchChapters() {
    final query = repository.db.select(repository.db.chapters)
      ..where((table) => table.bookId.equals(source.bookId));
    return query.watch();
  }

  void _onChapters(List<Chapter> rows) {
    if (_disposed) return;
    _chapterIndexByDatabaseId = {
      for (final row in rows) row.id: row.chapterIndex,
    };
    _regroup();
    notifyListeners();
  }

  void _onHighlights(List<Highlight> rows) {
    if (_disposed) return;
    _highlights = rows;
    _regroup();
    notifyListeners();
  }

  void _regroup() {
    final grouped = <int, List<Highlight>>{};
    for (final highlight in _highlights) {
      final chapterIndex = _chapterIndexByDatabaseId[highlight.chapterId];
      if (chapterIndex == null) continue;
      grouped.putIfAbsent(chapterIndex, () => <Highlight>[]).add(highlight);
    }
    for (final list in grouped.values) {
      list.sort(_compareHighlights);
    }
    _byChapterIndex = grouped;
  }

  static int _compareHighlights(Highlight a, Highlight b) {
    final start = HighlightRange.comparePosition(
      a.startParagraph,
      a.startOffset,
      b.startParagraph,
      b.startOffset,
    );
    if (start != 0) return start;
    final end = HighlightRange.comparePosition(
      a.endParagraph,
      a.endOffset,
      b.endParagraph,
      b.endOffset,
    );
    if (end != 0) return end;
    final created = a.createdAt.compareTo(b.createdAt);
    if (created != 0) return created;
    return a.id.compareTo(b.id);
  }

  /// Highlights of [chapterIndex] in reading order. Rows whose `chapterId`
  /// has no chapter row of this book yet are not returned; they appear once
  /// the chapter catalog emits the matching row.
  List<Highlight> highlightsForChapter(int chapterIndex) =>
      List.unmodifiable(_byChapterIndex[chapterIndex] ?? const <Highlight>[]);

  /// First stored highlight overlapping [range] in [chapterIndex], if any.
  Highlight? highlightOverlapping(int chapterIndex, HighlightRange range) {
    for (final highlight
        in _byChapterIndex[chapterIndex] ?? const <Highlight>[]) {
      if (highlight.range.overlaps(range)) return highlight;
    }
    return null;
  }

  /// Highlights [range] in [chapterIndex], or cancels the highlight(s)
  /// already overlapping it.
  ///
  /// The range is validated against the chapter text; [source.loadChapter]
  /// supplies the original paragraph texts. The write resolves the chapter id
  /// through [ChapterCatalogRepository.ensureChapter] before touching the
  /// database, so the foreign key is always valid and belongs to this book.
  Future<HighlightToggleResult> toggleAt({
    required int chapterIndex,
    required HighlightRange range,
  }) async {
    if (chapterIndex < 0 || chapterIndex >= source.chapters.length) {
      throw RangeError.index(chapterIndex, source.chapters, 'chapterIndex');
    }
    final chapter = await source.loadChapter(chapterIndex);
    _validateRangeInChapter(chapter, range);
    final chapterId = await _catalog.ensureChapter(
      source.bookId,
      source.chapters[chapterIndex],
    );
    final draft = HighlightDraft(
      bookId: source.bookId,
      chapterId: chapterId,
      range: range,
      excerpt: excerptForRange(chapter, range),
      style: style,
    );
    return repository.toggle(draft);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_chapterSubscription?.cancel());
    unawaited(_highlightSubscription?.cancel());
    _chapterSubscription = null;
    _highlightSubscription = null;
    super.dispose();
  }
}
