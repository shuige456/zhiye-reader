import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../data/highlight_repository.dart';
import '../models/document.dart';
import '../models/reader_appearance.dart';
import '../models/reading_anchor.dart';
import '../theme/reader_palette.dart';
import '../widgets/highlight_popover.dart';
import 'chapter_layout.dart';
import 'highlight_controller.dart';
import 'reader_controller.dart';

/// Duration of a programmatic reader page turn, shared by paged text and PDF
/// views so an edge tap feels the same in both.
const Duration readerPageTurnDuration = Duration(milliseconds: 240);

/// Easing used by programmatic reader page turns.
const Curve readerPageTurnCurve = Curves.easeOutCubic;

/// Renders the visible chapter in either paged or continuous-scroll mode.
///
/// Both modes consume one [ReaderController]; changing appearance rebuilds
/// geometry from the same [ReadingAnchor], never from a pixel scroll offset or
/// a page number. Chapters outside the controller's small LRU are never built.
///
/// When [highlightController] is supplied, stored highlights are painted as
/// a single theme-coloured translucent background (or underline) behind the
/// original paragraph offsets, and a long press on the text opens a one-action
/// bubble to highlight the selection or cancel an overlapping highlight.
/// With the default `null` highlight controller the widget behaves exactly as
/// before: no gesture layer, no highlight spans, no bubble.
class TextReaderView extends StatefulWidget {
  const TextReaderView({
    super.key,
    required this.controller,
    this.highlightController,
  });

  final ReaderController controller;

  /// Optional T3.8 highlight integration. Old callers can omit it.
  final HighlightController? highlightController;

  @override
  State<TextReaderView> createState() => _TextReaderViewState();
}

class _TextReaderViewState extends State<TextReaderView> {
  final GlobalKey _surfaceKey = GlobalKey();
  final _HighlightLineRegistry _registry = _HighlightLineRegistry();

  _Selection? _selection;
  int _selectionChapterIndex = -1;
  int _selectionLayoutRevision = -1;
  int _selectionNavigationRevision = -1;
  bool _dragging = false;
  bool _busy = false;
  _BubbleAnchor? _bubbleAnchor;
  bool _bubbleSyncScheduled = false;

