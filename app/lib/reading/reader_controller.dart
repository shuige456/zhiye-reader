import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/document.dart';
import '../models/reader_appearance.dart';
import '../models/reading_anchor.dart';
import '../theme/reader_palette.dart';
import 'chapter_layout.dart';

/// A page destination resolved from a whole-book progress value in `[0, 1]`.
///
/// [pageIndex] is zero-based inside [chapterIndex]. When that chapter is the
/// one currently laid out, [anchor] points at the first line of the page and
/// [pageCount] is the exact count; otherwise the count is estimated from
/// chapter metadata and [anchor] is null. [chapterFraction] is the
/// resolution-independent position inside the chapter that is re-mapped to a
/// page once the chapter is really laid out.
class ReadingProgressTarget {
  const ReadingProgressTarget({
    required this.progress,
    required this.chapterIndex,
    required this.chapterTitle,
    required this.pageIndex,
    required this.pageCount,
    required this.chapterFraction,
    this.anchor,
  });

  /// Requested whole-book progress, clamped to `[0, 1]`.
  final double progress;
  final int chapterIndex;
  final String chapterTitle;
  final int pageIndex;
  final int pageCount;
  final double chapterFraction;
  final ReadingAnchor? anchor;

  /// Whether the destination was resolved against an actual layout.
  bool get isExact => anchor != null;

  /// Whole-book percentage as shown on the track.
  int get percent => (progress * 100).round();

  @override
  String toString() =>
      'ReadingProgressTarget(progress: $progress, chapterIndex: $chapterIndex, '
      'pageIndex: $pageIndex/$pageCount, chapterFraction: $chapterFraction, '
      'anchor: $anchor)';
}

class _ProgressModel {
  const _ProgressModel({
    required this.pageCounts,
    required this.cumulative,
    required this.totalPages,
  });

  /// Estimated or measured page count per chapter; always at least one.
  final List<int> pageCounts;

  /// Global page slot at which each chapter starts.
  final List<int> cumulative;
  final int totalPages;
}

/// Owns the chapter currently on screen and its derived layout.
///
/// Only the visible chapter is parsed and laid out. A small LRU keeps the
/// previous and next chapters warm so turning to an adjacent chapter does not
/// block on parsing; an app with a huge book still has only O(one chapter +
/// two neighbors) in memory.
class ReaderController extends ChangeNotifier {
  ReaderController({
    required this.source,
    ReaderAppearance? appearance,
    ReadingAnchor initialAnchor = ReadingAnchor.start,
    this.cacheCapacity = 3,
  }) : assert(cacheCapacity >= 3),
       _appearance = appearance ?? const ReaderAppearance(),
       _anchor = ReadingAnchor(
         chapterIndex: initialAnchor.chapterIndex < 0
             ? 0
             : initialAnchor.chapterIndex,
         paragraphIndex: initialAnchor.paragraphIndex < 0
             ? 0
             : initialAnchor.paragraphIndex,
         charOffset: initialAnchor.charOffset < 0
             ? 0
             : initialAnchor.charOffset,
       ) {
    _chapterIndex = _anchor.chapterIndex;
  }

  final DocumentSource source;
  final int cacheCapacity;

  ReaderAppearance _appearance;
  ReadingAnchor _anchor;
  int _chapterIndex = 0;
  ParsedChapter? _chapter;
  ChapterLayout? _layout;
  Size? _viewport;
  int _pageIndex = 0;
  bool _loading = false;
  String? _error;
  bool _disposed = false;
  int _generation = 0;
  int _layoutRevision = 0;
  int _navigationRevision = 0;
  final Map<int, int> _measuredPageCounts = <int, int>{};
  _ProgressModel? _progressModel;
  int _progressModelRevision = -1;
  double? _progressPreviewValue;
  int _progressToken = 0;

  final LinkedHashMap<int, ParsedChapter> _chapterCache = LinkedHashMap();

  ReaderAppearance get appearance => _appearance;
  ReaderPalette get palette => ReaderPalettes.of(_appearance.palette);
  ReadingAnchor get anchor => _anchor;
  ParsedChapter? get chapter => _chapter;
  ChapterLayout? get layout => _layout;
  int get chapterIndex => _chapterIndex;
  int get pageCount => _layout?.pageCount ?? 0;
  int get currentPageIndex => _pageIndex;
  bool get isLoading => _loading;
  String? get error => _error;
  Size? get viewport => _viewport;

