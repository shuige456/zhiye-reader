import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pdf_reader/pdf_reader.dart';

import '../models/document.dart';

/// A PDF opened through the pure-Dart parser, exposed through the same
/// document contract as EPUB so higher layers never need format branches for
/// metadata, chapters, plain text or outline lookup.
class PdfBookSource implements DocumentSource {
  PdfBookSource._(
    this._document, {
    required this.bookId,
    required this.title,
    required this.author,
  }) {
    _buildIndexes();
  }

  void _buildIndexes() {
    _chapters = List.unmodifiable(<DocumentChapterInfo>[
      for (var i = 0; i < _document.pages.length; i++)
        DocumentChapterInfo(
          index: i,
          id: 'page-${i + 1}',
          title: '第 ${i + 1} 页',
          charCount: _document.pages[i].plainText.length,
        ),
    ]);
    _toc = List.unmodifiable(
      outlineToToc(
        _withoutInferredOutline(_document.bookmarks),
        _document.pages.length,
      ),
    );
  }

  /// Reads and parses a local PDF. Missing files and unreadable paths become
  /// localized [ReaderDocumentException]s so the reader can show a calm notice.
  static Future<PdfBookSource> openFile({
    required String path,
    required String bookId,
    String? fallbackTitle,
  }) async {
    final Uint8List bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on Object catch (_) {
      throw const ReaderDocumentException('找不到这本书的文件');
    }
    return fromBytes(
      bytes: bytes,
      bookId: bookId,
      fallbackTitle: fallbackTitle ?? p.basenameWithoutExtension(path),
    );
  }

  /// Parses bytes synchronously. Rejects empty, malformed, encrypted and
  /// page-less PDFs before they reach a reader surface.
  static PdfBookSource fromBytes({
    required Uint8List bytes,
    required String bookId,
    String? fallbackTitle,
  }) {
    if (bytes.isEmpty) {
      throw const ReaderDocumentException('这个 PDF 是空文件');
    }
    if (!_containsAscii(bytes, '%PDF-')) {
      throw const ReaderDocumentException('无法打开这个 PDF：文件可能已损坏');
    }
    // Reject an actual encryption dictionary entry before the parser tries to
    // walk unreadable objects, so the user still gets the dedicated message.
    // This is a structural check: a title, bookmark, comment or content
    // stream that merely mentions "/Encrypt" is not an encrypted document.
    if (_hasEncryptionReference(bytes)) {
      throw const ReaderDocumentException('这个 PDF 已加密，当前版本无法打开');
    }
    // The bundled parser is deliberately forgiving and can still return pages
    // for a truncated file. A real PDF ends with an EOF marker; requiring it
    // keeps half-downloaded files from masquerading as readable books.
    if (!_containsAscii(bytes, '%%EOF')) {
      throw const ReaderDocumentException('无法打开这个 PDF：文件可能已损坏');
    }
    // The parser's last-resort fallback invents a blank first page even when
    // there are no page objects at all. Require at least one explicit page
    // dictionary so a header-only file is not presented as a readable book.
    final raw = latin1.decode(bytes, allowInvalid: true);
    if (!RegExp(r'/Type\s*/Page\b(?!s)').hasMatch(raw)) {
      throw const ReaderDocumentException('无法打开这个 PDF：文件可能已损坏');
    }

    final PdfDocument document;
    try {
      document = PdfDocument.fromBytes(bytes);
    } on Object catch (_) {
      throw const ReaderDocumentException('无法打开这个 PDF：文件可能已损坏');
    }
    // `document.metadata.isEncrypted` is not consulted: pdf_reader sets it
    // from a raw substring match over the whole file, which is exactly the
    // false positive that the structural check above replaces.
    if (document.pages.isEmpty) {
      throw const ReaderDocumentException('无法打开这个 PDF：文件可能已损坏');
    }

    final fallback = fallbackTitle?.trim() ?? '';
    final metadataTitle = document.metadata.title?.trim() ?? '';
    final title = metadataTitle.isNotEmpty
        ? metadataTitle
        : (fallback.isNotEmpty ? fallback : '未命名 PDF');
    final metadataAuthor = document.metadata.author?.trim() ?? '';
    return PdfBookSource._(
      document,
      bookId: bookId,
      title: title,
      author: metadataAuthor.isNotEmpty ? metadataAuthor : '佚名',
    );
  }

  @override
  final String bookId;
  @override
  final String title;
  @override
  final String author;
  @override
  String get formatLabel => 'PDF';
  @override
  DocumentMetadata get metadata => DocumentMetadata(
    bookId: bookId,
    title: title,
    author: author,
    formatLabel: formatLabel,
  );

  late final List<DocumentChapterInfo> _chapters;
  @override
  List<DocumentChapterInfo> get chapters => _chapters;

  late final List<TocEntry> _toc;
  @override
  List<TocEntry> get toc => _toc;

  final PdfDocument _document;
  final LinkedHashMap<int, ParsedChapter> _cache = LinkedHashMap();
  bool _disposed = false;