  @override
  void didUpdateWidget(covariant TextReaderView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller ||
        oldWidget.highlightController != widget.highlightController) {
      _selection = null;
      _dragging = false;
      _busy = false;
      _bubbleAnchor = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final palette = controller.palette;
        return ColoredBox(
          key: const ValueKey('text-reader-view'),
          color: palette.background,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = constraints.biggest;
              if (!size.width.isFinite ||
                  !size.height.isFinite ||
                  size.width <= 0 ||
                  size.height <= 0) {
                return const SizedBox.expand();
              }
              if (controller.viewport != size) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  unawaited(controller.updateViewport(size));
                });
              }
              final highlights = widget.highlightController;
              if (highlights == null) return _buildSurface(palette);
              return AnimatedBuilder(
                animation: highlights,
                builder: (context, _) => _buildSurface(palette),
              );
            },
          ),
        );
      },
    );
  }

  /// Drops a temporary selection as soon as the chapter, line geometry or a
  /// programmatic navigation revision changes underneath it. Reflowing (font
  /// size, line height, viewport, mode) bumps `layoutRevision`, so a selection
  /// is never painted at pixel coordinates computed for an older layout.
  /// Stored highlights need no such invalidation: they are anchored to
  /// paragraph offsets and re-mapped on every re-layout.
  void _invalidateStaleSelection() {
    if (_selection == null) return;
    final controller = widget.controller;
    if (_selectionChapterIndex != controller.chapterIndex ||
        _selectionLayoutRevision != controller.layoutRevision ||
        _selectionNavigationRevision != controller.navigationRevision) {
      _selection = null;
      _dragging = false;
      _bubbleAnchor = null;
    }
  }

  Widget _buildSurface(ReaderPalette palette) {
    final controller = widget.controller;
    final highlights = widget.highlightController;
    _invalidateStaleSelection();
    final error = controller.error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            error,
            key: const ValueKey('reader-error'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              height: 1.6,
              color: palette.mutedInk,
            ),
          ),
        ),
      );
    }
    final layout = controller.layout;
    if (layout == null) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final appearance = controller.appearance;
    final chapterHighlights = highlights == null
        ? const <Highlight>[]
        : highlights.highlightsForChapter(layout.chapterIndex);
    final selection = highlights == null ? null : _selection?.range;
    final Widget reader;
    if (appearance.mode == ReaderViewMode.paged) {
      reader = _PagedReader(
        key: ValueKey(
          'reader-paged-${layout.chapterIndex}-${controller.layoutRevision}',
        ),
        controller: controller,
        layout: layout,
        highlights: chapterHighlights,
        selection: selection,
        registry: highlights == null ? null : _registry,
        onUserPageChanged: highlights == null ? null : _clearSelection,
      );
    } else {
      reader = _ScrollReader(
        key: ValueKey(
          'reader-scroll-${layout.chapterIndex}-${controller.layoutRevision}',
        ),
        controller: controller,
        layout: layout,
        highlights: chapterHighlights,
        selection: selection,
        registry: highlights == null ? null : _registry,
        onUserScroll: highlights == null ? null : _clearSelection,
      );
    }
    if (highlights == null) return reader;
    return Stack(
      key: _surfaceKey,
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPressStart: (details) =>
              _handleLongPressStart(details.globalPosition),
          onLongPressMoveUpdate: (details) =>
              _handleLongPressMove(details.globalPosition),
          onLongPressEnd: (_) => _handleLongPressEnd(),
          onLongPressCancel: _handleLongPressCancel,
          // Only claim taps while a selection is open: such a tap dismisses
          // the selection instead of reaching the reader page's page-turn
          // gesture. Without a selection the recognizer is not installed, so
          // the old tap-to-turn-page behaviour is unchanged.
          onTap: _selection != null ? _clearSelection : null,
          child: reader,
        ),
        if (_selection != null && !_dragging && _bubbleAnchor != null)
          _buildHighlightBubble(palette, highlights, layout),
      ],
    );
  }

  Widget _buildHighlightBubble(
    ReaderPalette palette,
    HighlightController highlights,
    ChapterLayout layout,
  ) {
    final selection = _selection!;
    final anchor = _bubbleAnchor!;
    final highlighted =
        highlights.highlightOverlapping(layout.chapterIndex, selection.range) !=
        null;
    return Positioned.fill(
      child: CustomSingleChildLayout(
        delegate: _HighlightBubbleLayout(anchor),
        child: HighlightPopover(
          palette: palette,
          highlighted: highlighted,
          busy: _busy,
          onPressed: _toggleSelection,
        ),
      ),
    );
  }

  void _clearSelection() {
    if (!mounted) return;
    if (_selection == null && _bubbleAnchor == null && !_dragging) return;
    setState(() {
      _selection = null;
      _dragging = false;
      _bubbleAnchor = null;
    });
  }

  // ---------------------------------------------------------------------
  // Long-press selection
  // ---------------------------------------------------------------------

  void _handleLongPressStart(Offset globalPosition) {
    final highlights = widget.highlightController;
    final controller = widget.controller;
    final chapter = controller.chapter;
    final layout = controller.layout;
    if (highlights == null || chapter == null || layout == null) return;
    final hit = _registry.hitTest(globalPosition);
    if (hit == null) {
      if (_selection != null) _clearSelection();
      return;
    }
    final block = _textBlockByParagraph(chapter, hit.line.paragraphIndex);
    if (block == null) return;
    final text = readerDisplayText(block);
    final word = _wordAt(text, hit.offsetInParagraph);
    if (word == null) {
      if (_selection != null) _clearSelection();
      return;
    }
    final range = HighlightRange(
      startParagraph: hit.line.paragraphIndex,
      startOffset: word.start,
      endParagraph: hit.line.paragraphIndex,
      endOffset: word.end,
    );
    setState(() {
      _selection = _Selection(
        chapterIndex: layout.chapterIndex,
        range: range,
        anchorParagraph: hit.line.paragraphIndex,
        anchorWordStart: word.start,
        anchorWordEnd: word.end,
      );
      _selectionChapterIndex = layout.chapterIndex;
      _selectionLayoutRevision = controller.layoutRevision;
      _selectionNavigationRevision = controller.navigationRevision;
      _dragging = true;
      _bubbleAnchor = null;
    });
  }

  void _handleLongPressMove(Offset globalPosition) {
    final selection = _selection;
    final controller = widget.controller;
    final chapter = controller.chapter;
    if (selection == null || !_dragging || chapter == null) return;
    final hit = _registry.hitTest(globalPosition);
    if (hit == null) return;
    if (_textBlockByParagraph(chapter, hit.line.paragraphIndex) == null) return;
    final next = _rangeForDrag(selection, hit);
    if (next.isEmpty || next.sameSpan(selection.range)) return;
    setState(() {
      _selection = _Selection(
        chapterIndex: selection.chapterIndex,
        range: next,
        anchorParagraph: selection.anchorParagraph,
        anchorWordStart: selection.anchorWordStart,
        anchorWordEnd: selection.anchorWordEnd,
      );
      _bubbleAnchor = null;
    });
  }

  /// Extends the anchor word to the character under the finger.
  ///
  /// Dragging before the anchor keeps the anchor word's end; dragging after it
  /// moves the end (or covers the anchor word entirely when dragging forward
  /// within the same paragraph). Crossing a paragraph boundary yields a
  /// [HighlightRange] that spans paragraphs.
  HighlightRange _rangeForDrag(_Selection anchor, _HighlightHit hit) {
    final paragraph = hit.line.paragraphIndex;
    final offset = hit.offsetInParagraph;
    final anchorParagraph = anchor.anchorParagraph;
    if (HighlightRange.comparePosition(
          paragraph,
          offset,
          anchorParagraph,
          anchor.anchorWordStart,
        ) <
        0) {
      return HighlightRange(
        startParagraph: paragraph,
        startOffset: offset,
        endParagraph: anchorParagraph,
        endOffset: anchor.anchorWordEnd,
      );
    }
    if (paragraph == anchorParagraph && offset < anchor.anchorWordEnd) {
      return HighlightRange(
        startParagraph: anchorParagraph,
        startOffset: anchor.anchorWordStart,
        endParagraph: anchorParagraph,
        endOffset: anchor.anchorWordEnd,
      );
    }
    return HighlightRange(
      startParagraph: anchorParagraph,
      startOffset: anchor.anchorWordStart,
      endParagraph: paragraph,
      endOffset: offset,
    );
  }

  void _handleLongPressEnd() {
    if (_selection == null) {
      _dragging = false;
      return;
    }
    setState(() {
      _dragging = false;
    });
    _scheduleBubbleAnchorSync();
  }

  void _handleLongPressCancel() {
    if (!_dragging) return;
    if (_selection == null) {
      _dragging = false;
      return;
    }
    setState(() {
      _dragging = false;
      _selection = null;
      _bubbleAnchor = null;
    });
  }

  void _scheduleBubbleAnchorSync() {
    if (_bubbleSyncScheduled) return;
    _bubbleSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bubbleSyncScheduled = false;
      if (!mounted) return;
      _syncBubbleAnchor();
    });
  }

  /// Positions the bubble just above the first selected glyph (below it when
  /// there is no room above). Geometry is read from the live [RenderParagraph]
  /// after layout, never from the long-press position, so it stays correct
  /// after line wraps.
  void _syncBubbleAnchor() {
    if (!mounted) return;
    final selection = _selection;
    if (selection == null) {
      if (_bubbleAnchor != null) {
        setState(() {
          _bubbleAnchor = null;
        });
      }
      return;
    }
    final stackBox = _surfaceKey.currentContext?.findRenderObject();
    if (stackBox is! RenderBox || !stackBox.hasSize) return;
    final line = _registry.lineForParagraph(selection.range.startParagraph);
    final render = line?.renderObject;
    if (line == null || render == null) {
      _clearSelection();
      return;
    }
    final plain = render.text.toPlainText();
    final localOffset = (selection.range.startOffset - line.paragraphStart)
        .clamp(0, plain.length)
        .toInt();
    Rect localRect;
    if (localOffset < plain.length) {
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: localOffset, extentOffset: localOffset + 1),
      );
      localRect = boxes.isNotEmpty
          ? Rect.fromLTRB(
              boxes.first.left,
              boxes.first.top,
              boxes.first.right,
              boxes.first.bottom,
            )
          : Rect.fromLTWH(0, 0, 2, math.max(1.0, line.height));
    } else {
      // The range begins exactly at the end of this paragraph (for example a
      // cross-paragraph selection whose first paragraph has no trailing
      // characters selected): fall back to a caret-sized rect there.
      final caret = render.getOffsetForCaret(
        TextPosition(offset: localOffset),
        Rect.fromLTWH(0, 0, 2, math.max(1.0, line.height)),
      );
      localRect = Rect.fromLTWH(
        caret.dx,
        caret.dy,
        2,
        math.max(1.0, line.height),
      );
    }
    final topLeft = stackBox.globalToLocal(
      render.localToGlobal(localRect.topLeft),
    );
    final bottomRight = stackBox.globalToLocal(
      render.localToGlobal(localRect.bottomRight),
    );
    final above = topLeft.dy >= 56.0;
    final next = _BubbleAnchor(
      point: Offset(topLeft.dx + 8, above ? topLeft.dy : bottomRight.dy),
      above: above,
    );
    if (_bubbleAnchor != next) {
      setState(() {
        _bubbleAnchor = next;
      });
    }
  }

  Future<void> _toggleSelection() async {
    final highlights = widget.highlightController;
    final selection = _selection;
    final controller = widget.controller;
    if (highlights == null || selection == null || _busy) return;
    if (selection.chapterIndex != controller.chapterIndex) return;
    setState(() {
      _busy = true;
    });
    try {
      await highlights.toggleAt(
        chapterIndex: selection.chapterIndex,
        range: selection.range,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _selection = null;
        _bubbleAnchor = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('高亮保存失败：$error')));
    }
  }
}

