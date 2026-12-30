import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:enough_convert/big5.dart';
import 'package:enough_convert/gbk.dart';

import '../models/document.dart';

enum TextEncodingKind { utf8, utf8Bom, gbk, gb18030, big5 }

class DetectedEncoding {
  const DetectedEncoding(this.kind, this.codec, {this.bomBytes = 0});
  final TextEncodingKind kind;
  final Encoding codec;
  final int bomBytes;

  String get label => switch (kind) {
    TextEncodingKind.utf8 => 'UTF-8',
    TextEncodingKind.utf8Bom => 'UTF-8 BOM',
    TextEncodingKind.gbk => 'GBK',
    TextEncodingKind.gb18030 => 'GB18030',
    TextEncodingKind.big5 => 'Big5',
  };
}

class TxtChapterIndex {
  const TxtChapterIndex({
    required this.index,
    required this.id,
    required this.title,
    required this.bodyStart,
    required this.bodyEnd,
    required this.charCount,
  });

  final int index;
  final String id;
  final String title;

  /// Byte range containing only the chapter body (heading line excluded).
  final int bodyStart;
  final int bodyEnd;
  final int charCount;
}

class TxtBookIndex {
  const TxtBookIndex({
    required this.path,
    required this.title,
    required this.encoding,
    required this.fileLength,
    required this.chapters,
  });

  final String path;
  final String title;
  final DetectedEncoding encoding;
  final int fileLength;
  final List<TxtChapterIndex> chapters;
}

/// Streaming TXT indexer and lazy chapter reader.
///
/// The scan keeps at most one input block plus a short line prefix in memory.
/// Only the requested chapter is decoded in full by [readChapter].
class TxtParser {
  const TxtParser({this.blockSize = 64 * 1024, this.maxLinePrefix = 4096});

  final int blockSize;
  final int maxLinePrefix;

  static const List<int> _utf8Bom = [0xEF, 0xBB, 0xBF];
  static const int _encodingProbeSize = 64 * 1024;

  static String _stem(String path) {
    final name = path.replaceAll('\\', '/').split('/').last;
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    return stem.trim().isEmpty ? '未命名' : stem.trim();
  }

  static bool _startsWith(List<int> data, List<int> prefix) {
    if (data.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (data[i] != prefix[i]) return false;
    }
    return true;
  }

  /// Detects UTF-8/BOM, GBK, and Big5 without modifying bytes; binary,
  /// UTF-16, and undecodable probe samples are rejected with readable errors.
  DetectedEncoding detectEncoding(List<int> sample) {
    if (sample.isEmpty) {
      return DetectedEncoding(TextEncodingKind.utf8, utf8);
    }
    if (_startsWith(sample, _utf8Bom)) {
      return DetectedEncoding(
        TextEncodingKind.utf8Bom,
        utf8,
        bomBytes: _utf8Bom.length,
      );
    }
    // UTF-16 BOMs are detected so callers get a clear, non-mojibake error
    // instead of silently decoding them as UTF-8.
    if ((sample.length >= 2 && sample[0] == 0xFF && sample[1] == 0xFE) ||
        (sample.length >= 2 && sample[0] == 0xFE && sample[1] == 0xFF)) {
      throw const ReaderDocumentException('暂不支持 UTF-16 编码的 TXT，请转换为 UTF-8 后重试');
    }
    if (sample.contains(0)) {
      throw const ReaderDocumentException('TXT 文件编码无法识别或内容已损坏');
    }
    if (_isValidUtf8(sample)) {
      return DetectedEncoding(TextEncodingKind.utf8, utf8);
    }

    // A probe is cut at a fixed byte boundary, so its last byte may be the
    // lead byte of a double-byte character completed later in the file. That
    // is truncation, not damage: only count the dangling lead byte as a
    // replacement character when the probe is still undecodable without it.
    final gbText = _decodeLegacyProbe(sample, big5: false);
    final big5Text = _decodeLegacyProbe(sample, big5: true);
    final gbErrors = '\uFFFD'.allMatches(gbText).length;
    final big5Errors = '\uFFFD'.allMatches(big5Text).length;
    final gbIsClean = gbErrors == 0;
    final big5IsClean = big5Errors == 0;
    if (gbIsClean && big5IsClean) {
      // Both legacy tables accept every byte. Prefer the table whose output
      // contains more common Chinese characters rather than random glyphs.
      return _commonHan(gbText) >= _commonHan(big5Text)
          ? DetectedEncoding(TextEncodingKind.gbk, const GbkCodec())
          : DetectedEncoding(TextEncodingKind.big5, Big5Codec());
    }
    if (gbIsClean) {
      return DetectedEncoding(TextEncodingKind.gbk, const GbkCodec());
    }
    if (big5IsClean) {
      return DetectedEncoding(TextEncodingKind.big5, Big5Codec());
    }
    // Both legacy candidates produced replacement characters. Returning one
    // anyway would silently turn a damaged file into mojibake.
    throw const ReaderDocumentException('TXT 文件编码无法识别或内容已损坏');
  }