  /// Number of pages, handy for the PDF view without exposing its internals.
  int get pageCount => _document.pages.length;

  /// Source bytes were parsed eagerly, so page lookup is synchronous for the
  /// render surface.
  PdfPageData pageAt(int index) {
    if (_disposed) {
      throw const ReaderDocumentException('PDF 已关闭，请重新打开');
    }
    if (index < 0 || index >= _document.pages.length) {
      throw RangeError.index(index, _document.pages, 'index');
    }
    return _document.pages[index];
  }

  @override
  Future<ParsedChapter> loadChapter(int index) async {
    if (_disposed) {
      throw const ReaderDocumentException('PDF 已关闭，请重新打开');
    }
    if (index < 0 || index >= _document.pages.length) {
      throw const ReaderDocumentException('页面不存在');
    }
    final cached = _cache.remove(index);
    if (cached != null) {
      _cache[index] = cached;
      return cached;
    }

    final page = _document.pages[index];
    final blocks = <DocumentBlock>[];
    final text = StringBuffer();
    for (final element in page.textElements) {
      if (element.text.length > DocumentLimits.maxBlockCharacters) {
        throw const ReaderDocumentException('PDF 中有过长的文本片段，当前版本无法显示');
      }
      if (text.isNotEmpty) text.write(' ');
      final start = text.length;
      text.write(element.text);
      blocks.add(
        DocumentBlock.text(
          paragraphIndex: blocks.length,
          text: element.text,
          start: start,
          end: text.length,
        ),
      );
    }
    final chapter = ParsedChapter(
      index: index,
      title: _chapters[index].title,
      blocks: List.unmodifiable(blocks),
      plainText: text.toString(),
    );
    _cache[index] = chapter;
    if (_cache.length > 3) _cache.remove(_cache.keys.first);
    return chapter;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _cache.clear();
  }

  /// Flattens nested PDF outlines in reading order. A PDF without an outline
  /// deliberately yields an empty TOC (minimal-PRD conflict resolution): the
  /// reader shows its empty state and keeps page progress, never a synthetic
  /// page list that would masquerade as an author outline.
  static List<TocEntry> outlineToToc(
    List<PdfBookmark> bookmarks,
    int pageCount,
  ) {
    final result = <TocEntry>[];
    void visit(PdfBookmark bookmark, int depth) {
      final rawTitle = bookmark.title.trim();
      final page = bookmark.pageNumber.clamp(1, pageCount);
      result.add(
        TocEntry(
          title: rawTitle.isEmpty ? '未命名书签' : rawTitle,
          chapterIndex: page - 1,
          depth: depth,
        ),
      );
      for (final child in bookmark.children) {
        visit(child, depth + 1);
      }
    }

    for (final bookmark in bookmarks) {
      visit(bookmark, 0);
    }
    return result;
  }

  /// The parser infers headings as bookmarks with `heading_p...` ids when a
  /// PDF has no outline of its own. Those are guesses, not the file's TOC, so
  /// they must not be presented as an author-provided directory.
  static List<PdfBookmark> _withoutInferredOutline(
    List<PdfBookmark> bookmarks,
  ) {
    final result = <PdfBookmark>[];
    for (final bookmark in bookmarks) {
      if (bookmark.id.startsWith('heading_p')) continue;
      result.add(
        bookmark.copyWith(children: _withoutInferredOutline(bookmark.children)),
      );
    }
    return result;
  }

  /// Whether the file has a real `/Encrypt` entry whose value is an indirect
  /// reference (`/Encrypt <obj> <gen> R`), as found in trailers, xref stream
  /// dictionaries and (in minimal fixtures) catalogs.
  ///
  /// The scanner understands just enough PDF lexical structure to ignore
  /// comments, literal strings, hex strings and stream data, so text inside
  /// the document can never be mistaken for an encryption entry.
  static bool _hasEncryptionReference(Uint8List bytes) {
    final length = bytes.length;
    var i = 0;
    while (i < length) {
      final byte = bytes[i];
      if (byte == 0x25) {
        // '%' comment: runs to the end of the line.
        i++;
        while (i < length && bytes[i] != 0x0A && bytes[i] != 0x0D) {
          i++;
        }
        continue;
      }
      if (byte == 0x28) {
        // '(' literal string: nesting and backslash escapes are respected.
        i = _skipLiteralString(bytes, i);
        continue;
      }
      if (byte == 0x3C) {
        if (i + 1 < length && bytes[i + 1] == 0x3C) {
          i += 2; // dictionary start, not a hex string
          continue;
        }
        i = _skipHexString(bytes, i);
        continue;
      }
      if (byte == 0x2F) {
        // '/Name': read the whole name before comparing it.
        var end = i + 1;
        while (end < length &&
            !_isWhitespace(bytes[end]) &&
            !_isDelimiter(bytes[end])) {
          end++;
        }
        if (end - (i + 1) == 7 &&
            _matchesAt(bytes, i + 1, 'Encrypt') &&
            _followedByIndirectReference(bytes, end)) {
          return true;
        }
        i = end;
        continue;
      }
      if (byte == 0x73 && _matchesWord(bytes, i, 'stream')) {
        // Stream bodies are opaque data; skip them up to `endstream`.
        var dataStart = i + 6;
        if (dataStart < length && bytes[dataStart] == 0x0D) dataStart++;
        if (dataStart < length && bytes[dataStart] == 0x0A) dataStart++;
        final end = _indexOfWord(bytes, dataStart, 'endstream');
        i = end < 0 ? length : end + 9;
        continue;
      }
      i++;
    }
    return false;
  }