// ---------------------------------------------------------------------------
// Highlight models used by the widget layer
// ---------------------------------------------------------------------------

class _Selection {
  const _Selection({
    required this.chapterIndex,
    required this.range,
    required this.anchorParagraph,
    required this.anchorWordStart,
    required this.anchorWordEnd,
  });

  final int chapterIndex;
  final HighlightRange range;
  final int anchorParagraph;
  final int anchorWordStart;
  final int anchorWordEnd;
}

class _BubbleAnchor {
  const _BubbleAnchor({required this.point, required this.above});

  final Offset point;
  final bool above;

  @override
  bool operator ==(Object other) =>
      other is _BubbleAnchor && other.point == point && other.above == above;

  @override
  int get hashCode => Object.hash(point, above);
}

class _HighlightBubbleLayout extends SingleChildLayoutDelegate {
  const _HighlightBubbleLayout(this.anchor);

  final _BubbleAnchor anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(
      maxWidth: math.max(0.0, constraints.maxWidth - 16),
      maxHeight: constraints.maxHeight,
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 8.0;
    final maxLeft = math.max(margin, size.width - childSize.width - margin);
    final left = (anchor.point.dx - childSize.width / 2)
        .clamp(margin, maxLeft)
        .toDouble();
    double top;
    if (anchor.above) {
      top = anchor.point.dy - childSize.height - margin;
      if (top < 4) top = anchor.point.dy + margin;
    } else {
      top = anchor.point.dy + margin;
    }
    final maxTop = math.max(4.0, size.height - childSize.height - 4);
    top = top.clamp(4.0, maxTop).toDouble();
    return Offset(left, top);
  }