  String _decodeLegacyProbe(List<int> sample, {required bool big5}) {
    String decode(List<int> bytes) => big5
        ? Big5Codec(allowInvalid: true).decode(bytes)
        : const GbkCodec(allowInvalid: true).decode(bytes);

    final decoded = decode(sample);
    if (!decoded.contains('\uFFFD') || sample.length != _encodingProbeSize) {
      return decoded;
    }
    // Only a full-size probe can end in the middle of a character: the file
    // continues past the probe. A shorter sample is the whole file, so a
    // dangling lead byte there is real truncation and must be reported.
    // Both tables use double-byte sequences with lead bytes 0x81..0xFE.
    final last = sample.last;
    if (last < 0x81 || last > 0xFE) return decoded;
    final retried = decode(sample.sublist(0, sample.length - 1));
    return retried.contains('\uFFFD') ? decoded : retried;
  }

  bool _isValidUtf8(List<int> bytes) {
    if (bytes.isEmpty) return true;
    // A probe can end in the middle of a multi-byte sequence.
    for (var trim = 0; trim <= 3 && trim < bytes.length; trim++) {
      final end = bytes.length - trim;
      try {
        utf8.decode(bytes.sublist(0, end));
        if (trim == 0 || end > 3) return true;
      } on FormatException {
        // try a shorter tail
      }
    }
    return false;
  }

  int _commonHan(String text) {
    const common = '的一是不了在人有我他这这为之来以时说要用们到中大上为个国生年着个地出得就那要下以';
    var score = 0;
    for (final rune in text.runes) {
      if (rune < 0x4E00 || rune > 0x9FFF) continue;
      final c = String.fromCharCode(rune);
      if (common.contains(c)) score++;
    }
    return score;
  }

  String _decodeLenient(DetectedEncoding encoding, List<int> bytes) {
    return switch (encoding.kind) {
      TextEncodingKind.big5 => Big5Codec(allowInvalid: true).decode(bytes),
      TextEncodingKind.gbk || TextEncodingKind.gb18030 => const GbkCodec(
        allowInvalid: true,
      ).decode(bytes),
      _ => utf8.decode(bytes, allowMalformed: true),
    };
  }