  /// Changes whenever geometry is rebuilt; widget surfaces key their page
  /// controllers/scroll state with this so a reflow starts from [anchor].
  int get layoutRevision => _layoutRevision;

  /// Changes for programmatic jumps (never for user scroll reports).
  int get navigationRevision => _navigationRevision;

  Set<int> get cachedChapterIndexes =>
      Set<int>.unmodifiable(_chapterCache.keys.toSet());

  ChapterPage? get currentPage {
    final current = _layout;
    if (current == null || current.pages.isEmpty) return null;
    return current.pages[_pageIndex.clamp(0, current.pageCount - 1).toInt()];
  }

  /// Overall position in [0, 1] for the shelf and progress slider. Percent is
  /// derived from the anchor's page in the current layout, not persisted.
  double get bookProgress {
    final chapterCount = source.chapters.length;
    if (chapterCount == 0) return 0;
    final chapterFraction = pageCount <= 1 ? 0.0 : _pageIndex / (pageCount - 1);
    return ((_chapterIndex + chapterFraction) / chapterCount).clamp(0.0, 1.0);
  }

  int get _lastChapter =>
      source.chapters.isEmpty ? 0 : source.chapters.length - 1;

  /// Whole-book progress in `[0, 1]` weighted by each chapter's page count.
  ///
  /// Unlike [bookProgress], which treats every chapter as equally long, a
  /// chapter with more pages occupies proportionally more of the track, so
  /// passing this value to [resolveProgress] returns the current chapter and
  /// page. The value is the resting position of the current page: `0` on the
  /// first page and `1` on the last page of the last chapter.
  double get pageProgress {
    if (source.chapters.isEmpty) return 0;
    final model = _progressModelFor();
    final total = model.totalPages;
    if (total <= 1) return 0;
    final chapterIndex = _chapterIndex
        .clamp(0, source.chapters.length - 1)
        .toInt();
    final chapterPages = model.pageCounts[chapterIndex];
    final pageIndex = _pageIndex.clamp(0, chapterPages - 1).toInt();
    final slot = model.cumulative[chapterIndex] + pageIndex;
    return (slot / (total - 1)).clamp(0.0, 1.0).toDouble();
  }

  /// Title shown on the progress track while no drag preview is active.
  String get currentChapterTitle {
    final infos = source.chapters;
    if (infos.isEmpty) return '尚无章节';
    final index = _chapterIndex.clamp(0, infos.length - 1).toInt();
    final loaded = _chapter;
    if (index == _chapterIndex &&
        loaded != null &&
        loaded.title.trim().isNotEmpty) {
      return loaded.title;
    }
    final title = infos[index].title;
    return title.trim().isEmpty ? '尚无章节' : title;
  }

  /// Target currently being previewed by a drag, or null when idle.
  ReadingProgressTarget? get progressPreview {
    final value = _progressPreviewValue;
    return value == null ? null : resolveProgress(value);
  }

  double _clampProgress(double value) {
    if (value.isNaN || value <= 0) return 0;
    if (value >= 1) return 1;
    return value;
  }

  int? _knownCharCount(int index, List<DocumentChapterInfo> infos) {
    final declared = infos[index].charCount;
    if (declared != null && declared > 0) return declared;
    final cached = _chapterCache[index];
    final parsed = cached ?? (index == _chapterIndex ? _chapter : null);
    final length = parsed?.plainText.length ?? 0;
    return length > 0 ? length : null;
  }