  @override
  bool shouldRelayout(covariant _HighlightBubbleLayout oldDelegate) =>
      oldDelegate.anchor != anchor;
}

// ---------------------------------------------------------------------------
// Live line registry: maps long-press / drag points to paragraph offsets
// ---------------------------------------------------------------------------

class _HighlightLine {
  _HighlightLine({
    required this.key,
    required this.context,
    required this.paragraphIndex,
    required this.paragraphStart,
    required this.height,
  });

  final Key key;
  final BuildContext context;

  /// Paragraph index in the chapter (`DocumentBlock.paragraphIndex`).
  int paragraphIndex;

  /// Paragraph offset of the first character rendered by this line/block.
  int paragraphStart;

  /// Line height used as the caret prototype for end-of-paragraph ranges.
  double height;

  RenderParagraph? get renderObject {
    final render = context.findRenderObject();
    if (render is RenderParagraph && render.attached && render.hasSize) {
      return render;
    }
    return null;
  }
}

class _HighlightHit {
  const _HighlightHit({required this.line, required this.offsetInParagraph});

  final _HighlightLine line;

  /// Paragraph-relative UTF-16 offset of the hit character boundary.
  final int offsetInParagraph;
}

class _HighlightLineRegistry {
  final Map<Key, _HighlightLine> _lines = <Key, _HighlightLine>{};

  void add(_HighlightLine line) {
    _lines[line.key] = line;
  }

  /// Removes [line] only if it is still the registered instance for its key.
  /// During a re-layout the replacement line can register the same key before
  /// the old state is disposed; deleting by key alone would drop the new line.
  void remove(_HighlightLine line) {
    if (identical(_lines[line.key], line)) {
      _lines.remove(line.key);
    }
  }

  _HighlightLine? lineForParagraph(int paragraphIndex) {
    for (final line in _lines.values) {
      if (line.paragraphIndex == paragraphIndex) return line;
    }
    return null;
  }

  /// Hit-tests [globalPosition] against the mounted text lines of the current
  /// chapter. A point inside a line wins; otherwise the nearest line within a
  /// small slop (finger-sized gap between lines or next to a line's end) is
  /// used so long-press selection still works at the edge of a line.
  _HighlightHit? hitTest(Offset globalPosition) {
    _HighlightLine? best;
    RenderParagraph? bestRender;
    Offset? bestLocal;
    var bestDistance = double.infinity;
    for (final line in _lines.values) {
      final render = line.renderObject;
      if (render == null) continue;
      final local = render.globalToLocal(globalPosition);
      final inside =
          local.dx >= 0 &&
          local.dx <= render.size.width &&
          local.dy >= 0 &&
          local.dy <= render.size.height;
      if (inside) {
        best = line;
        bestRender = render;
        bestLocal = local;
        bestDistance = 0;
        break;
      }
      final dx = local.dx < 0
          ? -local.dx
          : (local.dx > render.size.width ? local.dx - render.size.width : 0);
      final dy = local.dy < 0
          ? -local.dy
          : (local.dy > render.size.height ? local.dy - render.size.height : 0);
      final distance = math.sqrt(dx * dx + dy * dy);
      if (distance <= 16 && distance < bestDistance) {
        best = line;
        bestRender = render;
        bestLocal = local;
        bestDistance = distance;
      }
    }
    if (best == null || bestRender == null || bestLocal == null) return null;
    final plain = bestRender.text.toPlainText();
    final position = bestRender.getPositionForOffset(bestLocal);
    final offset = best.paragraphStart + position.offset.clamp(0, plain.length);
    return _HighlightHit(line: best, offsetInParagraph: offset);
  }
}

/// Stateful leaf wrapper that publishes its underlying [RenderParagraph] to
/// the registry for exactly as long as the widget is mounted.
class _SelectableLine extends StatefulWidget {
  const _SelectableLine({
    required this.registry,
    required this.lineKey,
    required this.paragraphIndex,
    required this.paragraphStart,
    required this.height,
    required this.child,
  });

  final _HighlightLineRegistry registry;
  final Key lineKey;
  final int paragraphIndex;
  final int paragraphStart;
  final double height;
  final Widget child;

  @override
  State<_SelectableLine> createState() => _SelectableLineState();
}