  /// Indexes [path] without loading the whole file.
  Future<TxtBookIndex> indexFile(String path, {String? fallbackTitle}) async {
    final file = File(path);
    if (!await file.exists()) {
      throw const ReaderDocumentException('文件不存在，请重新导入');
    }
    final length = await file.length();
    if (length == 0) {
      throw const ReaderDocumentException('TXT 文件为空');
    }
    final raf = await file.open();
    late final DetectedEncoding detected;
    try {
      final probe = await raf.read(
        length < _encodingProbeSize ? length : _encodingProbeSize,
      );
      detected = detectEncoding(probe);
    } finally {
      await raf.close();
    }
    final fallback = fallbackTitle?.trim() ?? '';
    final title = fallback.isNotEmpty ? fallback : _stem(path);

    // Fast path for UTF-8 books: decode one block per read and scan the
    // decoded lines, instead of decoding every line separately. The
    // byte-stream scan below stays authoritative for legacy encodings,
    // malformed UTF-8 and lines whose prefix is truncated.
    if (detected.kind == TextEncodingKind.utf8 ||
        detected.kind == TextEncodingKind.utf8Bom) {
      final fastBuilder = _TxtIndexBuilder(title: title, detected: detected);
      if (await _scanUtf8Fast(file, length, fastBuilder)) {
        fastBuilder.finish(length);
        if (fastBuilder.chapters.isEmpty) {
          throw const ReaderDocumentException('TXT 文件没有可显示的正文');
        }
        return TxtBookIndex(
          path: path,
          title: title,
          encoding: detected,
          fileLength: length,
          chapters: List.unmodifiable(fastBuilder.chapters),
        );
      }
    }

    final builder = _TxtIndexBuilder(title: title, detected: detected);
    final chapters = builder.chapters;
    final reader = await file.open();
    try {
      await reader.setPosition(detected.bomBytes);
      var lineStart = detected.bomBytes;
      var linePrefix = <int>[];
      var lineOverflow = false;
      var lineByteLength = 0;
      var position = detected.bomBytes;

      void processLinePrefix(int start, int end, List<int> fullLine) {
        final withoutCr = fullLine.isNotEmpty && fullLine.last == 0x0D
            ? fullLine.sublist(0, fullLine.length - 1)
            : fullLine;
        String text;
        try {
          text = detected.codec.decode(withoutCr);
        } on FormatException {
          // The index keeps only a bounded prefix of a long line, so its tail
          // may end in the middle of a multi-byte character. The full chapter
          // is decoded strictly later in readChapter.
          text = _decodeLenient(detected, withoutCr);
        }
        builder.processLine(start, end, text);
      }

      while (position < length) {
        final chunk = await reader.read(
          (length - position) < blockSize ? (length - position) : blockSize,
        );
        if (chunk.isEmpty) break;
        var offset = 0;
        while (offset < chunk.length) {
          final newline = chunk.indexOf(0x0A, offset);
          final segmentEnd = newline == -1 ? chunk.length : newline;
          final segment = chunk.sublist(offset, segmentEnd);
          lineByteLength += segment.length;
          if (lineByteLength > DocumentLimits.maxLineBytes) {
            throw const ReaderDocumentException('TXT 中有过长的单行，当前版本无法打开');
          }
          if (!lineOverflow) {
            final room = linePrefix.length + segment.length;
            if (room <= maxLinePrefix) {
              linePrefix.addAll(segment);
            } else {
              final take = maxLinePrefix - linePrefix.length;
              if (take > 0) linePrefix.addAll(segment.sublist(0, take));
              lineOverflow = true;
            }
          }
          position += segment.length;
          if (newline != -1) {
            position += 1;
            processLinePrefix(lineStart, position, linePrefix);
            linePrefix = <int>[];
            lineOverflow = false;
            lineByteLength = 0;
            lineStart = position;
            offset = newline + 1;
          } else {
            offset = chunk.length;
          }
        }
      }
      if (lineStart < length) {
        processLinePrefix(lineStart, length, linePrefix);
      }
      builder.finish(length);
    } finally {
      await reader.close();
    }
    if (chapters.isEmpty) {
      // A file containing only whitespace is not readable.
      throw const ReaderDocumentException('TXT 文件没有可显示的正文');
    }
    return TxtBookIndex(
      path: path,
      title: title,
      encoding: detected,
      fileLength: length,
      chapters: List.unmodifiable(chapters),
    );
  }

  /// Streams UTF-8 blocks through one decoder per block and feeds complete
  /// lines to [builder]. Returns false when a block contains malformed UTF-8
  /// or a line longer than [maxLinePrefix]; the caller then rescans the file
  /// with the byte-stream path so those cases keep their exact behaviour.
  Future<bool> _scanUtf8Fast(
    File file,
    int length,
    _TxtIndexBuilder builder,
  ) async {
    final reader = await file.open();
    try {
      await reader.setPosition(builder.detected.bomBytes);
      var position = builder.detected.bomBytes;
      Uint8List carry = Uint8List(0);
      while (true) {
        final chunk = await reader.read(blockSize);
        if (chunk.isEmpty) break;
        final Uint8List data;
        if (carry.isEmpty) {
          data = chunk;
        } else {
          data = Uint8List(carry.length + chunk.length);
          data.setRange(0, carry.length, carry);
          data.setRange(carry.length, carry.length + chunk.length, chunk);
        }
        final lastNewline = data.lastIndexOf(0x0A);
        if (lastNewline < 0) {
          if (data.length > maxLinePrefix) return false;
          carry = data;
          continue;
        }
        final String decoded;
        try {
          decoded = utf8.decode(
            Uint8List.sublistView(data, 0, lastNewline + 1),
          );
        } on FormatException {
          return false;
        }
        var charStart = 0;
        var byteStart = 0;
        while (charStart < decoded.length) {
          final nlChar = decoded.indexOf('\n', charStart);
          final nlByte = data.indexOf(0x0A, byteStart);
          if (nlChar < 0 || nlByte < 0) return false;
          if (nlByte - byteStart > maxLinePrefix) return false;
          var lineText = decoded.substring(charStart, nlChar);
          if (lineText.isNotEmpty &&
              lineText.codeUnitAt(lineText.length - 1) == 0x0D) {
            lineText = lineText.substring(0, lineText.length - 1);
          }
          final lineStart = position;
          position += nlByte - byteStart + 1;
          builder.processLine(lineStart, position, lineText);
          charStart = nlChar + 1;
          byteStart = nlByte + 1;
        }
        carry = lastNewline + 1 < data.length
            ? Uint8List.sublistView(data, lastNewline + 1)
            : Uint8List(0);
        if (carry.length > maxLinePrefix) return false;
      }
      if (carry.isNotEmpty) {
        final String lineText;
        try {
          lineText = utf8.decode(carry);
        } on FormatException {
          return false;
        }
        builder.processLine(position, length, lineText);
      }
      return true;
    } finally {
      await reader.close();
    }
  }