  static bool _matchesAt(Uint8List bytes, int at, String word) {
    if (at < 0 || at + word.length > bytes.length) return false;
    for (var k = 0; k < word.length; k++) {
      if (bytes[at + k] != word.codeUnitAt(k)) return false;
    }
    return true;
  }

  /// Matches a PDF keyword that is not glued to a regular character on either
  /// side, so `stream` is not found inside `upstream` or a longer name.
  static bool _matchesWord(Uint8List bytes, int at, String word) {
    if (at < 0 || at + word.length > bytes.length) return false;
    if (at > 0 &&
        !_isWhitespace(bytes[at - 1]) &&
        !_isDelimiter(bytes[at - 1])) {
      return false;
    }
    final end = at + word.length;
    if (end < bytes.length &&
        !_isWhitespace(bytes[end]) &&
        !_isDelimiter(bytes[end])) {
      return false;
    }
    return _matchesAt(bytes, at, word);
  }

  static int _indexOfWord(Uint8List bytes, int from, String word) {
    for (var at = from; at + word.length <= bytes.length; at++) {
      if (bytes[at] == word.codeUnitAt(0) && _matchesWord(bytes, at, word)) {
        return at;
      }
    }
    return -1;
  }

  static int _skipLiteralString(Uint8List bytes, int start) {
    var depth = 0;
    var i = start;
    while (i < bytes.length) {
      final byte = bytes[i];
      if (byte == 0x5C) {
        i += 2; // backslash escapes the next byte, even a parenthesis
        continue;
      }
      if (byte == 0x28) {
        depth++;
      } else if (byte == 0x29) {
        depth--;
        if (depth == 0) return i + 1;
      }
      i++;
    }
    return bytes.length;
  }

  static int _skipHexString(Uint8List bytes, int start) {
    var i = start + 1;
    while (i < bytes.length && bytes[i] != 0x3E) {
      i++;
    }
    return i < bytes.length ? i + 1 : bytes.length;
  }

  static int _skipWhitespaceAndComments(Uint8List bytes, int from) {
    var i = from;
    while (i < bytes.length) {
      final byte = bytes[i];
      if (_isWhitespace(byte)) {
        i++;
        continue;
      }
      if (byte == 0x25) {
        while (i < bytes.length && bytes[i] != 0x0A && bytes[i] != 0x0D) {
          i++;
        }
        continue;
      }
      break;
    }
    return i;
  }

  static bool _followedByIndirectReference(Uint8List bytes, int from) {
    bool isDigit(int byte) => byte >= 0x30 && byte <= 0x39;

    var i = _skipWhitespaceAndComments(bytes, from);
    final objectStart = i;
    while (i < bytes.length && isDigit(bytes[i])) {
      i++;
    }
    if (i == objectStart) return false;
    final afterObject = i;
    i = _skipWhitespaceAndComments(bytes, i);
    if (i == afterObject) return false;
    final generationStart = i;
    while (i < bytes.length && isDigit(bytes[i])) {
      i++;
    }
    if (i == generationStart) return false;
    final afterGeneration = i;
    i = _skipWhitespaceAndComments(bytes, i);
    if (i == afterGeneration) return false;
    if (i >= bytes.length || bytes[i] != 0x52) return false; // 'R'
    if (i + 1 < bytes.length &&
        !_isWhitespace(bytes[i + 1]) &&
        !_isDelimiter(bytes[i + 1])) {
      return false;
    }
    return true;
  }

  static bool _isWhitespace(int byte) =>
      byte == 0x00 ||
      byte == 0x09 ||
      byte == 0x0A ||
      byte == 0x0C ||
      byte == 0x0D ||
      byte == 0x20;

  static bool _isDelimiter(int byte) =>
      byte == 0x28 || // (
      byte == 0x29 || // )
      byte == 0x3C || // <
      byte == 0x3E || // >
      byte == 0x5B || // [
      byte == 0x5D || // ]
      byte == 0x7B || // {
      byte == 0x7D || // }
      byte == 0x2F || // /
      byte == 0x25; // %

  static bool _containsAscii(Uint8List bytes, String needle) {
    final pattern = needle.codeUnits;
    if (pattern.isEmpty || bytes.length < pattern.length) return false;
    for (var i = 0; i <= bytes.length - pattern.length; i++) {
      var matched = true;
      for (var j = 0; j < pattern.length; j++) {
        if (bytes[i + j] != pattern[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return true;
    }
    return false;
  }
}
