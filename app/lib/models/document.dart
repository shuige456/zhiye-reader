import 'dart:typed_data';

/// The three content kinds a chapter may contain.
enum DocumentBlockKind { text, image }

/// One addressable block in a chapter.
///
/// `start` and `end` are character offsets inside the chapter's normalized
/// plain text. Reading positions and highlights use (block index, offset),
/// never rendered page numbers or screen coordinates.
class DocumentBlock {
  const DocumentBlock.text({
    required this.paragraphIndex,
    required this.text,
    required this.start,
    required this.end,
  }) : kind = DocumentBlockKind.text,
       imageBytes = null,
       alt = null;

  const DocumentBlock.image({
    required this.paragraphIndex,
    required this.imageBytes,
    this.alt,
  }) : kind = DocumentBlockKind.image,
       text = '',
       start = 0,
       end = 0;

  final DocumentBlockKind kind;
  final int paragraphIndex;
  final String text;
  final int start;
  final int end;
  final Uint8List? imageBytes;
  final String? alt;
}

/// A chapter whose blocks have been loaded for reading.
class ParsedChapter {
  const ParsedChapter({
    required this.index,
    required this.title,
    required this.blocks,
    required this.plainText,
    this.anchorParagraphs = const {},
  });

  final int index;
  final String title;
  final List<DocumentBlock> blocks;
  final String plainText;

  /// Optional mapping from source anchor ids to block indexes within this
  /// chapter. Formats without anchors leave this empty.
  final Map<String, int> anchorParagraphs;

  Iterable<DocumentBlock> get textBlocks =>
      blocks.where((b) => b.kind == DocumentBlockKind.text);

  /// Builds line-based paragraphs with stable character offsets.
  factory ParsedChapter.fromPlainText({
    required int index,
    required String title,
    required String text,
  }) {
    final lines = text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n');
    final blocks = <DocumentBlock>[];
    final plain = StringBuffer();
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (plain.isNotEmpty) plain.write('\n');
      final start = plain.length;
      plain.write(line);
      blocks.add(
        DocumentBlock.text(
          paragraphIndex: blocks.length,
          text: line,
          start: start,
          end: plain.length,
        ),
      );
    }
    return ParsedChapter(
      index: index,
      title: title,
      blocks: List.unmodifiable(blocks),
      plainText: plain.toString(),
    );
  }
}

/// Lightweight chapter metadata used to show a table of contents.
class DocumentChapterInfo {
  const DocumentChapterInfo({
    required this.index,
    required this.id,
    required this.title,
    this.charCount,
  });

  final int index;
  final String id;
  final String title;

  /// Number of characters when the format can expose it without parsing the
  /// chapter. EPUB spine entries are lazy, so their final count is unknown
  /// until [DocumentSource.loadChapter] returns (null means "not known yet").
  final int? charCount;
}

/// A table-of-contents entry. It may target a whole chapter or an anchor
/// inside that chapter. [depth] is 0 for top-level entries.
class TocEntry {
  const TocEntry({
    required this.title,
    required this.chapterIndex,
    this.anchor,
    this.depth = 0,
  });

  final String title;
  final int chapterIndex;
  final String? anchor;
  final int depth;
}

/// Book-level metadata shared by every local document format.
class DocumentMetadata {
  const DocumentMetadata({
    required this.bookId,
    required this.title,
    required this.author,
    required this.formatLabel,
  });

  final String bookId;
  final String title;
  final String author;
  final String formatLabel;
}

/// Format-neutral safety limits. Parsers reject inputs that cannot be laid out
/// without blocking the UI instead of letting a malformed block exhaust memory.
abstract final class DocumentLimits {
  /// Longest single paragraph a reader may ask the text layout to measure.
  static const int maxBlockCharacters = 200000;

  /// Longest physical TXT line accepted while streaming the index.
  static const int maxLineBytes = 256 * 1024;
}

/// A readable local document, whatever its on-disk format.
abstract class DocumentSource {
  String get bookId;
  String get title;
  String get author;
  String get formatLabel;
  DocumentMetadata get metadata;
  List<DocumentChapterInfo> get chapters;
  List<TocEntry> get toc;
  Future<ParsedChapter> loadChapter(int index);
  Future<void> dispose();
}

/// User-facing, already localized failure that pages can show without
/// exposing exception internals.
class ReaderDocumentException implements Exception {
  const ReaderDocumentException(this.message);
  final String message;

  @override
  String toString() => message;
}