  /// Recognizes conservative chapter headings; normal prose is never split.
  static final RegExp _headingDiPattern = RegExp(
    r'^第[0-9零〇一二两三四五六七八九十百千万]+[章节回卷部篇](?:\s*.*)?$',
  );
  static final RegExp _headingLatinPattern = RegExp(
    r'^(?:chapter|part)\s+(?:\d+|[ivxlcdm]+|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)(?:\s*[:：.\-—]?\s*.*)?$',
    caseSensitive: false,
  );
  static final RegExp _headingNumberPattern = RegExp(
    r'^\d{1,4}(?:[.、．]\s*[^\d].{0,50})?$',
  );
  static final RegExp _headingNamedPattern = RegExp(
    r'^(?:序章|楔子|引言|前言|尾声|后记|番外)(?:\s+.{0,40})?$',
  );

  static String? _headingTitle(String line) {
    if (line.length > 80) return null;
    if (line.isEmpty) return null;
    final last = line.codeUnitAt(line.length - 1);
    if (last == 0x3002 ||
        last == 0xFF01 ||
        last == 0xFF1F ||
        last == 0x0021 ||
        last == 0x003F ||
        last == 0xFF1B ||
        last == 0x003B ||
        last == 0xFF0C ||
        last == 0x002C) {
      return null;
    }
    final first = line.codeUnitAt(0);
    final bool matched;
    if (first == 0x7B2C) {
      matched = _headingDiPattern.hasMatch(line);
    } else if (first >= 0x30 && first <= 0x39) {
      matched = _headingNumberPattern.hasMatch(line);
    } else if (first == 0x0063 ||
        first == 0x0043 ||
        first == 0x0070 ||
        first == 0x0050) {
      matched = _headingLatinPattern.hasMatch(line);
    } else if (first == 0x5E8F ||
        first == 0x6954 ||
        first == 0x5F15 ||
        first == 0x524D ||
        first == 0x5C3E ||
        first == 0x540E ||
        first == 0x756A) {
      matched = _headingNamedPattern.hasMatch(line);
    } else {
      matched = false;
    }
    return matched ? line : null;
  }

  /// Reads and decodes only the byte range of one chapter.
  Future<ParsedChapter> readChapter(
    TxtBookIndex index,
    int chapterIndex,
  ) async {
    if (chapterIndex < 0 || chapterIndex >= index.chapters.length) {
      throw ReaderDocumentException('章节不存在（$chapterIndex）');
    }
    final meta = index.chapters[chapterIndex];
    final raf = await File(index.path).open();
    try {
      await raf.setPosition(meta.bodyStart);
      var remaining = meta.bodyEnd - meta.bodyStart;
      final buffer = StringBuffer();
      if (index.encoding.kind == TextEncodingKind.big5) {
        // enough_convert's Big5 codec has no streaming decoder.
        final bytes = <int>[];
        while (remaining > 0) {
          final take = remaining < blockSize ? remaining : blockSize;
          final chunk = await raf.read(take);
          if (chunk.isEmpty) break;
          bytes.addAll(chunk);
          remaining -= chunk.length;
        }
        try {
          buffer.write(Big5Codec().decode(bytes));
        } on FormatException {
          throw const ReaderDocumentException('TXT 文本解码失败，文件可能已损坏');
        }
      } else {
        final sink = index.encoding.codec.decoder.startChunkedConversion(
          StringConversionSink.fromStringSink(buffer),
        );
        try {
          while (remaining > 0) {
            final take = remaining < blockSize ? remaining : blockSize;
            final chunk = await raf.read(take);
            if (chunk.isEmpty) break;
            sink.add(chunk);
            remaining -= chunk.length;
          }
          sink.close();
        } on FormatException {
          throw const ReaderDocumentException('TXT 文本解码失败，文件可能已损坏');
        }
      }
      final text = buffer.toString().replaceAll('\uFEFF', '');
      return _buildChapter(index: chapterIndex, title: meta.title, text: text);
    } finally {
      await raf.close();
    }
  }

