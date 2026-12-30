import 'dart:async';

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../data/bookmark_repository.dart';
import '../data/chapter_catalog_repository.dart';
import '../data/highlight_repository.dart';
import '../data/library_repository.dart';
import '../models/document.dart';
import '../models/reader_appearance.dart';
import '../models/reading_anchor.dart';
import '../models/reading_progress.dart';
import '../reading/highlight_controller.dart';
import '../reading/reader_appearance_scope.dart';
import '../reading/reader_controller.dart';
import '../reading/reader_settings_store.dart';
import '../routes/app_routes.dart';
import '../services/document_loader.dart';
import '../services/local_font_repository.dart';
import '../services/pdf_book_source.dart';
import '../theme/app_theme.dart';
import '../theme/reader_palette.dart';
import '../theme/reader_motion.dart';
import '../widgets/bookmark_sheet.dart';
import '../widgets/document_view.dart';
import '../widgets/pdf_reader_view.dart';
import '../widgets/reader_toc_sheet.dart';
import '../widgets/reading_progress_scrubber.dart';
import '../widgets/typography_sheet.dart';
import 'settings_page.dart';

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    this.book,
    this.initialPage = 0,
    this.initialParagraphIndex = 0,
    this.initialCharOffset = 0,
    this.appearance = const ReaderAppearance(),
    this.repository,
  });

  /// Null keeps the standalone, format-neutral reader shell used by the
  /// navigation tests. Any supported book opens through [DocumentLoader].
  final Book? book;

  /// Zero-based chapter/page index restored from the last reading snapshot.
  final int initialPage;

  /// Paragraph-local position inside [initialPage] for TXT/EPUB restores.
  final int initialParagraphIndex;
  final int initialCharOffset;

  /// Reader-owned appearance; settings will update this in later tasks.
  final ReaderAppearance appearance;

  /// Injected in tests and by the shelf so progress writes hit the same
  /// database the shelf is watching.
  final LibraryRepository? repository;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> with WidgetsBindingObserver {
  bool _toolbarVisible = false;
  DocumentSource? _document;
  ReaderController? _readerController;
  ReadingAnchor? _observedTextAnchor;
  late ReaderAppearance _appearance;
  String? _loadError;
  int _currentPage = 0;
  late final LibraryRepository _repository;
  late final ReaderSettingsStore _settingsStore;
  late final ChapterCatalogRepository _catalog;
  late final BookmarkRepository _bookmarks;
  late final HighlightRepository _highlights;
  HighlightController? _highlightController;
  int _appearanceRevision = 0;
  StreamSubscription<List<BookmarkEntry>>? _bookmarkSubscription;
  final Set<String> _bookmarkKeys = <String>{};
  double? _pdfDragProgress;
  Future<void> _progressWrites = Future<void>.value();
  Future<void> _appearanceWrites = Future<void>.value();
  final GlobalKey<PdfReaderViewState> _pdfViewKey =
      GlobalKey<PdfReaderViewState>();

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? LibraryRepository(AppDatabase.instance);
    _settingsStore = ReaderSettingsStore(_repository.db);
    _catalog = ChapterCatalogRepository(_repository.db);
    _bookmarks = BookmarkRepository(_repository.db);
    _highlights = HighlightRepository(_repository.db);
    WidgetsBinding.instance.addObserver(this);
    _appearance = widget.appearance;
    _currentPage = widget.initialPage < 0 ? 0 : widget.initialPage;
    final book = widget.book;
    if (book != null) {
      // The shelf already hands over the stored appearance; this load covers
      // direct ReaderPage routes and refreshes the look when a stored value
      // arrives after the first frame.
      unawaited(_loadSavedAppearance());
      unawaited(_openDocument(book));
    }
  }

  /// Applies the stored appearance without overriding a newer in-session
  /// choice (settings page or typography sheet) that landed in the meantime.
  Future<void> _loadSavedAppearance() async {
    final revision = ++_appearanceRevision;
    final ReaderAppearance loaded;
    try {
      loaded = await _settingsStore.loadAppearance();
    } on Object {
      return;
    }
    if (!mounted || revision != _appearanceRevision) return;
    if (loaded == _appearance) return;
    setState(() => _appearance = loaded);
    _readerController?.updateAppearance(loaded);
  }

  /// Some EPUBs open with a wrapper/cover page that yields no renderable
  /// blocks. Landing there looks like a broken, empty book. On a fresh start,
  /// advance over at most a few leading empty chapters to the first readable
  /// one; an existing position is never changed and PDF pages stay as they are.
  Future<int> _resolveInitialTextChapter(
    DocumentSource source,
    int requested,
    int lastIndex,
  ) async {
    if (source is PdfBookSource ||
        requested != 0 ||
        widget.initialParagraphIndex != 0 ||
        widget.initialCharOffset != 0) {
      return requested;
    }
    final probeEnd = lastIndex < 8 ? lastIndex : 8;
    for (var index = 0; index <= probeEnd; index++) {
      try {
        final chapter = await source.loadChapter(index);
        final readable = chapter.blocks.any(
          (block) => block.kind == DocumentBlockKind.image
              ? block.imageBytes?.isNotEmpty ?? false
              : block.text.trim().isNotEmpty,
        );
        if (readable) return index;
      } on Object {
        return requested;
      }
    }
    return requested;
  }

  Future<void> _openDocument(Book book) async {
    try {
      final source = await DocumentLoader.openBook(book);
      if (!mounted) {
        await source.dispose();
        return;
      }
      final lastIndex = source.chapters.isEmpty
          ? 0
          : source.chapters.length - 1;
      var initialIndex = _currentPage.clamp(0, lastIndex).toInt();
      if (source is! PdfBookSource) {
        initialIndex = await _resolveInitialTextChapter(
          source,
          initialIndex,
          lastIndex,
        );
        if (!mounted) {
          await source.dispose();
          return;
        }
      }
      ReaderController? readerController;
      HighlightController? highlightController;
      if (source is! PdfBookSource) {
        readerController = ReaderController(
          source: source,
          appearance: _appearance,
          initialAnchor: ReadingAnchor(
            chapterIndex: initialIndex,
            paragraphIndex: widget.initialParagraphIndex,
            charOffset: widget.initialCharOffset,
          ),
        );
        highlightController = HighlightController(
          repository: _highlights,
          source: source,
          catalog: _catalog,
        );
        _observedTextAnchor = readerController.anchor;
        readerController.addListener(_handleReaderControllerChanged);
      }
      setState(() {
        _document = source;
        _currentPage = initialIndex;
        _readerController = readerController;
        _highlightController = highlightController;
        _loadError = null;
      });
      _watchBookmarks(book.id);
      // Catalog rows only back bookmarks and highlights. Persisting them must
      // never turn an already readable document into the error state.
      try {
        await _catalog.ensureFromSource(book.id, source.chapters);
      } on Object {
        // Ignored on purpose; bookmarks retry ensureChapter lazily.
      }
    } on ReaderDocumentException catch (error) {
      if (mounted) setState(() => _loadError = error.message);
    } on Object {
      if (mounted) {
        setState(() => _loadError = '无法打开这本书，文件可能已损坏');
      }
    }
  }

  @override
  void didUpdateWidget(covariant ReaderPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appearance != widget.appearance) {
      _appearanceRevision++;
      _appearance = widget.appearance;
      _readerController?.updateAppearance(_appearance);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _scheduleProgressSave();
    }
  }

  void _handlePageChanged(int page) {
    _currentPage = page;
    _scheduleProgressSave();
    if (_toolbarVisible && mounted) setState(() {});
  }

  void _handleReaderControllerChanged() {
    if (!mounted) return;
    final controller = _readerController;
    if (controller == null || controller.chapter == null) return;
    final anchor = controller.anchor;
    if (anchor == _observedTextAnchor) return;
    _observedTextAnchor = anchor;
    _scheduleProgressSave();
    if (_toolbarVisible && mounted) setState(() {});
  }

  String _bookmarkKey(int chapterIndex, int paragraphIndex, int charOffset) {
    return '$chapterIndex:$paragraphIndex:$charOffset';
  }

  /// Keeps the bookmark indicator in sync with the durable table, not only
  /// with taps made in this visit. A failed watch never blocks reading.
  void _watchBookmarks(String bookId) {
    _bookmarkSubscription?.cancel();
    _bookmarkSubscription = _bookmarks
        .watchForBook(bookId)
        .listen(
          (entries) {
            if (!mounted) return;
            final nextKeys = <String>{
              for (final entry in entries)
                _bookmarkKey(
                  entry.chapterIndex,
                  entry.bookmark.paragraphIndex,
                  entry.bookmark.charOffset,
                ),
            };
            final changed =
                nextKeys.length != _bookmarkKeys.length ||
                !nextKeys.containsAll(_bookmarkKeys);
            _bookmarkKeys
              ..clear()
              ..addAll(nextKeys);
            if (changed && _toolbarVisible) setState(() {});
          },
          onError: (Object _) {
            // Bookmark storage is optional to reading; keep the current indicator.
          },
        );
  }

  bool get _isCurrentPositionBookmarked {
    final source = _document;
    if (source == null || source.chapters.isEmpty) return false;
    final reader = _readerController;
    final int chapterIndex;
    final int paragraphIndex;
    final int charOffset;
    if (reader != null) {
      if (reader.chapter == null) return false;
      final anchor = reader.anchor;
      chapterIndex = anchor.chapterIndex;
      paragraphIndex = anchor.paragraphIndex;
      charOffset = anchor.charOffset;
    } else {
      chapterIndex = _currentPage.clamp(0, source.chapters.length - 1).toInt();
      paragraphIndex = 0;
      charOffset = 0;
    }
    return _bookmarkKeys.contains(
      _bookmarkKey(chapterIndex, paragraphIndex, charOffset),
    );
  }

  /// Snapshots the current position immediately and appends the write to a
  /// single chain. Rapid page turns therefore cannot let an older snapshot
  /// finish after a newer one and overwrite the latest position.
  void _scheduleProgressSave() {
    final book = widget.book;
    final source = _document;
    if (book == null || source == null) return;
    final ReadingProgress snapshot;
    final reader = _readerController;
    if (reader != null) {
      if (reader.chapter == null) return;
      final anchor = reader.anchor;
      snapshot = ReadingProgress(
        chapterIndex: anchor.chapterIndex,
        paragraphIndex: anchor.paragraphIndex,
        charOffset: anchor.charOffset,
        percent: reader.pageProgress,
        updatedAt: DateTime.now().toUtc(),
      );
    } else {
      final chapterCount = source.chapters.length;
      final chapterIndex = chapterCount == 0
          ? 0
          : _currentPage.clamp(0, chapterCount - 1).toInt();
      final percent = chapterCount == 0
          ? 0.0
          : (chapterIndex + 1) / chapterCount;
      snapshot = ReadingProgress(
        chapterIndex: chapterIndex,
        percent: percent,
        updatedAt: DateTime.now().toUtc(),
      );
    }
    _progressWrites = _progressWrites
        .then((_) => _repository.saveReadingProgress(book.id, snapshot))
        .catchError((Object _) {
          // A local write failure must never interrupt reading. The next page
          // turn, backgrounding, or exit retries with the newest snapshot.
        });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scheduleProgressSave();
    unawaited(_bookmarkSubscription?.cancel());
    _bookmarkSubscription = null;
    final reader = _readerController;
    reader?.removeListener(_handleReaderControllerChanged);
    reader?.dispose();
    _highlightController?.dispose();
    _highlightController = null;
    final source = _document;
    if (source != null) unawaited(source.dispose());
    super.dispose();
  }

  void _handleReaderTap(TapUpDetails details, double width) {
    if (_toolbarVisible) {
      setState(() => _toolbarVisible = false);
      return;
    }
    final x = details.localPosition.dx;
    if (x >= width / 3 && x <= width * 2 / 3) {
      setState(() => _toolbarVisible = true);
      return;
    }
    if (x < width / 3) {
      _turnPage(-1);
    } else {
      _turnPage(1);
    }
  }

  bool get _canTurnByEdge {
    if (_document is PdfBookSource) return true;
    return _readerController != null &&
        _appearance.mode == ReaderViewMode.paged;
  }

  void _turnPage(int delta) {
    if (!_canTurnByEdge) return;
    final reader = _readerController;
    if (reader != null) {
      unawaited(delta < 0 ? reader.previousPage() : reader.nextPage());
      return;
    }
    final pdf = _pdfViewKey.currentState;
    if (pdf != null) unawaited(pdf.turnPage(delta));
  }

  /// Applies a new look to the live document and persists it. Used by the
  /// reader's typography sheet; the settings page saves through the same store.
  void _setAppearance(ReaderAppearance next) {
    if (next == _appearance) return;
    _appearanceRevision++;
    setState(() => _appearance = next);
    _readerController?.updateAppearance(next);
    ReaderAppearanceScope.maybeOf(context)?.onChanged(next);
    _appearanceWrites = _appearanceWrites
        .then((_) => _settingsStore.saveAppearance(next))
        .catchError((Object _) {
          // Best-effort persistence: the in-memory look still applies and the
          // next change writes the newest appearance again.
        });
  }

  Future<void> _openTypography() async {
    var localFonts = const <LocalFontRecord>[];
    try {
      localFonts = await LocalFontRepository(_repository.db).list();
    } on Object {
      // Custom fonts are an enhancement; built-in presets still work.
    }
    if (!mounted) return;
    await showTypographySheet(
      context,
      appearance: _appearance,
      palette: _resolvePalette(context),
      onChanged: _setAppearance,
      localFonts: localFonts,
    );
  }

  ReaderPalette _resolvePalette(BuildContext context) {
    final scope = ReaderAppearanceScope.maybeOf(context);
    return ReaderPalettes.resolve(
      _appearance,
      platformBrightness: MediaQuery.platformBrightnessOf(context),
      systemAccentColor: scope?.systemAccentColor,
    );
  }

  void _goBack() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      navigator.pushReplacementNamed(AppRoutes.shelf);
    }
  }

  Future<void> _openToc() async {
    final source = _document;
    final toc = source?.toc ?? const <TocEntry>[];
    final selected = await showReaderTocSheet(
      context,
      bookTitle: _bookTitle,
      entries: toc,
      activeIndex: _activeTocIndex,
      palette: _resolvePalette(context),
      emptyTitle: _tocEmptyTitle,
      emptyDetail: _tocEmptyDetail,
    );
    if (!mounted || selected == null) return;
    setState(() => _toolbarVisible = false);
    await _jumpToTocEntry(selected);
  }

  /// Finds the chapter drawer row that contains the current reading anchor.
  ///
  /// TXT and EPUB may expose several nested toc rows in one spine chapter:
  /// pick the last resolved sub-heading that the current paragraph has passed.
  /// PDF pages are mapped to the last outline target at or before the page.
  int? get _activeTocIndex {
    final source = _document;
    if (source == null || source.toc.isEmpty) return null;
    final toc = source.toc;
    if (source is PdfBookSource) {
      int? before;
      for (var i = 0; i < toc.length; i++) {
        final page = toc[i].chapterIndex;
        if (page == _currentPage) return i;
        if (page <= _currentPage) before = i;
      }
      return before ?? 0;
    }
    final reader = _readerController;
    if (reader == null || reader.chapter == null) return null;
    final chapterIndex = reader.chapterIndex;
    final paragraph = reader.anchor.paragraphIndex;
    final anchors = reader.chapter!.anchorParagraphs;
    int? firstInChapter;
    int? best;
    var bestParagraph = -1;
    for (var i = 0; i < toc.length; i++) {
      final entry = toc[i];
      if (entry.chapterIndex != chapterIndex) continue;
      firstInChapter ??= i;
      final target = entry.anchor == null ? 0 : (anchors[entry.anchor!] ?? 0);
      if (target <= paragraph && target >= bestParagraph) {
        best = i;
        bestParagraph = target;
      }
    }
    return best ?? firstInChapter;
  }

  String get _tocEmptyTitle {
    if (widget.book == null) return '还没有打开书籍';
    if (_document is PdfBookSource) return '这本 PDF 没有书签目录';
    return '这本书没有目录';
  }

  String get _tocEmptyDetail {
    if (widget.book == null) return '从书架打开一本书后，再查看目录';
    if (_document is PdfBookSource) {
      final total = _document!.chapters.length;
      final page = total == 0
          ? 0
          : _currentPage.clamp(0, total - 1).toInt() + 1;
      final percent = (_overallProgress * 100).round();
      return '第 $page / $total 页 · $percent%';
    }
    return '可以继续按阅读进度阅读';
  }

  Future<void> _jumpToTocEntry(TocEntry entry) async {
    final source = _document;
    if (source == null) return;
    if (source is PdfBookSource) {
      _jumpToPdfPage(entry.chapterIndex);
      return;
    }
    final reader = _readerController;
    if (reader == null) return;
    final anchorId = entry.anchor;
    await reader.goToChapter(entry.chapterIndex);
    if (!mounted || anchorId == null) return;
    final paragraph = reader.chapter?.anchorParagraphs[anchorId];
    if (paragraph != null) {
      await reader.goToAnchor(
        ReadingAnchor(
          chapterIndex: entry.chapterIndex,
          paragraphIndex: paragraph,
        ),
      );
    }
  }

  void _jumpToPdfPage(int pageIndex) {
    final source = _document;
    if (source is! PdfBookSource || source.chapters.isEmpty) return;
    final target = pageIndex.clamp(0, source.chapters.length - 1).toInt();
    final delta = target - _currentPage;
    if (delta == 0) return;
    final pdf = _pdfViewKey.currentState;
    if (pdf != null) {
      unawaited(pdf.goToPage(target));
    }
  }

  List<int> _pdfTocTargets(PdfBookSource source) {
    final targets = <int>{};
    for (final entry in source.toc) {
      if (entry.chapterIndex >= 0 &&
          entry.chapterIndex < source.chapters.length) {
        targets.add(entry.chapterIndex);
      }
    }
    return targets.toList()..sort();
  }

  int? get _previousChapterTarget {
    final source = _document;
    if (source == null) return null;
    if (source is PdfBookSource) {
      int? previous;
      for (final page in _pdfTocTargets(source)) {
        if (page < _currentPage) previous = page;
      }
      return previous;
    }
    final reader = _readerController;
    if (reader == null || reader.chapterIndex <= 0) return null;
    return reader.chapterIndex - 1;
  }

  int? get _nextChapterTarget {
    final source = _document;
    if (source == null) return null;
    if (source is PdfBookSource) {
      for (final page in _pdfTocTargets(source)) {
        if (page > _currentPage) return page;
      }
      return null;
    }
    final reader = _readerController;
    if (reader == null || reader.chapterIndex + 1 >= source.chapters.length) {
      return null;
    }
    return reader.chapterIndex + 1;
  }

  Future<void> _jumpToChapter(int chapterIndex) async {
    final source = _document;
    if (source == null) return;
    if (source is PdfBookSource) {
      _jumpToPdfPage(chapterIndex);
      return;
    }
    await _readerController?.goToChapter(chapterIndex);
  }

  /// Adds a bookmark at the current reading position. When this position is
  /// already bookmarked, opens the book's bookmark sheet instead, so a single
  /// tap on the bookmark button covers both adding and revisiting bookmarks.
  Future<void> _toggleBookmark() async {
    final book = widget.book;
    final source = _document;
    if (book == null || source == null) return;
    final reader = _readerController;
    final int chapterIndex;
    final int paragraphIndex;
    final int charOffset;
    var excerpt = '';
    if (reader != null) {
      final chapter = reader.chapter;
      if (chapter == null) return;
      final anchor = reader.anchor;
      chapterIndex = anchor.chapterIndex;
      paragraphIndex = anchor.paragraphIndex;
      charOffset = anchor.charOffset;
      excerpt = _bookmarkExcerpt(chapter, paragraphIndex);
    } else {
      if (source.chapters.isEmpty) return;
      chapterIndex = _currentPage.clamp(0, source.chapters.length - 1).toInt();
      paragraphIndex = 0;
      charOffset = 0;
    }
    if (chapterIndex < 0 || chapterIndex >= source.chapters.length) return;
    final chapter = source.chapters[chapterIndex];
    final key = _bookmarkKey(chapterIndex, paragraphIndex, charOffset);
    try {
      final chapterId = await _catalog.ensureChapter(book.id, chapter);
      final existing = await _bookmarks.findAt(
        bookId: book.id,
        chapterId: chapterId,
        paragraphIndex: paragraphIndex,
        charOffset: charOffset,
      );
      if (!mounted) return;
      if (existing == null) {
        await _bookmarks.add(
          bookId: book.id,
          chapterId: chapterId,
          chapterIndex: chapterIndex,
          chapterTitle: chapter.title,
          paragraphIndex: paragraphIndex,
          charOffset: charOffset,
          excerpt: excerpt,
        );
        if (mounted) setState(() => _bookmarkKeys.add(key));
        return;
      }
      if (mounted) setState(() => _bookmarkKeys.add(key));
      await _openBookmarkList();
    } on Object {
      if (mounted) _showReaderMessage('书签操作失败，请重试');
    }
  }

  /// Opens this book's bookmark sheet: long-press on the bookmark button, or a
  /// tap on a position that is already bookmarked.
  Future<void> _openBookmarkList() async {
    final book = widget.book;
    if (book == null || _document == null) return;
    final selected = await showBookmarkListSheet(
      context,
      bookId: book.id,
      repository: _bookmarks,
      palette: _resolvePalette(context),
    );
    if (!mounted || selected == null) return;
    if (_toolbarVisible) setState(() => _toolbarVisible = false);
    await _openBookmark(selected);
  }

  Future<void> _openBookmark(BookmarkEntry entry) async {
    final source = _document;
    if (source == null) return;
    if (source is PdfBookSource) {
      _jumpToPdfPage(entry.chapterIndex);
      return;
    }
    final reader = _readerController;
    final chapterIndex = entry.chapterIndex;
    if (reader == null ||
        chapterIndex < 0 ||
        chapterIndex >= source.chapters.length) {
      return;
    }
    final target = ReadingAnchor(
      chapterIndex: chapterIndex,
      paragraphIndex: entry.bookmark.paragraphIndex,
      charOffset: entry.bookmark.charOffset,
    );
    await reader.goToChapter(chapterIndex);
    if (!mounted) return;
    await reader.goToAnchor(target);
  }

  String _bookmarkExcerpt(ParsedChapter chapter, int paragraphIndex) {
    for (final block in chapter.textBlocks) {
      if (block.paragraphIndex != paragraphIndex) continue;
      final collapsed = block.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (collapsed.length <= 80) return collapsed;
      return '${collapsed.substring(0, 80)}…';
    }
    return '';
  }

  void _showReaderMessage(String message) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          // Keep the short message above the bottom bar so it never covers
          // the controls the reader is about to tap again.
          margin: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            bottomInset + (_toolbarVisible ? 136 : 16),
          ),
        ),
      );
  }

  Future<void> _openSettings() async {
    // Let a pending typography-sheet save land before the settings page reads
    // the stored appearance.
    await _appearanceWrites;
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SettingsPage(database: _repository.db),
      ),
    );
    if (!mounted) return;
    await _loadSavedAppearance();
  }

  /// Maps a 0..1 position from the PDF progress slider to a zero-based page.
  void _previewPdfProgress(double value) {
    if (_document is! PdfBookSource) return;
    setState(() => _pdfDragProgress = value.clamp(0.0, 1.0));
  }

  void _seekPdfProgress(double value) {
    final source = _document;
    if (source is! PdfBookSource || source.chapters.isEmpty) {
      if (_pdfDragProgress != null && mounted) {
        setState(() => _pdfDragProgress = null);
      }
      return;
    }
    final count = source.chapters.length;
    final raw = (value.clamp(0.0, 1.0) * count - 1).round();
    if (_pdfDragProgress != null && mounted) {
      setState(() => _pdfDragProgress = null);
    }
    _jumpToPdfPage(raw);
  }

  double get _overallProgress {
    final reader = _readerController;
    if (reader != null) return reader.pageProgress.clamp(0.0, 1.0);
    final source = _document;
    if (source != null && source.chapters.isNotEmpty) {
      return ((_currentPage + 1) / source.chapters.length).clamp(0.0, 1.0);
    }
    return 0;
  }

  String get _chapterTitle {
    final reader = _readerController;
    if (reader?.chapter != null) return reader!.chapter!.title;
    final source = _document;
    if (source != null && source.chapters.isNotEmpty) {
      final index = _currentPage.clamp(0, source.chapters.length - 1).toInt();
      return source.chapters[index].title;
    }
    return '尚无章节';
  }

  String get _bookTitle => _document?.title ?? widget.book?.title ?? '纸页阅读';

  SystemUiOverlayStyle _systemUiStyle(ReaderPalette palette) {
    final isNight = palette.background.computeLuminance() < 0.25;
    final base = isNight
        ? SystemUiOverlayStyle.light
        : SystemUiOverlayStyle.dark;
    return base.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: palette.background,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: isNight
          ? Brightness.light
          : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _resolvePalette(context);
    final reduceMotion = ReaderMotion.reduce(context);
    final book = widget.book;
    final Widget readingBody;
    if (book == null) {
      readingBody = const Center(
        child: Text(
          'P2 阅读器 · 骨架占位',
          key: ValueKey('reader-placeholder'),
          style: ReaderType.placeholder,
        ),
      );
    } else if (_loadError != null) {
      readingBody = Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            _loadError!,
            key: const ValueKey('reader-error'),
            style: ReaderType.placeholder,
            textAlign: TextAlign.center,
          ),
        ),
      );
    } else if (_document == null) {
      readingBody = const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    } else {
      readingBody = DocumentView(
        source: _document!,
        controller: _readerController,
        initialPage: _currentPage,
        onPageChanged: _handlePageChanged,
        pdfViewKey: _pdfViewKey,
        backgroundColor: palette.background,
        highlightController: _highlightController,
      );
    }
    return Theme(
      data: ReaderTheme.forPalette(palette),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: _systemUiStyle(palette),
        child: Scaffold(
          key: const ValueKey('reader-page'),
          backgroundColor: palette.background,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    key: const ValueKey('reader-reading-area'),
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (details) => _handleReaderTap(details, width),
                    // Keep text and page images clear of the status bar, cutout and
                    // gesture bar. The paper-colored Scaffold still fills the full screen
                    // behind the system bars, so the page does not acquire a dark frame.
                    child: SafeArea(child: readingBody),
                  ),
                  // The bar lives in the same stack over the paper page. It slides
                  // up and fades in on summon, and slides back down on dismiss;
                  // the text never re-paginates while it moves. Reduced-motion
                  // platforms get the same controls with zero-duration changes.
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: AnimatedSwitcher(
                      key: const ValueKey('reader-toolbar-motion'),
                      duration: reduceMotion
                          ? Duration.zero
                          : ReaderMotion.toolbarIn,
                      reverseDuration: reduceMotion
                          ? Duration.zero
                          : ReaderMotion.toolbarOut,
                      switchInCurve: ReaderMotion.toolbarInCurve,
                      switchOutCurve: ReaderMotion.toolbarOutCurve,
                      layoutBuilder: (currentChild, previousChildren) => Stack(
                        alignment: Alignment.bottomCenter,
                        children: <Widget>[...previousChildren, ?currentChild],
                      ),
                      transitionBuilder: (child, animation) {
                        final curve = CurvedAnimation(
                          parent: animation,
                          curve: ReaderMotion.toolbarInCurve,
                          reverseCurve: ReaderMotion.toolbarOutCurve,
                        );
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, 0.22),
                              end: Offset.zero,
                            ).animate(curve),
                            child: child,
                          ),
                        );
                      },
                      child: _toolbarVisible
                          ? KeyedSubtree(
                              key: const ValueKey('reader-toolbar-visible'),
                              child: _ReaderBottomToolbar(
                                palette: palette,
                                chapterTitle: _chapterTitle,
                                progress: _pdfDragProgress ?? _overallProgress,
                                controller: _readerController,
                                bookmarkMarked: _isCurrentPositionBookmarked,
                                onProgressSeek: _document is PdfBookSource
                                    ? _seekPdfProgress
                                    : null,
                                onProgressChanged: _document is PdfBookSource
                                    ? _previewPdfProgress
                                    : null,
                                onShelf: _goBack,
                                onToc: () => unawaited(_openToc()),
                                onBookmark: () => unawaited(_toggleBookmark()),
                                onBookmarkLongPress: () =>
                                    unawaited(_openBookmarkList()),
                                onSettings: _openSettings,
                                onTypography: () =>
                                    unawaited(_openTypography()),
                                onSettingsLongPress: () =>
                                    unawaited(_openTypography()),
                                onPreviousChapter:
                                    _previousChapterTarget == null
                                    ? null
                                    : () => unawaited(
                                        _jumpToChapter(_previousChapterTarget!),
                                      ),
                                onNextChapter: _nextChapterTarget == null
                                    ? null
                                    : () => unawaited(
                                        _jumpToChapter(_nextChapterTarget!),
                                      ),
                              ),
                            )
                          : const SizedBox.shrink(
                              key: ValueKey('reader-toolbar-hidden'),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ReaderBottomToolbar extends StatelessWidget {
  const _ReaderBottomToolbar({
    required this.palette,
    required this.chapterTitle,
    required this.progress,
    required this.controller,
    required this.bookmarkMarked,
    required this.onProgressSeek,
    required this.onProgressChanged,
    required this.onShelf,
    required this.onToc,
    required this.onBookmark,
    required this.onBookmarkLongPress,
    required this.onSettings,
    required this.onTypography,
    required this.onSettingsLongPress,
    required this.onPreviousChapter,
    required this.onNextChapter,
  });

  final ReaderPalette palette;
  final String chapterTitle;
  final double progress;

  /// Present only for paginated text documents. PDFs and the placeholder shell
  /// keep the chapter/page progress track below.
  final ReaderController? controller;
  final bool bookmarkMarked;

  /// Called with the released 0..1 value of the PDF progress slider.
  final ValueChanged<double>? onProgressSeek;

  /// Called while dragging the PDF slider so the thumb and percent follow it.
  final ValueChanged<double>? onProgressChanged;
  final VoidCallback onShelf;
  final VoidCallback onToc;
  final VoidCallback onBookmark;
  final VoidCallback? onBookmarkLongPress;
  final VoidCallback onSettings;
  final VoidCallback onTypography;
  final VoidCallback? onSettingsLongPress;
  final VoidCallback? onPreviousChapter;
  final VoidCallback? onNextChapter;

  Widget _action({
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    IconData? activeIcon,
    bool active = false,
    VoidCallback? onLongPress,
  }) {
    final button = IconButton(
      key: key,
      // A live tooltip installs its own long-press recognizer and would swallow
      // the reader shortcut. Keep the label for semantics through Tooltip below.
      tooltip: onLongPress == null ? tooltip : null,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      icon: Icon(
        active ? (activeIcon ?? icon) : icon,
        color: onPressed == null
            ? palette.mutedInk.withValues(alpha: 0.32)
            : palette.ink,
      ),
    );
    if (onLongPress == null) return button;
    return Tooltip(
      message: tooltip,
      triggerMode: TooltipTriggerMode.manual,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: button,
      ),
    );
  }

  /// Text documents use the shared scrubber (preview while dragging, commit on
  /// release). PDFs keep chapter/page based progress and jump on release.
  Widget _progressTrack(BuildContext context) {
    final reader = controller;
    if (reader != null) {
      return ReadingProgressScrubber(controller: reader, palette: palette);
    }
    final percent = (progress.clamp(0.0, 1.0) * 100).round();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 4, right: 8),
                child: Text(
                  chapterTitle,
                  key: const ValueKey('reader-toolbar-chapter'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            Text(
              '$percent%',
              key: const ValueKey('reader-toolbar-percent'),
              style: TextStyle(color: palette.mutedInk, fontSize: 12),
            ),
            const SizedBox(width: 6),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: palette.accent,
            inactiveTrackColor: palette.divider,
            thumbColor: palette.accent,
            overlayColor: palette.accent.withValues(alpha: 0.12),
            trackHeight: 2,
          ),
          child: Slider(
            key: const ValueKey('reader-toolbar-progress'),
            value: progress.clamp(0.0, 1.0),
            onChanged: onProgressChanged,
            onChangeEnd: onProgressSeek,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('reader-toolbar-bottom'),
      color: palette.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.divider)),
        ),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 10, 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _progressTrack(context),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _action(
                        key: const ValueKey('reader-toolbar-typography'),
                        tooltip: '排版',
                        icon: Icons.text_format_rounded,
                        onPressed: onTypography,
                      ),
                      _action(
                        key: const ValueKey('reader-toolbar-shelf'),
                        tooltip: '书架',
                        icon: Icons.menu_book_outlined,
                        onPressed: onShelf,
                      ),
                      _action(
                        key: const ValueKey('reader-toolbar-toc'),
                        tooltip: '目录',
                        icon: Icons.list_rounded,
                        onPressed: onToc,
                      ),
                      _action(
                        key: const ValueKey('reader-toolbar-previous-chapter'),
                        tooltip: '上一章',
                        icon: Icons.chevron_left_rounded,
                        onPressed: onPreviousChapter,
                      ),
                      _action(
                        key: const ValueKey('reader-toolbar-next-chapter'),
                        tooltip: '下一章',
                        icon: Icons.chevron_right_rounded,
                        onPressed: onNextChapter,
                      ),
                      _action(
                        key: const ValueKey('reader-toolbar-bookmark'),
                        tooltip: '书签',
                        icon: Icons.bookmark_border_rounded,
                        activeIcon: Icons.bookmark_rounded,
                        active: bookmarkMarked,
                        onPressed: onBookmark,
                        onLongPress: onBookmarkLongPress,
                      ),
                      _action(
                        key: const ValueKey('reader-toolbar-settings'),
                        tooltip: '设置',
                        icon: Icons.settings_outlined,
                        onPressed: onSettings,
                        onLongPress: onSettingsLongPress,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