  /// Builds page weights without parsing any chapter. Chapters that have
  /// already been laid out contribute their real page count; the rest are
  /// estimated from character counts scaled by the measured chars-per-page.
  _ProgressModel _buildProgressModel() {
    final infos = source.chapters;
    final count = infos.length;
    if (count == 0) {
      return const _ProgressModel(
        pageCounts: <int>[],
        cumulative: <int>[],
        totalPages: 0,
      );
    }
    final chars = List<int?>.generate(count, (i) => _knownCharCount(i, infos));
    var measuredChars = 0;
    var measuredPages = 0;
    for (final entry in _measuredPageCounts.entries) {
      if (entry.key < 0 || entry.key >= count) continue;
      final chapterChars = chars[entry.key];
      if (chapterChars != null && entry.value > 0) {
        measuredChars += chapterChars;
        measuredPages += entry.value;
      }
    }
    double? charsPerPage;
    if (measuredChars > 0 && measuredPages > 0) {
      charsPerPage = measuredChars / measuredPages;
    } else {
      // No chapter has been laid out yet (or none has a char count): treat
      // the average known chapter as roughly one page so that shares still
      // follow character counts instead of falling back to equal chapters.
      var knownChars = 0;
      var knownChapters = 0;
      for (final chapterChars in chars) {
        if (chapterChars != null && chapterChars > 0) {
          knownChars += chapterChars;
          knownChapters++;
        }
      }
      if (knownChapters > 0) charsPerPage = knownChars / knownChapters;
    }
    final pages = List<int>.filled(count, 0);
    var knownPageSum = 0;
    var knownPageChapters = 0;
    for (var i = 0; i < count; i++) {
      final measured = _measuredPageCounts[i];
      if (measured != null && measured > 0) {
        pages[i] = measured;
        knownPageSum += measured;
        knownPageChapters++;
        continue;
      }
      final chapterChars = chars[i];
      if (chapterChars != null &&
          chapterChars > 0 &&
          charsPerPage != null &&
          charsPerPage > 0) {
        final estimate = math.max(1, (chapterChars / charsPerPage).round());
        pages[i] = estimate;
        knownPageSum += estimate;
        knownPageChapters++;
      }
    }
    final fallbackPages = knownPageChapters == 0
        ? 1
        : math.max(1, (knownPageSum / knownPageChapters).round());
    final cumulative = List<int>.filled(count, 0);
    var running = 0;
    for (var i = 0; i < count; i++) {
      if (pages[i] <= 0) pages[i] = fallbackPages;
      cumulative[i] = running;
      running += pages[i];
    }
    return _ProgressModel(
      pageCounts: pages,
      cumulative: cumulative,
      totalPages: running,
    );
  }

  _ProgressModel _progressModelFor() {
    final cached = _progressModel;
    if (cached != null && _progressModelRevision == _layoutRevision) {
      return cached;
    }
    final model = _buildProgressModel();
    _progressModel = model;
    _progressModelRevision = _layoutRevision;
    return model;
  }