  /// Builds the layout blocks of a decoded chapter.
  ///
  /// Mirrors [ParsedChapter.fromPlainText] for ordinary lines. A trimmed line
  /// longer than [DocumentLimits.maxBlockCharacters] is split into consecutive
  /// blocks instead of being handed to layout whole: each chunk stays within
  /// the format-neutral block limit, the chunks reproduce the line without
  /// dropping or inventing characters, and every chunk gets its own paragraph
  /// index and plain-text offsets so reading anchors and highlights keep
  /// addressing it. [ParsedChapter.plainText] is exactly the normalized input:
  /// lines are trimmed and joined with a newline, and chunks of one physical
  /// line are adjacent in it without a separator.
  static ParsedChapter _buildChapter({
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
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (plain.isNotEmpty) plain.write('\n');
      var start = 0;
      while (start < line.length) {
        var end = start + DocumentLimits.maxBlockCharacters;
        if (end < line.length) {
          // Never cut a UTF-16 surrogate pair in half.
          final before = line.codeUnitAt(end - 1);
          final after = line.codeUnitAt(end);
          if (end - start > 1 &&
              _isHighSurrogate(before) &&
              _isLowSurrogate(after)) {
            end--;
          }
        } else {
          end = line.length;
        }
        final blockStart = plain.length;
        final chunk = line.substring(start, end);
        plain.write(chunk);
        blocks.add(
          DocumentBlock.text(
            paragraphIndex: blocks.length,
            text: chunk,
            start: blockStart,
            end: plain.length,
          ),
        );
        start = end;
      }
    }
    return ParsedChapter(
      index: index,
      title: title,
      blocks: List.unmodifiable(blocks),
      plainText: plain.toString(),
    );
  }

  static bool _isHighSurrogate(int unit) => unit >= 0xD800 && unit <= 0xDBFF;

  static bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
}

/// Code units removed by `String.trim()` in the Dart SDK, plus U+FEFF which
/// the indexer strips before deciding whether a line is blank.
bool _isTrimmedWhitespace(int unit) =>
    (unit >= 0x0009 && unit <= 0x000D) ||
    unit == 0x0020 ||
    unit == 0x0085 ||
    unit == 0x00A0 ||
    unit == 0x1680 ||
    (unit >= 0x2000 && unit <= 0x200A) ||
    unit == 0x2028 ||
    unit == 0x2029 ||
    unit == 0x202F ||
    unit == 0x205F ||
    unit == 0x3000 ||
    unit == 0xFEFF;

int _firstNonBlankIndex(String text) {
  var i = 0;
  final length = text.length;
  while (i < length) {
    if (!_isTrimmedWhitespace(text.codeUnitAt(i))) return i;
    i++;
  }
  return -1;
}

/// First code unit of every possible heading form accepted by [_headingTitle].
bool _isHeadingStarter(int unit) {
  if (unit >= 0x30 && unit <= 0x39) return true; // 0-9
  if (unit == 0x7B2C) return true; // 第
  if (unit == 0x0063 || unit == 0x0043 || unit == 0x0070 || unit == 0x0050) {
    return true; // c C p P (chapter/part)
  }
  return unit == 0x5E8F || // 序
      unit == 0x6954 || // 楔
      unit == 0x5F15 || // 引
      unit == 0x524D || // 前
      unit == 0x5C3E || // 尾
      unit == 0x540E || // 后
      unit == 0x756A; // 番
}

/// Mutable chapter-index state shared by the fast and fallback scans.
class _TxtIndexBuilder {
  _TxtIndexBuilder({required this.title, required this.detected})
    : chapterStart = detected.bomBytes,
      chapterTitle = title;

  final String title;
  final DetectedEncoding detected;
  final List<TxtChapterIndex> chapters = <TxtChapterIndex>[];
  int chapterStart;
  String chapterTitle;
  int chapterChars = 0;
  bool hasNonBlank = false;
  int chapterNumber = 0;

  void closeChapter(int bodyEnd) {
    if (!hasNonBlank && chapterNumber == 0 && chapterTitle == title) {
      // Only a heading or an empty file so far.
      return;
    }
    chapters.add(
      TxtChapterIndex(
        index: chapters.length,
        id: '${title.hashCode.toRadixString(16)}-${chapters.length}',
        title: chapterTitle.trim().isEmpty ? '未命名' : chapterTitle.trim(),
        bodyStart: chapterStart,
        bodyEnd: bodyEnd,
        charCount: chapterChars,
      ),
    );
  }

