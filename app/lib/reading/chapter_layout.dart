import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/document.dart';
import '../models/reader_appearance.dart';
import '../models/reading_anchor.dart';
import '../theme/reader_palette.dart';

/// The body style shared by measurement, paged painting, and scroll mode.
TextStyle readerBodyStyle(ReaderAppearance appearance, ReaderPalette palette) {
  return TextStyle(
    // Measurement and rendering must use exactly the same typography. With
    // inherit: true, Text merges this style into the ambient DefaultTextStyle
    // (Material body text adds letter spacing on a device) while TextPainter
    // measures the raw style. Long lines then render wider than measured and
    // their last glyph is clipped at the page edge.
    inherit: false,
    fontFamily: appearance.effectiveFontFamily,
    fontFamilyFallback: appearance.effectiveFontFallback,
    fontSize: appearance.fontSize,
    height: appearance.lineHeight,
    color: palette.ink,
  );
}

/// One-to-one newline normalization keeps paragraph-local character offsets
/// identical between the parser's block and what TextPainter lays out.
String readerDisplayText(DocumentBlock block) {
  return block.text.replaceAll('\r', ' ').replaceAll('\n', ' ');
}

class ReaderPageEntry {
  const ReaderPageEntry.text({
    required this.blockIndex,
    required this.paragraphIndex,
    required this.lineStart,
    required this.lineEnd,
    required this.chapterStart,
    required this.chapterEnd,
    required this.text,
    required this.height,
    required this.gapBefore,
  }) : kind = DocumentBlockKind.text,
       imageBytes = null,
       alt = null;

  const ReaderPageEntry.image({
    required this.blockIndex,
    required this.paragraphIndex,
    required this.imageBytes,
    required this.alt,
    required this.height,
    required this.gapBefore,
  }) : kind = DocumentBlockKind.image,
       lineStart = 0,
       lineEnd = 0,
       chapterStart = 0,
       chapterEnd = 0,
       text = '';

  final DocumentBlockKind kind;
  final int blockIndex;
  final int paragraphIndex;

  /// Offsets are UTF-16 indexes inside the original paragraph, and
  /// [chapterStart]/[chapterEnd] use the chapter's normalized plainText.
  final int lineStart;
  final int lineEnd;
  final int chapterStart;
  final int chapterEnd;
  final String text;
  final Uint8List? imageBytes;
  final String? alt;
  final double height;

  /// Paragraph spacing rendered immediately above this entry. It is zero at a
  /// page top and zero for continuation lines of one paragraph.
  final double gapBefore;
}

class ChapterPage {
  const ChapterPage({required this.entries, required this.usedHeight});

  final List<ReaderPageEntry> entries;
  final double usedHeight;

  int get textLength =>
      entries.where((e) => e.kind == DocumentBlockKind.text).length;
}

/// A single chapter's geometry in both reading modes.
///
/// Paged entries contain already wrapped lines and never exceed the page's
/// content height. [blockOffsets] and [blockExtents] are the scroll-mode
/// equivalent measured with the exact same TextStyle. Only this chapter is
/// held in memory; neighboring chapters are fetched separately.
class ChapterLayout {
  ChapterLayout({
    required this.chapter,
    required this.viewport,
    required this.contentWidth,
    required this.contentHeight,
    required this.pages,
    required this.blockOffsets,
    required this.blockExtents,
    required this.totalScrollExtent,
  });

  final ParsedChapter chapter;
  final Size viewport;
  final double contentWidth;
  final double contentHeight;
  final List<ChapterPage> pages;
  final List<double> blockOffsets;
  final List<double> blockExtents;
  final double totalScrollExtent;

  int get pageCount => pages.length;

  int get chapterIndex => chapter.index;

  /// Returns the anchor at the first text line of [pageIndex]. An image-only
  /// page falls back to the nearest following/previous text block.
  ReadingAnchor anchorForPage(int pageIndex) {
    if (pages.isEmpty) {
      return ReadingAnchor(chapterIndex: chapterIndex);
    }
    final clamped = pageIndex.clamp(0, pages.length - 1).toInt();
    for (var p = clamped; p < pages.length; p++) {
      final entry = _firstText(pages[p]);
      if (entry != null) return _anchorAt(entry, entry.lineStart);
    }
    for (var p = clamped - 1; p >= 0; p--) {
      final entry = _firstText(pages[p]);
      if (entry != null) return _anchorAt(entry, entry.lineStart);
    }
    return ReadingAnchor(chapterIndex: chapterIndex);
  }

  ReaderPageEntry? _firstText(ChapterPage page) {
    for (final entry in page.entries) {
      if (entry.kind == DocumentBlockKind.text) return entry;
    }
    return null;
  }