  /// Resolves whole-book progress to a chapter plus in-chapter page.
  ///
  /// The mapping is a pure computation over already available data: it never
  /// loads a chapter. `0` is the first page of the first chapter, `1` is the
  /// last page of the last chapter, and values outside `[0, 1]` are clamped.
  /// Round-tripping a resting page is lossless:
  /// `resolveProgress(pageProgress)` yields the current page.
  ReadingProgressTarget resolveProgress(double value) {
    final progress = _clampProgress(value);
    final infos = source.chapters;
    if (infos.isEmpty) {
      return ReadingProgressTarget(
        progress: progress,
        chapterIndex: 0,
        chapterTitle: '尚无章节',
        pageIndex: 0,
        pageCount: 0,
        chapterFraction: 0,
      );
    }
    final model = _progressModelFor();
    final total = model.totalPages;
    final chapterCount = infos.length;
    final slot = total <= 1
        ? 0
        : (progress * (total - 1)).round().clamp(0, total - 1).toInt();
    var low = 0;
    var high = chapterCount - 1;
    var chapterIndex = 0;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (model.cumulative[mid] <= slot) {
        chapterIndex = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    final estimateCount = model.pageCounts[chapterIndex];
    final estimatePage = (slot - model.cumulative[chapterIndex])
        .clamp(0, estimateCount - 1)
        .toInt();
    var pageCount = estimateCount;
    var pageIndex = estimatePage;
    var fraction = pageCount <= 1 ? 0.0 : pageIndex / (pageCount - 1);
    ReadingAnchor? anchor;
    if (chapterIndex == _chapterIndex) {
      final current = _layout;
      if (current != null && current.pages.isNotEmpty) {
        pageCount = current.pageCount;
        pageIndex = estimatePage.clamp(0, current.pageCount - 1).toInt();
        fraction = pageCount <= 1 ? 0.0 : pageIndex / (pageCount - 1);
        anchor = current.anchorForPage(pageIndex);
      }
    }
    var title = infos[chapterIndex].title;
    if (chapterIndex == _chapterIndex) {
      final loaded = _chapter?.title;
      if (loaded != null && loaded.trim().isNotEmpty) title = loaded;
    }
    if (title.trim().isEmpty) title = '尚无章节';
    return ReadingProgressTarget(
      progress: progress,
      chapterIndex: chapterIndex,
      chapterTitle: title,
      pageIndex: pageIndex,
      pageCount: pageCount,
      chapterFraction: fraction,
      anchor: anchor,
    );
  }

  /// Shows the destination of [value] without navigating.
  ///
  /// This is synchronous, never parses a chapter, and leaves the anchor,
  /// page index and navigation position untouched until [commitProgress].
  void previewProgress(double value) {
    if (_disposed) return;
    final next = _clampProgress(value);
    if (_progressPreviewValue == next) return;
    _progressPreviewValue = next;
    notifyListeners();
  }

  /// Drops an in-flight drag preview and makes pending commits stale.
  void cancelProgressPreview() {
    if (_disposed) return;
    _progressToken++;
    if (_progressPreviewValue == null) return;
    _progressPreviewValue = null;
    notifyListeners();
  }

  /// Lands on the chapter and page addressed by [value].
  ///
  /// The destination is resolved against the same page-weighted model used by
  /// [resolveProgress]. A different chapter is loaded through the existing
  /// navigation path and the page inside it is placed from [chapterFraction]
  /// once the real layout is known. Only the newest commit is applied: a
  /// superseded load that resolves later is ignored.
  Future<void> commitProgress(double value) async {
    if (_disposed) return;
    final requested = _clampProgress(value);
    final target = resolveProgress(requested);
    final token = ++_progressToken;
    if (source.chapters.isEmpty) {
      _progressPreviewValue = null;
      notifyListeners();
      return;
    }
    final targetChapter = target.chapterIndex
        .clamp(0, source.chapters.length - 1)
        .toInt();
    final staysInChapter = targetChapter == _chapterIndex && _layout != null;
    if (!staysInChapter) {
      _progressPreviewValue = requested;
      notifyListeners();
      await goToChapter(targetChapter);
      if (_disposed || token != _progressToken) return;
    } else if (_loading) {
      // This commit supersedes an earlier in-flight chapter load. Invalidate
      // that load so it cannot replace the chapter we keep on screen.
      _generation++;
      _loading = false;
    }
    final layout = _layout;
    if (layout == null || layout.chapterIndex != target.chapterIndex) {
      _progressPreviewValue = null;
      notifyListeners();
      return;
    }
    final desired = layout.pageCount <= 1
        ? 0
        : (target.chapterFraction * (layout.pageCount - 1))
              .round()
              .clamp(0, layout.pageCount - 1)
              .toInt();
    _progressPreviewValue = null;
    if (desired == _pageIndex) {
      notifyListeners();
    } else {
      _applyProgrammaticPage(desired);
    }
  }

  /// Alias for [commitProgress] named after the whole-book progress value.
  Future<void> goToBookProgress(double value) => commitProgress(value);

  /// Called after the view learns its layout constraints. A same-size rebuild
  /// is a no-op so LayoutBuilder can call this cheaply every frame.
  Future<void> updateViewport(Size size) async {
    if (_disposed) return;
    final safe = Size(
      size.width.isFinite && size.width > 0 ? size.width : 1,
      size.height.isFinite && size.height > 0 ? size.height : 1,
    );
    if (_viewport == safe && (_layout != null || _error != null || _loading)) {
      return;
    }
    if (_viewport != safe) {
      // Every previously laid-out chapter is measured for the old viewport.
      _measuredPageCounts.clear();
      _progressModel = null;
    }
    _viewport = safe;
    if (_chapter == null) {
      await _loadChapter(_chapterIndex, target: _anchor);
      return;
    }
    _repaginate();
    notifyListeners();
  }

  void _remember(int index, ParsedChapter chapter) {
    _chapterCache.remove(index);
    _chapterCache[index] = chapter;
    while (_chapterCache.length > cacheCapacity) {
      // Keep the visible chapter pinned, but still evict the oldest other
      // entry when the visible chapter happens to be the LRU one. This can
      // happen while a jump installs its newly loaded chapter before
      // [_chapterIndex] is updated, or when a neighbor preload settles.
      final oldest = _chapterCache.keys.firstWhere(
        (index) => index != _chapterIndex,
      );
      _chapterCache.remove(oldest);
    }
  }

  ChapterLayout? _layoutFor(ParsedChapter chapter) {
    final viewport = _viewport;
    if (viewport == null) return null;
    final layout = buildChapterLayout(
      chapter: chapter,
      viewport: viewport,
      appearance: _appearance,
    );
    _measuredPageCounts[chapter.index] = layout.pageCount;
    _progressModel = null;
    return layout;
  }

  void _repaginate() {
    final chapter = _chapter;
    if (chapter == null || _viewport == null) {
      _layout = null;
      return;
    }
    final layout = _layoutFor(chapter)!;
    _layout = layout;
    _layoutRevision++;
    _pageIndex = layout.pageIndexForAnchor(_anchor);
  }

  Future<void> _loadChapter(
    int requested, {
    ReadingAnchor? target,
    bool toEnd = false,
  }) async {
    if (_disposed) return;
    if (source.chapters.isEmpty) {
      _loading = false;
      _error = '这本书没有可显示的章节';
      notifyListeners();
      return;
    }
    final targetIndex = requested.clamp(0, _lastChapter).toInt();
    final generation = ++_generation;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      ParsedChapter? chapter = _chapterCache.remove(targetIndex);
      if (chapter != null) {
        _chapterCache[targetIndex] = chapter;
      } else {
        chapter = await source.loadChapter(targetIndex);
        if (_disposed || generation != _generation) return;
        _remember(targetIndex, chapter);
      }
      if (_disposed || generation != _generation) return;
      final requestedAnchor =
          target ?? ReadingAnchor(chapterIndex: targetIndex);
      _chapterIndex = targetIndex;
      _chapter = chapter;
      _anchor = clampAnchorToChapter(
        requestedAnchor.copyWith(chapterIndex: targetIndex),
        chapter,
      );
      final layout = _layoutFor(chapter);
      _layout = layout;
      _layoutRevision++;
      if (layout != null) {
        if (toEnd && layout.pages.isNotEmpty) {
          _pageIndex = layout.pageCount - 1;
          _anchor = layout.anchorForPage(_pageIndex);
        } else {
          _pageIndex = layout.pageIndexForAnchor(_anchor);
        }
      } else {
        _pageIndex = 0;
      }
      _loading = false;
      _navigationRevision++;
      notifyListeners();
      _preloadNeighbors(targetIndex);
    } on ReaderDocumentException catch (caught) {
      if (_disposed || generation != _generation) return;
      _loading = false;
      _error = caught.message;
      notifyListeners();
    } on Object {
      if (_disposed || generation != _generation) return;
      _loading = false;
      _error = '这一章暂时无法显示，请稍后重试';
      notifyListeners();
    }
  }