  /// Consumes one line whose trailing `\r` was already removed.
  void processLine(int start, int end, String text) {
    final first = _firstNonBlankIndex(text);
    String? heading;
    if (first >= 0 && _isHeadingStarter(text.codeUnitAt(first))) {
      final clean = text.replaceAll('\uFEFF', '').trim();
      heading = TxtParser._headingTitle(clean);
    }
    if (heading != null) {
      if (hasNonBlank) {
        closeChapter(start);
        chapterNumber++;
        chapterTitle = heading;
        chapterStart = end;
      } else {
        // The leading heading names the first chapter; don't repeat it in
        // the body or create an empty "book title" chapter before it.
        chapterTitle = heading;
        chapterStart = end;
      }
      hasNonBlank = false;
      chapterChars = 0;
      return;
    }
    if (!hasNonBlank && first >= 0) {
      // A first heading still owns the original chapterStart. A preamble
      // with real text keeps the fallback title and starts at BOM end.
      if (chapterNumber == 0 && chapters.isEmpty && chapterTitle == title) {
        // Keep chapterStart as the BOM-adjusted beginning.
      } else {
        chapterStart = start;
      }
      hasNonBlank = true;
    } else if (hasNonBlank) {
      // keep body range contiguous
    } else {
      return;
    }
    chapterChars += text.length;
  }

  void finish(int length) {
    closeChapter(length);
  }
}

/// A TXT file exposed through the same lazy document contract as EPUB/PDF.
///
/// Indexing stays streaming; only the requested chapter is decoded and kept
/// in a small LRU cache. All failures that reach the UI are localized.
class TxtBookSource implements DocumentSource {
  TxtBookSource.fromIndex({
    required this.index,
    required this.bookId,
    this.parser = const TxtParser(),
  }) {
    _chapters = List.unmodifiable(<DocumentChapterInfo>[
      for (final chapter in index.chapters)
        DocumentChapterInfo(
          index: chapter.index,
          id: chapter.id,
          title: chapter.title,
          charCount: chapter.charCount,
        ),
    ]);
    _toc = List.unmodifiable(<TocEntry>[
      for (final chapter in index.chapters)
        TocEntry(title: chapter.title, chapterIndex: chapter.index),
    ]);
  }

  static Future<TxtBookSource> openFile({
    required String path,
    required String bookId,
    String? fallbackTitle,
    TxtParser parser = const TxtParser(),
  }) async {
    final TxtBookIndex index;
    try {
      index = await parser.indexFile(path, fallbackTitle: fallbackTitle);
    } on ReaderDocumentException {
      rethrow;
    } on FileSystemException {
      throw const ReaderDocumentException('无法读取 TXT 文件，请确认文件仍在设备上');
    } on Object {
      throw const ReaderDocumentException('TXT 文件无法读取，文件可能已损坏');
    }
    return TxtBookSource.fromIndex(
      index: index,
      bookId: bookId,
      parser: parser,
    );
  }

  final TxtBookIndex index;
  final TxtParser parser;
  @override
  final String bookId;

  @override
  String get title => index.title;
  @override
  String get author => '佚名';
  @override
  String get formatLabel => 'TXT';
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

  final LinkedHashMap<int, ParsedChapter> _cache = LinkedHashMap();
  bool _disposed = false;

  @override
  Future<ParsedChapter> loadChapter(int index) async {
    if (_disposed) {
      throw const ReaderDocumentException('TXT 已关闭，请重新打开');
    }
    if (index < 0 || index >= _chapters.length) {
      throw ReaderDocumentException('章节不存在（$index）');
    }
    final cached = _cache.remove(index);
    if (cached != null) {
      _cache[index] = cached;
      return cached;
    }
    final ParsedChapter chapter;
    try {
      chapter = await parser.readChapter(this.index, index);
    } on ReaderDocumentException {
      rethrow;
    } on FileSystemException {
      throw const ReaderDocumentException('无法读取 TXT 文件，请确认文件仍在设备上');
    } on Object {
      throw const ReaderDocumentException('TXT 文本读取失败，文件可能已损坏');
    }
    _cache[index] = chapter;
    if (_cache.length > 3) _cache.remove(_cache.keys.first);
    return chapter;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _cache.clear();
  }
}