  ReadingAnchor _anchorAt(ReaderPageEntry entry, int offset) {
    return ReadingAnchor(
      chapterIndex: chapterIndex,
      paragraphIndex: entry.paragraphIndex,
      charOffset: offset,
    );
  }

  /// Converts a logical position to a page without consulting pixel offsets.
  ///
  /// The scan checks every line of the paragraph, so an anchor that starts in
  /// the middle of a long paragraph still lands on the page that contains that
  /// exact character. If the chapter is resized and the same paragraph now
  /// spans a different page count this naturally resolves to the new page.
  int pageIndexForAnchor(ReadingAnchor anchor) {
    if (pages.isEmpty) return 0;
    final offset = math.max(0, anchor.charOffset);
    int? lastPageOfParagraph;
    for (var p = 0; p < pages.length; p++) {
      for (final entry in pages[p].entries) {
        if (entry.kind != DocumentBlockKind.text ||
            entry.paragraphIndex != anchor.paragraphIndex) {
          continue;
        }
        lastPageOfParagraph = p;
        if (offset >= entry.lineStart && offset < entry.lineEnd) {
          return p;
        }
      }
    }
    return lastPageOfParagraph ?? 0;
  }

  /// Maps a paragraph anchor to the top of that block in scroll mode.
  double scrollOffsetForAnchor(ReadingAnchor anchor) {
    for (var i = 0; i < chapter.blocks.length; i++) {
      final block = chapter.blocks[i];
      if (block.kind == DocumentBlockKind.text &&
          block.paragraphIndex == anchor.paragraphIndex) {
        return blockOffsets[i];
      }
    }
    return 0;
  }

  /// First block whose extent contains [offset]; used to report scroll anchors.
  int blockIndexForScrollOffset(double offset) {
    if (chapter.blocks.isEmpty) return 0;
    final target = math.max(0.0, offset);
    var low = 0;
    var high = blockOffsets.length - 1;
    var answer = 0;
    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (blockOffsets[mid] <= target + 0.5) {
        answer = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }
    return answer;
  }
}

/// Clamps a possibly stale saved position to an actual text paragraph. Image
/// blocks have no editable character offset, so a missing paragraph resolves
/// to the next text block (or the previous one at the end of the chapter).
ReadingAnchor clampAnchorToChapter(
  ReadingAnchor anchor,
  ParsedChapter chapter,
) {
  DocumentBlock? exact;
  DocumentBlock? following;
  DocumentBlock? previous;
  for (final block in chapter.blocks) {
    if (block.kind != DocumentBlockKind.text) continue;
    if (block.paragraphIndex == anchor.paragraphIndex) {
      exact = block;
      break;
    }
    if (block.paragraphIndex < anchor.paragraphIndex) previous = block;
    if (block.paragraphIndex > anchor.paragraphIndex && following == null) {
      following = block;
    }
  }
  final target = exact ?? following ?? previous;
  if (target == null) return ReadingAnchor(chapterIndex: chapter.index);
  final offset = exact == null
      ? 0
      : anchor.charOffset.clamp(0, target.text.length).toInt();
  return ReadingAnchor(
    chapterIndex: chapter.index,
    paragraphIndex: target.paragraphIndex,
    charOffset: offset,
  );
}

