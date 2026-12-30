import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:pdf_reader/pdf_reader.dart';

import '../reading/text_reader_view.dart'
    show readerPageTurnCurve, readerPageTurnDuration;
import '../services/pdf_book_source.dart';
import '../theme/app_theme.dart';

/// A calm, reader-owned PDF surface. It deliberately uses only the parser's
/// page canvas (never the package's bundled viewer with its sponsor chrome).
///
/// Pages are built lazily by [PageView.builder]; pinch-to-zoom is handled by an
/// [InteractiveViewer] per page. Panning is enabled only after a scale gesture
/// has magnified the page, so one-finger swipes still turn pages at 1×.
class PdfReaderView extends StatefulWidget {
  const PdfReaderView({
    super.key,
    required this.source,
    this.initialPage = 0,
    this.onPageChanged,
    this.fontFamily,
    this.backgroundColor = ReaderColors.paper,
    this.pagePadding = 12,
  });

  final PdfBookSource source;
  final int initialPage;
  final ValueChanged<int>? onPageChanged;
  final String? fontFamily;
  final Color backgroundColor;
  final double pagePadding;

  @override
  State<PdfReaderView> createState() => PdfReaderViewState();
}

class PdfReaderViewState extends State<PdfReaderView> {
  late int _currentPage;
  late PageController _pageController;
  bool _zoomed = false;

  /// Zero-based index of the page currently shown in the viewport.
  int get currentPage => _currentPage;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.initialPage
        .clamp(0, math.max(0, widget.source.pageCount - 1))
        .toInt();
    _pageController = PageController(initialPage: _currentPage);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _handlePageChanged(int index) {
    // A directory jump may already have synced the state before the PageView
    // catches up (or the PageView may echo a jump back); report each change once.
    if (index == _currentPage) return;
    setState(() {
      _currentPage = index;
      _zoomed = false;
    });
    widget.onPageChanged?.call(index);
  }

  void _handleZoomChanged(int pageIndex, bool zoomed) {
    if (!mounted || pageIndex != _currentPage || zoomed == _zoomed) return;
    setState(() => _zoomed = zoomed);
  }

  /// Whether the platform asks apps to avoid motion (reduced-motion setting
  /// or a screen reader navigating the UI).
  bool _prefersReducedMotion() {
    if (!mounted) return false;
    final mediaQuery = MediaQuery.maybeOf(context);
    return mediaQuery != null &&
        (mediaQuery.disableAnimations || mediaQuery.accessibleNavigation);
  }

  /// Turns one page from an edge-tap in the immersive reader shell.
  Future<void> turnPage(int delta) async {
    final target = (_currentPage + delta)
        .clamp(0, math.max(0, widget.source.pageCount - 1))
        .toInt();
    if (target == _currentPage) return;
    if (_pageController.hasClients) {
      if (_prefersReducedMotion()) {
        // Reduced motion: land on the target page without an animation. The
        // PageView usually reports the jump through onPageChanged; fall back to
        // syncing the state when the viewport has no size yet and stays silent.
        _pageController.jumpToPage(target);
        if (mounted && _currentPage != target) _handlePageChanged(target);
      } else {
        await _pageController.animateToPage(
          target,
          duration: readerPageTurnDuration,
          curve: readerPageTurnCurve,
        );
      }
    } else if (mounted) {
      _handlePageChanged(target);
    }
  }