class _SelectableLineState extends State<_SelectableLine> {
  late _HighlightLine _line;

  @override
  void initState() {
    super.initState();
    _line = _createLine();
    widget.registry.add(_line);
  }

  _HighlightLine _createLine() {
    return _HighlightLine(
      key: widget.lineKey,
      context: context,
      paragraphIndex: widget.paragraphIndex,
      paragraphStart: widget.paragraphStart,
      height: widget.height,
    );
  }

  @override
  void didUpdateWidget(covariant _SelectableLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.registry != widget.registry ||
        oldWidget.lineKey != widget.lineKey) {
      oldWidget.registry.remove(_line);
      _line = _createLine();
      widget.registry.add(_line);
    } else {
      _line
        ..paragraphIndex = widget.paragraphIndex
        ..paragraphStart = widget.paragraphStart
        ..height = widget.height;
    }
  }

  @override
  void dispose() {
    widget.registry.remove(_line);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

// ---------------------------------------------------------------------------
// Word detection and inline highlight spans
// ---------------------------------------------------------------------------

/// Returns the half-open code-unit range of the non-whitespace run containing
/// (or nearest to) [offset]. Whitespace separates words; CJK text and
/// punctuation are treated as one run because no locale dictionary is
/// available offline.
({int start, int end})? _wordAt(String text, int offset) {
  if (text.isEmpty) return null;
  bool isWord(int index) {
    if (index < 0 || index >= text.length) return false;
    return text[index].trim().isNotEmpty;
  }

  final index = offset.clamp(0, text.length - 1).toInt();
  final int seed;
  if (isWord(index)) {
    seed = index;
  } else if (isWord(index - 1)) {
    seed = index - 1;
  } else if (isWord(index + 1)) {
    seed = index + 1;
  } else {
    return null;
  }
  var start = seed;
  while (start > 0 && isWord(start - 1)) {
    start--;
  }
  var end = seed + 1;
  while (end < text.length && isWord(end)) {
    end++;
  }
  return (start: start, end: end);
}

DocumentBlock? _textBlockByParagraph(ParsedChapter chapter, int paragraph) {
  for (final block in chapter.textBlocks) {
    if (block.paragraphIndex == paragraph) return block;
  }
  return null;
}

class _TextMark {
  const _TextMark({
    required this.start,
    required this.end,
    this.highlight,
    this.selected = false,
  });

  /// Offsets local to the rendered text segment.
  final int start;
  final int end;
  final HighlightStyle? highlight;
  final bool selected;
}

/// Intersects every highlight / the temporary selection with one rendered
/// segment (`[segmentStart, segmentEnd)` inside the paragraph). All inputs are
/// paragraph-relative original offsets; output marks are segment-local.
List<_TextMark> _marksForSegment({
  required int paragraphIndex,
  required int paragraphLength,
  required int segmentStart,
  required int segmentEnd,
  required List<Highlight> highlights,
  required HighlightRange? selection,
}) {
  final marks = <_TextMark>[];

  void addRange(
    HighlightRange range, {
    HighlightStyle? style,
    bool selected = false,
  }) {
    if (paragraphIndex < range.startParagraph ||
        paragraphIndex > range.endParagraph) {
      return;
    }
    var start = paragraphIndex == range.startParagraph ? range.startOffset : 0;
    var end = paragraphIndex == range.endParagraph
        ? range.endOffset
        : paragraphLength;
    start = start.clamp(0, paragraphLength).toInt();
    end = end.clamp(0, paragraphLength).toInt();
    final clippedStart = math.max(start, segmentStart);
    final clippedEnd = math.min(end, segmentEnd);
    if (clippedEnd <= clippedStart) return;
    marks.add(
      _TextMark(
        start: clippedStart - segmentStart,
        end: clippedEnd - segmentStart,
        highlight: style,
        selected: selected,
      ),
    );
  }

  for (final highlight in highlights) {
    addRange(highlight.range, style: highlight.style);
  }
  if (selection != null) {
    addRange(selection, selected: true);
  }
  return marks;
}

/// Builds the rendered text widget for one line (paged) or paragraph (scroll).
///
/// Without any mark this returns a plain [Text] — the pre-highlight widget
/// tree and its `find.text`-based tests keep working unchanged. Stored
/// highlights use the theme's translucent `palette.selection` background for
/// `HighlightStyle.highlight`, or a theme-accent underline for
/// `HighlightStyle.underline`. The transient selection uses a stronger accent
/// tint so it is distinguishable from the saved highlight underneath.
Widget _buildReaderText({
  required Key textKey,
  required String text,
  required TextStyle style,
  required ReaderPalette palette,
  required int paragraphIndex,
  required int paragraphLength,
  required int segmentStart,
  required int segmentEnd,
  required List<Highlight> highlights,
  required HighlightRange? selection,
  required bool singleLine,
}) {
  final marks = _marksForSegment(
    paragraphIndex: paragraphIndex,
    paragraphLength: paragraphLength,
    segmentStart: segmentStart,
    segmentEnd: segmentEnd,
    highlights: highlights,
    selection: selection,
  );
  if (marks.isEmpty) {
    return Text(
      text,
      key: textKey,
      style: style,
      // Geometry is measured with `TextScaler.noScaling` in chapter_layout.dart
      // and the page boxes have fixed heights, so the painted body text must
      // ignore the system font scale as well. The in-app font size slider still
      // flows through [style]; only the OS-level multiplier is dropped.
      textScaler: TextScaler.noScaling,
      maxLines: singleLine ? 1 : null,
      softWrap: !singleLine,
      overflow: singleLine ? TextOverflow.clip : null,
    );
  }
  final boundaries = <int>{0, text.length};
  for (final mark in marks) {
    boundaries
      ..add(mark.start.clamp(0, text.length).toInt())
      ..add(mark.end.clamp(0, text.length).toInt());
  }
  final sorted = boundaries.toList()..sort();
  final spans = <InlineSpan>[];
  for (var i = 0; i + 1 < sorted.length; i++) {
    final start = sorted[i];
    final end = sorted[i + 1];
    if (end <= start) continue;
    var selected = false;
    var hasHighlight = false;
    var hasUnderline = false;
    for (final mark in marks) {
      if (mark.start <= start && start < mark.end) {
        if (mark.selected) {
          selected = true;
        } else if (mark.highlight == HighlightStyle.underline) {
          hasUnderline = true;
        } else if (mark.highlight == HighlightStyle.highlight) {
          hasHighlight = true;
        }
      }
    }
    final Color? background;
    if (selected) {
      background = palette.accent.withValues(alpha: 0.42);
    } else if (hasHighlight) {
      background = palette.selection;
    } else {
      background = null;
    }
    spans.add(
      TextSpan(
        text: text.substring(start, end),
        style: TextStyle(
          backgroundColor: background,
          decoration: hasUnderline ? TextDecoration.underline : null,
          decorationColor: hasUnderline ? palette.accent : null,
          decorationThickness: hasUnderline ? 2 : null,
        ),
      ),
    );
  }
  return Text.rich(
    TextSpan(style: style, children: spans),
    key: textKey,
    // Highlighted / selected body text must use the same scale as the
    // no-scaling measurement, otherwise large system fonts clip line ends.
    textScaler: TextScaler.noScaling,
    maxLines: singleLine ? 1 : null,
    softWrap: !singleLine,
    overflow: singleLine ? TextOverflow.clip : null,
  );
}

// ---------------------------------------------------------------------------
// Paged mode
// ---------------------------------------------------------------------------

class _PagedReader extends StatefulWidget {
  const _PagedReader({
    super.key,
    required this.controller,
    required this.layout,
    this.highlights = const <Highlight>[],
    this.selection,
    this.registry,
    this.onUserPageChanged,
  });

  final ReaderController controller;
  final ChapterLayout layout;
  final List<Highlight> highlights;
  final HighlightRange? selection;
  final _HighlightLineRegistry? registry;
  final VoidCallback? onUserPageChanged;

  @override
  State<_PagedReader> createState() => _PagedReaderState();
}

class _PagedReaderState extends State<_PagedReader> {
  late final PageController _pageController;
  late int _shownPage;

  /// Refreshed on every build so the post-frame sync decides with the same
  /// MediaQuery that produced the frame requesting it.
  bool _reduceMotion = false;

  /// Identifies the latest page request. A post-frame callback left over from
  /// an older request (already superseded by a newer turn, a rebuild or the
  /// user dragging the PageView) must not move the pages again.
  int _syncRequest = 0;

  @override
  void initState() {
    super.initState();
    _shownPage = widget.controller.currentPageIndex
        .clamp(0, math.max(0, widget.layout.pageCount - 1))
        .toInt();
    _pageController = PageController(initialPage: _shownPage);
  }

  @override
  void didUpdateWidget(covariant _PagedReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    final pageCount = widget.layout.pageCount;
    final target = widget.controller.currentPageIndex
        .clamp(0, math.max(0, pageCount - 1))
        .toInt();
    if (target == _shownPage) return;
    final previous = _shownPage;
    _shownPage = target;
    final request = ++_syncRequest;
    if (pageCount <= 0) return;
    // An adjacent programmatic turn (edge tap → nextPage()/previousPage())
    // glides to the target page. Larger jumps inside the same chapter (TOC,
    // bookmark or progress restores) keep the instant-jump behaviour; chapter
    // changes and reflows rebuild this state with a fresh PageController.
    final animate = (target - previous).abs() == 1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request != _syncRequest || target != _shownPage) return;
      widget.onUserPageChanged?.call();
      if (!mounted || request != _syncRequest || !_pageController.hasClients) {
        return;
      }
      final currentPageCount = widget.layout.pageCount;
      if (currentPageCount <= 0) return;
      final safeTarget = target.clamp(0, currentPageCount - 1).toInt();
      if (!animate || _reduceMotion) {
        _pageController.jumpToPage(safeTarget);
        return;
      }
      unawaited(
        _pageController.animateToPage(
          safeTarget,
          duration: readerPageTurnDuration,
          curve: readerPageTurnCurve,
        ),
      );
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.maybeOf(context);
    _reduceMotion =
        mediaQuery != null &&
        (mediaQuery.disableAnimations || mediaQuery.accessibleNavigation);
    final layout = widget.layout;
    final appearance = widget.controller.appearance;
    final palette = widget.controller.palette;
    final style = readerBodyStyle(appearance, palette);
    final paragraphLengths = <int, int>{
      for (final block in layout.chapter.textBlocks)
        block.paragraphIndex: readerDisplayText(block).length,
    };
    return PageView.builder(
      key: const ValueKey('text-reader-paged-view'),
      controller: _pageController,
      itemCount: layout.pageCount,
      onPageChanged: (index) {
        // A real page change (drag, fling or our own animation crossing the
        // midpoint) supersedes any programmatic sync still waiting for a frame.
        _syncRequest++;
        _shownPage = index;
        widget.controller.setPageFromView(index);
        widget.onUserPageChanged?.call();
      },
      itemBuilder: (context, index) {
        return ColoredBox(
          key: ValueKey('text-reader-page-$index'),
          color: palette.background,
          child: Padding(
            padding: EdgeInsets.all(appearance.pageMargin),
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: SizedBox(
                width: layout.contentWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in layout.pages[index].entries)
                      _PagedEntry(
                        entry: entry,
                        style: style,
                        palettes: palette,
                        width: layout.contentWidth,
                        paragraphLength:
                            paragraphLengths[entry.paragraphIndex] ?? 0,
                        highlights: widget.highlights,
                        selection: widget.selection,
                        registry: widget.registry,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PagedEntry extends StatelessWidget {
  const _PagedEntry({
    required this.entry,
    required this.style,
    required this.palettes,
    required this.width,
    required this.paragraphLength,
    this.highlights = const <Highlight>[],
    this.selection,
    this.registry,
  });

  final ReaderPageEntry entry;
  final TextStyle style;
  final ReaderPalette palettes;
  final double width;
  final int paragraphLength;
  final List<Highlight> highlights;
  final HighlightRange? selection;
  final _HighlightLineRegistry? registry;

  @override
  Widget build(BuildContext context) {
    if (entry.kind == DocumentBlockKind.image) {
      final bytes = entry.imageBytes;
      return Padding(
        padding: EdgeInsets.only(top: entry.gapBefore),
        child: SizedBox(
          width: width,
          height: entry.height,
          child: bytes == null || bytes.isEmpty
              ? Center(
                  child: Text(
                    entry.alt?.isNotEmpty == true ? entry.alt! : '[图片]',
                    style: TextStyle(fontSize: 13, color: palettes.mutedInk),
                  ),
                )
              : Image.memory(
                  bytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  semanticLabel: entry.alt,
                  errorBuilder: (context, error, stackTrace) {
                    return Center(
                      child: Text(
                        entry.alt?.isNotEmpty == true ? entry.alt! : '[图片]',
                        style: TextStyle(
                          fontSize: 13,
                          color: palettes.mutedInk,
                        ),
                      ),
                    );
                  },
                ),
        ),
      );
    }
    final Widget lineText = _buildReaderText(
      textKey: ValueKey(
        'text-reader-paged-line-${entry.paragraphIndex}-${entry.lineStart}',
      ),
      text: entry.text,
      style: style,
      palette: palettes,
      paragraphIndex: entry.paragraphIndex,
      paragraphLength: paragraphLength,
      segmentStart: entry.lineStart,
      segmentEnd: entry.lineEnd,
      highlights: highlights,
      selection: selection,
      singleLine: true,
    );
    final registry = this.registry;
    final Widget child = registry == null
        ? lineText
        : _SelectableLine(
            registry: registry,
            lineKey: ValueKey(
              'hl-line-paged-${entry.paragraphIndex}-${entry.lineStart}',
            ),
            paragraphIndex: entry.paragraphIndex,
            paragraphStart: entry.lineStart,
            height: entry.height,
            child: lineText,
          );
    return Padding(
      padding: EdgeInsets.only(top: entry.gapBefore),
      child: SizedBox(width: width, height: entry.height, child: child),
    );
  }
}

// ---------------------------------------------------------------------------
// Continuous scroll mode
// ---------------------------------------------------------------------------

class _ScrollReader extends StatefulWidget {
  const _ScrollReader({
    super.key,
    required this.controller,
    required this.layout,
    this.highlights = const <Highlight>[],
    this.selection,
    this.registry,
    this.onUserScroll,
  });

  final ReaderController controller;
  final ChapterLayout layout;
  final List<Highlight> highlights;
  final HighlightRange? selection;
  final _HighlightLineRegistry? registry;
  final VoidCallback? onUserScroll;

  @override
  State<_ScrollReader> createState() => _ScrollReaderState();
}

class _ScrollReaderState extends State<_ScrollReader> {
  late final ScrollController _scrollController;
  late int _navigationRevision;
  bool _programmaticJump = false;

  double get _maxScroll {
    final layout = widget.layout;
    return math.max(
      0.0,
      layout.totalScrollExtent +
          widget.controller.appearance.pageMargin * 2 -
          layout.viewport.height,
    );
  }

  double _offsetForAnchor(ReadingAnchor anchor) {
    return widget.layout
        .scrollOffsetForAnchor(anchor)
        .clamp(0.0, _maxScroll)
        .toDouble();
  }

  @override
  void initState() {
    super.initState();
    _navigationRevision = widget.controller.navigationRevision;
    final offset = _offsetForAnchor(widget.controller.anchor);
    _scrollController = ScrollController(initialScrollOffset: offset);
    _scrollController.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant _ScrollReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller.navigationRevision != _navigationRevision) {
      _navigationRevision = widget.controller.navigationRevision;
      _jumpToAnchorAfterFrame(widget.controller.anchor);
    }
  }

  void _jumpToAnchorAfterFrame(ReadingAnchor anchor) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final target = _offsetForAnchor(anchor);
      _programmaticJump = true;
      _scrollController.jumpTo(target);
      _programmaticJump = false;
    });
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    // User-driven scrolling invalidates the temporary selection; programmatic
    // jumps do not reach here because _onScroll ignores them.
    if (notification.depth == 0 &&
        notification is ScrollStartNotification &&
        notification.dragDetails != null &&
        !_programmaticJump) {
      widget.onUserScroll?.call();
    }
    return false;
  }

  void _onScroll() {
    if (_programmaticJump || !_scrollController.hasClients) return;
    final layout = widget.layout;
    // Block offsets describe both the ListView's scroll offset and its layout
    // within that scrollable. The outer padding only moves the content away
    // from the viewport edge; it is not an extra scroll delta. Subtracting the
    // page margin here would report the previous paragraph as soon as the user
    // scrolls one pixel past a paragraph boundary.
    final contentOffset = _scrollController.offset;
    final blockIndex = layout.blockIndexForScrollOffset(
      math.max(0.0, contentOffset),
    );
    if (blockIndex < 0 || blockIndex >= layout.chapter.blocks.length) return;
    final block = layout.chapter.blocks[blockIndex];
    if (block.kind != DocumentBlockKind.text) return;
    widget.controller.updateScrollAnchor(
      ReadingAnchor(
        chapterIndex: layout.chapterIndex,
        paragraphIndex: block.paragraphIndex,
      ),
    );
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final appearance = widget.controller.appearance;
    final palette = widget.controller.palette;
    final style = readerBodyStyle(appearance, palette);
    final imageHeight = math.max(
      24.0,
      math.min(layout.contentWidth * 0.72, layout.contentHeight * 0.58),
    );
    return NotificationListener<ScrollNotification>(
      onNotification: _handleScrollNotification,
      child: ListView.builder(
        key: const ValueKey('text-reader-scroll-view'),
        controller: _scrollController,
        padding: EdgeInsets.all(appearance.pageMargin),
        itemCount: layout.chapter.blocks.length,
        itemBuilder: (context, index) {
          final block = layout.chapter.blocks[index];
          final gap = index == 0 ? 0.0 : appearance.paragraphSpacing;
          if (block.kind == DocumentBlockKind.image) {
            final bytes = block.imageBytes;
            return Padding(
              padding: EdgeInsets.only(top: gap),
              child: SizedBox(
                key: ValueKey('text-reader-scroll-block-$index'),
                width: layout.contentWidth,
                height: imageHeight,
                child: bytes == null || bytes.isEmpty
                    ? Center(
                        child: Text(
                          block.alt?.isNotEmpty == true ? block.alt! : '[图片]',
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.mutedInk,
                          ),
                        ),
                      )
                    : Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        semanticLabel: block.alt,
                        errorBuilder: (context, error, stackTrace) {
                          return Center(
                            child: Text(
                              block.alt?.isNotEmpty == true
                                  ? block.alt!
                                  : '[图片]',
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.mutedInk,
                              ),
                            ),
                          );
                        },
                      ),
              ),
            );
          }
          final text = readerDisplayText(block);
          final textWidget = _buildReaderText(
            textKey: ValueKey('text-reader-scroll-block-$index'),
            text: text,
            style: style,
            palette: palette,
            paragraphIndex: block.paragraphIndex,
            paragraphLength: text.length,
            segmentStart: 0,
            segmentEnd: text.length,
            highlights: widget.highlights,
            selection: widget.selection,
            singleLine: false,
          );
          final registry = widget.registry;
          final Widget child = registry == null
              ? textWidget
              : _SelectableLine(
                  registry: registry,
                  lineKey: ValueKey('hl-line-scroll-${block.paragraphIndex}'),
                  paragraphIndex: block.paragraphIndex,
                  paragraphStart: 0,
                  height: (style.fontSize ?? 18) * (style.height ?? 1.2) + 2,
                  child: textWidget,
                );
          return Padding(
            padding: EdgeInsets.only(top: gap),
            child: child,
          );
        },
      ),
    );
  }
}