/// Measures and slices a chapter for one viewport and appearance.
///
/// The algorithm is intentionally deterministic: each paragraph is laid out
/// once at the content width, its wrapped lines are sliced with
/// [TextPainter.getLineBoundary], and lines are packed until the next one would
/// exceed the page's content height. A line is never dropped; long paragraphs
/// therefore continue on the following page.
ChapterLayout buildChapterLayout({
  required ParsedChapter chapter,
  required Size viewport,
  required ReaderAppearance appearance,
}) {
  final safeWidth = math.max(1.0, viewport.width);
  final safeHeight = math.max(1.0, viewport.height);
  final margin = math.max(0.0, appearance.pageMargin);
  final contentWidth = math.max(1.0, safeWidth - margin * 2);
  final contentHeight = math.max(1.0, safeHeight - margin * 2);
  final palette = ReaderPalettes.of(appearance.palette);
  final style = readerBodyStyle(appearance, palette);

  final pageEntries = <List<ReaderPageEntry>>[<ReaderPageEntry>[]];
  final pageUsed = <double>[0];
  final blockOffsets = <double>[];
  final blockExtents = <double>[];
  var running = 0.0;

  for (var blockIndex = 0; blockIndex < chapter.blocks.length; blockIndex++) {
    final block = chapter.blocks[blockIndex];
    final gapBeforeBlock = blockIndex == 0 ? 0.0 : appearance.paragraphSpacing;
    blockOffsets.add(running);

    if (block.kind == DocumentBlockKind.image) {
      final imageHeight = math.max(
        24.0,
        math.min(contentWidth * 0.72, contentHeight * 0.58),
      );
      var gap = pageEntries.last.isEmpty ? 0.0 : appearance.paragraphSpacing;
      if (pageUsed.last > 0 &&
          pageUsed.last + gap + imageHeight > contentHeight) {
        pageEntries.add(<ReaderPageEntry>[]);
        pageUsed.add(0);
        gap = 0;
      }
      if (pageEntries.last.isEmpty) gap = 0;
      pageEntries.last.add(
        ReaderPageEntry.image(
          blockIndex: blockIndex,
          paragraphIndex: block.paragraphIndex,
          imageBytes: block.imageBytes,
          alt: block.alt,
          height: imageHeight,
          gapBefore: gap,
        ),
      );
      pageUsed[pageUsed.length - 1] += gap + imageHeight;
      blockExtents.add(gapBeforeBlock + imageHeight);
      running += gapBeforeBlock + imageHeight;
      continue;
    }

    final text = readerDisplayText(block);
    final lines = _measureLines(
      text: text,
      style: style,
      maxWidth: contentWidth,
    );
    var blockContentHeight = 0.0;
    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex];
      blockContentHeight += line.height;
      var gap = (lineIndex == 0 && pageEntries.last.isNotEmpty)
          ? appearance.paragraphSpacing
          : 0.0;
      if (pageUsed.last > 0 &&
          pageUsed.last + gap + line.height > contentHeight) {
        pageEntries.add(<ReaderPageEntry>[]);
        pageUsed.add(0);
        gap = 0;
      }
      if (pageEntries.last.isEmpty) gap = 0;
      pageEntries.last.add(
        ReaderPageEntry.text(
          blockIndex: blockIndex,
          paragraphIndex: block.paragraphIndex,
          lineStart: line.start,
          lineEnd: line.end,
          chapterStart: block.start + line.start,
          chapterEnd: block.start + line.end,
          text: line.text,
          height: line.height,
          gapBefore: gap,
        ),
      );
      pageUsed[pageUsed.length - 1] += gap + line.height;
    }
    blockExtents.add(gapBeforeBlock + blockContentHeight);
    running += gapBeforeBlock + blockContentHeight;
  }

  final pages = <ChapterPage>[
    for (var i = 0; i < pageEntries.length; i++)
      ChapterPage(
        entries: List<ReaderPageEntry>.unmodifiable(pageEntries[i]),
        usedHeight: pageUsed[i],
      ),
  ];

  return ChapterLayout(
    chapter: chapter,
    viewport: viewport,
    contentWidth: contentWidth,
    contentHeight: contentHeight,
    pages: List<ChapterPage>.unmodifiable(pages),
    blockOffsets: List<double>.unmodifiable(blockOffsets),
    blockExtents: List<double>.unmodifiable(blockExtents),
    totalScrollExtent: running,
  );
}

class _MeasuredLine {
  const _MeasuredLine({
    required this.text,
    required this.start,
    required this.end,
    required this.height,
  });

  final String text;
  final int start;
  final int end;
  final double height;
}

List<_MeasuredLine> _measureLines({
  required String text,
  required TextStyle style,
  required double maxWidth,
}) {
  if (text.isEmpty) return const <_MeasuredLine>[];
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
    locale: const Locale('zh', 'CN'),
  )..layout(maxWidth: maxWidth);
  try {
    final metrics = painter.computeLineMetrics();
    final lines = <_MeasuredLine>[];
    var start = 0;
    for (var i = 0; i < metrics.length && start < text.length; i++) {
      final boundary = painter.getLineBoundary(TextPosition(offset: start));
      var end = boundary.end;
      if (end <= start) end = math.min(text.length, start + 1);
      if (end > text.length) end = text.length;
      lines.add(
        _MeasuredLine(
          text: text.substring(start, end),
          start: start,
          end: end,
          height: metrics[i].height,
        ),
      );
      start = end;
    }
    // TextPainter normally provides one metric per wrapped line. If a platform
    // returns fewer metrics, keep the remaining characters instead of losing
    // the paragraph's tail.
    if (start < text.length) {
      final fallbackHeight = painter.height > 0
          ? math.max(
              metrics.isEmpty ? 0.0 : metrics.last.height,
              painter.height,
            )
          : style.fontSize! * (style.height ?? 1.2);
      lines.add(
        _MeasuredLine(
          text: text.substring(start),
          start: start,
          end: text.length,
          height: fallbackHeight,
        ),
      );
    }
    return lines;
  } finally {
    painter.dispose();
  }
}