  /// Jumps straight to the zero-based page [index], clamped to the document's
  /// page range.
  ///
  /// This is the entry point for directory / bookmark navigation: it drives
  /// the [PageController] directly instead of relying on swipe physics, so it
  /// also works while the current page is magnified. No animation is played;
  /// jumping to the page that is already shown keeps the state untouched.
  /// Every real page change is reported once through
  /// [PdfReaderView.onPageChanged].
  Future<void> goToPage(int index) async {
    if (!mounted) return;
    final pageCount = widget.source.pageCount;
    if (pageCount <= 0) return;
    final target = index.clamp(0, pageCount - 1).toInt();

    if (target == _currentPage) {
      // No animation and no callback, but settle the viewport so an in-flight
      // swipe or fling cannot leave it on a neighbouring page afterwards.
      if (_pageController.hasClients) _pageController.jumpToPage(target);
      return;
    }

    if (_pageController.hasClients) {
      _pageController.jumpToPage(target);
      // Normally PageView reports the jump through onPageChanged while
      // jumpToPage runs. When the viewport has no size yet the controller only
      // caches the page and stays silent, so sync the state as a fallback.
      if (mounted && _currentPage != target) _handlePageChanged(target);
    } else {
      // Not laid out yet: rebuild the controller around the requested startup
      // page so the first build lands on it instead of the old initialPage.
      _pageController.dispose();
      _pageController = PageController(initialPage: target);
      _handlePageChanged(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pageCount = widget.source.pageCount;
    return Semantics(
      container: true,
      label: 'PDF 阅读区',
      child: ColoredBox(
        color: widget.backgroundColor,
        child: PageView.builder(
          key: const Key('pdf-page-view'),
          controller: _pageController,
          itemCount: pageCount,
          physics: _zoomed
              ? const NeverScrollableScrollPhysics()
              : const PageScrollPhysics(),
          onPageChanged: _handlePageChanged,
          itemBuilder: (context, index) {
            final page = widget.source.pageAt(index);
            return _PdfPagePane(
              key: ValueKey<int>(index),
              page: page,
              pageIndex: index,
              pageCount: pageCount,
              isActive: index == _currentPage,
              panEnabled: index == _currentPage && _zoomed,
              backgroundColor: widget.backgroundColor,
              pagePadding: widget.pagePadding,
              fontFamily: widget.fontFamily,
              onZoomChanged: (zoomed) => _handleZoomChanged(index, zoomed),
            );
          },
        ),
      ),
    );
  }
}

class _PdfPagePane extends StatefulWidget {
  const _PdfPagePane({
    super.key,
    required this.page,
    required this.pageIndex,
    required this.pageCount,
    required this.isActive,
    required this.panEnabled,
    required this.backgroundColor,
    required this.pagePadding,
    required this.fontFamily,
    required this.onZoomChanged,
  });

  final PdfPageData page;
  final int pageIndex;
  final int pageCount;
  final bool isActive;
  final bool panEnabled;
  final Color backgroundColor;
  final double pagePadding;
  final String? fontFamily;
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_PdfPagePane> createState() => _PdfPagePaneState();
}

class _PdfPagePaneState extends State<_PdfPagePane> {
  final TransformationController _transform = TransformationController();

  @override
  void didUpdateWidget(covariant _PdfPagePane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive && !widget.isActive) {
      _transform.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _reportZoom() {
    if (!widget.isActive) return;
    final scale = _transform.value.getMaxScaleOnAxis();
    widget.onZoomChanged(scale > 1.01);
  }

  Size _fitPage(Size available) {
    final aspect = widget.page.aspectRatio > 0 ? widget.page.aspectRatio : 1.0;
    var width = math.max(1.0, available.width);
    var height = width / aspect;
    if (height > available.height) {
      height = math.max(1.0, available.height);
      width = height * aspect;
    }
    return Size(width, height);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = Size(
          math.max(1.0, constraints.maxWidth - widget.pagePadding * 2),
          math.max(1.0, constraints.maxHeight - widget.pagePadding * 2),
        );
        final pageSize = _fitPage(available);
        return InteractiveViewer(
          key: Key('pdf-interactive-viewer-${widget.pageIndex}'),
          transformationController: _transform,
          minScale: 1.0,
          maxScale: 4.0,
          panEnabled: widget.panEnabled,
          scaleEnabled: widget.isActive,
          boundaryMargin: EdgeInsets.zero,
          onInteractionUpdate: (_) => _reportZoom(),
          onInteractionEnd: (_) => _reportZoom(),
          child: Center(
            child: Semantics(
              container: true,
              label: 'PDF 第 ${widget.pageIndex + 1} 页，共 ${widget.pageCount} 页',
              child: Container(
                key: Key('pdf-page-${widget.pageIndex}'),
                width: pageSize.width,
                height: pageSize.height,
                clipBehavior: Clip.hardEdge,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  boxShadow: const <BoxShadow>[
                    BoxShadow(
                      color: Color(0x1F24211C),
                      blurRadius: 12,
                      offset: Offset(0, 4),
                    ),
                  ],
                  borderRadius: BorderRadius.circular(2),
                ),
                child: PdfPageCanvas(
                  page: widget.page,
                  fontFamily: widget.fontFamily,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