  void _preloadNeighbors(int index) {
    final generation = _generation;
    for (final neighbor in <int>[index - 1, index + 1]) {
      if (neighbor < 0 ||
          neighbor > _lastChapter ||
          _chapterCache.containsKey(neighbor)) {
        continue;
      }
      unawaited(
        source
            .loadChapter(neighbor)
            .then((chapter) {
              if (_disposed || generation != _generation) return;
              if (!_chapterCache.containsKey(neighbor)) {
                _remember(neighbor, chapter);
              }
            })
            .catchError((Object _) {
              // A failed preload is intentionally silent; navigating to that
              // chapter will retry and surface the localized error there.
            }),
      );
    }
  }

  /// Applies typography, palette, viewport mode, or any combination while
  /// keeping [anchor]. The new page index is derived from that anchor.
  void updateAppearance(ReaderAppearance next) {
    if (_disposed || next == _appearance) return;
    _appearance = next;
    // Text metrics, margins and reading mode all change pagination, so old
    // page measurements no longer describe this chapter.
    _measuredPageCounts.clear();
    _progressModel = null;
    if (_chapter != null && _viewport != null) _repaginate();
    _navigationRevision++;
    notifyListeners();
  }

  /// Jumps to an exact chapter + paragraph + character offset. Used by the
  /// restore path and, later, by TOC and bookmark navigation.
  Future<void> goToAnchor(ReadingAnchor target) async {
    if (_disposed) return;
    if (_chapter != null && _viewport != null) {
      if (target.chapterIndex == _chapterIndex) {
        _anchor = clampAnchorToChapter(target, _chapter!);
        _pageIndex = _layout?.pageIndexForAnchor(_anchor) ?? 0;
        _navigationRevision++;
        notifyListeners();
        return;
      }
      final loaded = _chapterCache[target.chapterIndex];
      if (loaded != null) {
        _chapterCache.remove(target.chapterIndex);
        _chapterCache[target.chapterIndex] = loaded;
        _chapterIndex = target.chapterIndex;
        _chapter = loaded;
        _anchor = clampAnchorToChapter(
          target.copyWith(chapterIndex: target.chapterIndex),
          loaded,
        );
        _layout = _layoutFor(loaded);
        _layoutRevision++;
        _pageIndex = _layout?.pageIndexForAnchor(_anchor) ?? 0;
        _generation++;
        _loading = false;
        _error = null;
        _navigationRevision++;
        notifyListeners();
        _preloadNeighbors(target.chapterIndex);
        return;
      }
    }
    await _loadChapter(target.chapterIndex, target: target);
  }

  Future<void> goToChapter(int index, {bool toEnd = false}) async {
    if (_disposed) return;
    final target = index.clamp(0, _lastChapter).toInt();
    if (target == _chapterIndex && _chapter != null && _layout != null) {
      final layout = _layout!;
      if (toEnd && layout.pages.isNotEmpty) {
        _pageIndex = layout.pageCount - 1;
        _anchor = layout.anchorForPage(_pageIndex);
      } else {
        _anchor = ReadingAnchor(chapterIndex: target);
        _pageIndex = 0;
      }
      _navigationRevision++;
      notifyListeners();
      return;
    }
    await _loadChapter(target, toEnd: toEnd);
  }

  /// PageView calls this after a user swipe. The resulting anchor is the start
  /// of that page, so it is stable across later typography changes.
  void setPageFromView(int index) {
    if (_disposed || _layout == null) return;
    final target = index.clamp(0, _layout!.pageCount - 1).toInt();
    if (target == _pageIndex) return;
    _pageIndex = target;
    _anchor = _layout!.anchorForPage(target);
    notifyListeners();
  }

  Future<void> nextPage() async {
    if (_disposed || _loading || _layout == null) return;
    if (_pageIndex + 1 < pageCount) {
      _applyProgrammaticPage(_pageIndex + 1);
    } else if (_chapterIndex + 1 <= _lastChapter) {
      await _loadChapter(_chapterIndex + 1);
    }
  }

  Future<void> previousPage() async {
    if (_disposed || _loading || _layout == null) return;
    if (_pageIndex > 0) {
      _applyProgrammaticPage(_pageIndex - 1);
    } else if (_chapterIndex > 0) {
      await _loadChapter(_chapterIndex - 1, toEnd: true);
    }
  }

  void _applyProgrammaticPage(int target) {
    final layout = _layout;
    if (layout == null || layout.pages.isEmpty) return;
    _pageIndex = target.clamp(0, layout.pageCount - 1).toInt();
    _anchor = layout.anchorForPage(_pageIndex);
    _navigationRevision++;
    notifyListeners();
  }

  /// Scroll mode reports the first visible paragraph. A paragraph is the
  /// natural anchor while scrolling; if the user is still inside the same
  /// paragraph as before, the existing character offset is retained.
  void updateScrollAnchor(ReadingAnchor reported) {
    if (_disposed || _chapter == null || _layout == null || _loading) return;
    if (reported.chapterIndex != _chapterIndex) return;
    final normalized = clampAnchorToChapter(reported, _chapter!);
    final merged = normalized.paragraphIndex == _anchor.paragraphIndex
        ? ReadingAnchor(
            chapterIndex: normalized.chapterIndex,
            paragraphIndex: normalized.paragraphIndex,
            charOffset: _anchor.charOffset,
          )
        : normalized;
    if (merged == _anchor) return;
    _anchor = merged;
    _pageIndex = _layout!.pageIndexForAnchor(_anchor);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _progressToken++;
    _chapterCache.clear();
    super.dispose();
  }
}
