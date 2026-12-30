import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import '../models/document.dart';

/// Opens an EPUB without unpacking the whole book at once.
///
/// The ZIP directory, package metadata and navigation are read during [open].
/// Chapter XHTML is parsed only when the reader asks for that chapter, so a
/// large illustrated book does not put every image on the heap at startup.
class EpubParser {
  const EpubParser();

  Future<EpubSource> openFile({
    required String path,
    required String bookId,
    String? fallbackTitle,
  }) async {
    final List<int> bytes;
    try {
      bytes = await File(path).readAsBytes();
    } on FileSystemException {
      throw const ReaderDocumentException('无法读取 EPUB 文件，请确认文件仍在设备上');
    }
    return openBytes(
      bytes: bytes,
      bookId: bookId,
      fallbackTitle: fallbackTitle,
    );
  }

  EpubSource openBytes({
    required List<int> bytes,
    required String bookId,
    String? fallbackTitle,
  }) {
    if (bytes.isEmpty) {
      throw const ReaderDocumentException('EPUB 文件为空');
    }
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      return _EpubBuilder(
        archive: archive,
        bookId: bookId,
        fallbackTitle: fallbackTitle,
      ).build();
    } on ReaderDocumentException {
      rethrow;
    } catch (_) {
      throw const ReaderDocumentException('EPUB 文件损坏或格式不受支持');
    }
  }
}

class _EpubBuilder {
  _EpubBuilder({
    required this.archive,
    required this.bookId,
    required this.fallbackTitle,
  }) {
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = _normalizePath(file.name);
      _files[name] = file;
      _filesLower[name.toLowerCase()] = file;
    }
  }

  final Archive archive;
  final String bookId;
  final String? fallbackTitle;
  final Map<String, ArchiveFile> _files = {};
  final Map<String, ArchiveFile> _filesLower = {};

  EpubSource build() {
    final containerFile = _findFile('META-INF/container.xml');
    if (containerFile == null) {
      throw const ReaderDocumentException('EPUB 缺少容器信息，无法打开');
    }
    final container = _parseXml(_readText(containerFile));
    final rootfile = _elements(container, 'rootfile').where((e) {
      final type = _attribute(e, 'media-type') ?? '';
      return type.isEmpty || type == 'application/oebps-package+xml';
    }).firstOrNull;
    final opfPath = _resolvePath('', _attribute(rootfile, 'full-path') ?? '');
    final opfFile = _findFile(opfPath);
    if (opfFile == null) {
      throw const ReaderDocumentException('EPUB 缺少内容清单，无法打开');
    }
    final opf = _parseXml(_readText(opfFile));
    final opfDir = p.posix.dirname(opfPath) == '.'
        ? ''
        : p.posix.dirname(opfPath);

    final metadata = _firstElement(opf, 'metadata');
    final title = metadata == null
        ? ''
        : _textOf(_firstElement(metadata, 'title') ?? metadata).trim();
    final authors = metadata == null
        ? const <String>[]
        : _elements(
            metadata,
            'creator',
          ).map((e) => _textOf(e).trim()).where((e) => e.isNotEmpty).toList();

    final manifest = <String, _ManifestItem>{};
    final manifestElement = _firstElement(opf, 'manifest');
    if (manifestElement != null) {
      for (final item in _children(manifestElement, 'item')) {
        final id = _attribute(item, 'id');
        final href = _attribute(item, 'href');
        if (id == null || href == null) continue;
        final resolved = _resolvePath(opfDir, href);
        manifest[id] = _ManifestItem(
          id: id,
          path: resolved,
          mediaType: _attribute(item, 'media-type') ?? '',
          properties: _attribute(item, 'properties') ?? '',
        );
      }
    }

    final spineElement = _firstElement(opf, 'spine');
    if (spineElement == null) {
      throw const ReaderDocumentException('EPUB 中没有可读取的正文章节');
    }
    final spine = <_SpineItem>[];
    for (final ref in _children(spineElement, 'itemref')) {
      if ((_attribute(ref, 'linear') ?? '').toLowerCase() == 'no') continue;
      final item = manifest[_attribute(ref, 'idref') ?? ''];
      if (item == null) continue;
      spine.add(_SpineItem(path: item.path, mediaType: item.mediaType));
    }
    if (spine.isEmpty) {
      throw const ReaderDocumentException('EPUB 中没有可读取的正文章节');
    }
    _checkEncrypted(manifest);

    final pathToChapter = <String, int>{};
    for (var i = 0; i < spine.length; i++) {
      pathToChapter.putIfAbsent(spine[i].path.toLowerCase(), () => i);
    }

    var rawToc = const <_RawTocEntry>[];
    final navItem = manifest.values
        .where((m) => m.properties.split(RegExp(r'\s+')).contains('nav'))
        .firstOrNull;
    if (navItem != null) {
      final file = _findFile(navItem.path);
      if (file != null) {
        try {
          rawToc = _parseNav(
            _parseXml(_readText(file)),
            p.posix.dirname(navItem.path) == '.'
                ? ''
                : p.posix.dirname(navItem.path),
          );
        } on Object {
          rawToc = const <_RawTocEntry>[];
        }
      }
    }
    if (rawToc.isEmpty) {
      final tocId = _attribute(spineElement, 'toc');
      final ncxItem =
          manifest[tocId] ??
          manifest.values
              .where((m) => m.mediaType == 'application/x-dtbncx+xml')
              .firstOrNull;
      if (ncxItem != null) {
        final file = _findFile(ncxItem.path);
        if (file != null) {
          try {
            rawToc = _parseNcx(
              _parseXml(_readText(file)),
              p.posix.dirname(ncxItem.path) == '.'
                  ? ''
                  : p.posix.dirname(ncxItem.path),
            );
          } on Object {
            rawToc = const <_RawTocEntry>[];
          }
        }
      }
    }

    final toc = <TocEntry>[];
    for (final entry in rawToc) {
      final chapterIndex = pathToChapter[entry.path.toLowerCase()];
      if (chapterIndex == null) continue;
      toc.add(
        TocEntry(
          title: entry.title,
          chapterIndex: chapterIndex,
          anchor: entry.anchor,
          depth: entry.depth,
        ),
      );
    }
    final bookTitle = title.isNotEmpty
        ? title
        : (fallbackTitle?.trim().isNotEmpty ?? false)
        ? fallbackTitle!.trim()
        : '未命名 EPUB';
    final chapterTitles = <String>[];
    for (var i = 0; i < spine.length; i++) {
      final fromToc = toc.where((entry) => entry.chapterIndex == i).firstOrNull;
      if (fromToc != null) {
        chapterTitles.add(fromToc.title);
      } else {
        final base = p.posix.basenameWithoutExtension(spine[i].path);
        chapterTitles.add(
          base.isEmpty || base == 'index' ? '第 ${i + 1} 章' : base,
        );
      }
    }
    if (toc.isEmpty) {
      for (var i = 0; i < spine.length; i++) {
        toc.add(TocEntry(title: chapterTitles[i], chapterIndex: i));
      }
    }

    final chapterMap = List<DocumentChapterInfo>.generate(
      spine.length,
      (i) => DocumentChapterInfo(
        index: i,
        id: '$bookId-${i.toString().padLeft(3, '0')}',
        title: chapterTitles[i],
      ),
      growable: false,
    );
    return EpubSource._(
      bookId: bookId,
      title: bookTitle,
      author: authors.isEmpty ? '佚名' : authors.join('、'),
      chapters: chapterMap,
      toc: List.unmodifiable(toc),
      spine: spine,
      files: Map.unmodifiable(_files),
      filesLower: Map.unmodifiable(_filesLower),
    );
  }

  void _checkEncrypted(Map<String, _ManifestItem> manifest) {
    final encryptionFile = _findFile('META-INF/encryption.xml');
    if (encryptionFile == null) return;
    final document = _parseXml(_readText(encryptionFile));
    final byPath = <String, _ManifestItem>{
      for (final item in manifest.values) item.path.toLowerCase(): item,
    };
    for (final reference in _elements(document, 'CipherReference')) {
      final uri = _attribute(reference, 'URI');
      if (uri == null) continue;
      final item = byPath[_resolvePath('', uri).toLowerCase()];
      if (item == null) continue;
      final type = item.mediaType.toLowerCase();
      if (type.contains('html') ||
          type.contains('xml') ||
          type.startsWith('image/')) {
        throw const ReaderDocumentException('EPUB 受 DRM 保护，暂不支持打开');
      }
    }
  }

  List<_RawTocEntry> _parseNav(XmlDocument document, String navDir) {
    final navs = _elements(document, 'nav');
    final tocNav =
        navs.where((nav) {
          final type = _attribute(nav, 'type') ?? '';
          return type.split(RegExp(r'\s+')).contains('toc');
        }).firstOrNull ??
        navs.firstOrNull;
    if (tocNav == null) return const [];
    final rootList = _firstElement(tocNav, 'ol');
    if (rootList == null) return const [];
    final result = <_RawTocEntry>[];
    void visit(XmlElement list, int depth) {
      for (final li in _children(list, 'li')) {
        final directLabel = li.childElements
            .where((e) => e.name.local == 'a' || e.name.local == 'span')
            .firstOrNull;
        if (directLabel != null) {
          final label = _normalizeText(_textOf(directLabel));
          final href = directLabel.name.local == 'a'
              ? _attribute(directLabel, 'href')
              : null;
          if (href != null && href.isNotEmpty) {
            final target = _splitHref(href);
            result.add(
              _RawTocEntry(
                title: label.isEmpty ? '未命名章节' : label,
                path: _resolvePath(navDir, target.path),
                anchor: target.anchor,
                depth: depth,
              ),
            );
          }
        }
        for (final nested in _children(li, 'ol')) {
          visit(nested, depth + 1);
        }
      }
    }

    visit(rootList, 0);
    return result;
  }

  List<_RawTocEntry> _parseNcx(XmlDocument document, String ncxDir) {
    final navMap = _firstElement(document, 'navMap');
    if (navMap == null) return const [];
    final result = <_RawTocEntry>[];
    void visit(XmlElement navPoint, int depth) {
      final labelElement = _firstElement(navPoint, 'navLabel');
      final label = labelElement == null
          ? ''
          : _normalizeText(
              _textOf(_firstElement(labelElement, 'text') ?? labelElement),
            );
      final content = _firstElement(navPoint, 'content');
      final src = _attribute(content, 'src');
      if (src != null && src.isNotEmpty) {
        final target = _splitHref(src);
        result.add(
          _RawTocEntry(
            title: label.isEmpty ? '未命名章节' : label,
            path: _resolvePath(ncxDir, target.path),
            anchor: target.anchor,
            depth: depth,
          ),
        );
      }
      for (final child in _children(navPoint, 'navPoint')) {
        visit(child, depth + 1);
      }
    }

    for (final point in _children(navMap, 'navPoint')) {
      visit(point, 0);
    }
    return result;
  }

  String _readText(ArchiveFile file) {
    final text = utf8.decode(_bytes(file), allowMalformed: true);
    return text.startsWith('\uFEFF') ? text.substring(1) : text;
  }

  ArchiveFile? _findFile(String path) {
    final normalized = _normalizePath(path);
    return _files[normalized] ?? _filesLower[normalized.toLowerCase()];
  }
}

/// An open EPUB that lazily turns XHTML spine items into reader blocks.
class EpubSource implements DocumentSource {
  EpubSource._({
    required this.bookId,
    required this.title,
    required this.author,
    required this.chapters,
    required this.toc,
    required this._spine,
    required this._files,
    required this._filesLower,
  });

  @override
  final String bookId;
  @override
  final String title;
  @override
  final String author;
  @override
  final List<DocumentChapterInfo> chapters;
  @override
  final List<TocEntry> toc;
  @override
  String get formatLabel => 'EPUB';
  @override
  DocumentMetadata get metadata => DocumentMetadata(
    bookId: bookId,
    title: title,
    author: author,
    formatLabel: formatLabel,
  );

  final List<_SpineItem> _spine;
  final Map<String, ArchiveFile> _files;
  final Map<String, ArchiveFile> _filesLower;
  final LinkedHashMap<int, ParsedChapter> _cache = LinkedHashMap();
  bool _disposed = false;

  @override
  Future<ParsedChapter> loadChapter(int index) async {
    if (_disposed) {
      throw const ReaderDocumentException('EPUB 已关闭，请重新打开');
    }
    if (index < 0 || index >= _spine.length) {
      throw const ReaderDocumentException('章节不存在');
    }
    final cached = _cache.remove(index);
    if (cached != null) {
      _cache[index] = cached;
      return cached;
    }
    final path = _spine[index].path;
    final file = _findFile(path);
    if (file == null) {
      throw ReaderDocumentException('EPUB 章节内容缺失：${chapters[index].title}');
    }
    final chapter = _EpubHtmlParser(
      chapterPath: path,
      index: index,
      title: chapters[index].title,
      findFile: _findFile,
    ).parse(utf8.decode(_bytes(file), allowMalformed: true));
    _cache[index] = chapter;
    if (_cache.length > 3) _cache.remove(_cache.keys.first);
    return chapter;
  }

  ArchiveFile? _findFile(String path) {
    final normalized = _normalizePath(path);
    return _files[normalized] ?? _filesLower[normalized.toLowerCase()];
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    _cache.clear();
  }
}

class _EpubHtmlParser {
  _EpubHtmlParser({
    required this.chapterPath,
    required this.index,
    required this.title,
    required this.findFile,
  }) : baseDir = p.posix.dirname(chapterPath) == '.'
           ? ''
           : p.posix.dirname(chapterPath);

  final String chapterPath;
  final int index;
  final String title;
  final ArchiveFile? Function(String path) findFile;
  final String baseDir;

  ParsedChapter parse(String html) {
    var cleaned = html
        .replaceAll(RegExp(r'<\?[\s\S]*?\?>'), '')
        .replaceAll(RegExp(r'<!DOCTYPE[^>]*>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '')
        .replaceAll(
          RegExp(r'<head\b[^>]*>[\s\S]*?</head>', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(
            r'<(script|style|noscript)\b[^>]*>[\s\S]*?</\1>',
            caseSensitive: false,
          ),
          '',
        );
    final tagPattern = RegExp(
      r'<(/?)([a-zA-Z][a-zA-Z0-9:_-]*)([^>]*)>',
      dotAll: true,
    );
    final blocks = <DocumentBlock>[];
    final plain = StringBuffer();
    final anchors = <String, int>{};
    final buffer = StringBuffer();
    var lastEnd = 0;

    void flush() {
      final raw = buffer.toString();
      buffer.clear();
      final text = _normalizeText(_decodeHtml(raw));
      if (text.isEmpty) return;
      if (text.length > DocumentLimits.maxBlockCharacters) {
        throw const ReaderDocumentException('EPUB 中有过长的段落，当前版本无法显示');
      }
      if (plain.isNotEmpty) plain.write('\n');
      final start = plain.length;
      plain.write(text);
      blocks.add(
        DocumentBlock.text(
          paragraphIndex: blocks.length,
          text: text,
          start: start,
          end: plain.length,
        ),
      );
    }

    for (final match in tagPattern.allMatches(cleaned)) {
      if (match.start > lastEnd) {
        buffer.write(cleaned.substring(lastEnd, match.start));
      }
      lastEnd = match.end;
      final isClosing = match.group(1) == '/';
      final tag = match.group(2)!.toLowerCase();
      final tail = match.group(3) ?? '';
      if (tag.contains(':')) continue;
      if (tag == 'body' || tag == 'html') continue;
      if (!isClosing) {
        for (final name in const ['id', 'name']) {
          final anchor = _htmlAttribute(tail, name);
          if (anchor != null && anchor.isNotEmpty) {
            anchors[anchor] = blocks.length;
          }
        }
      }
      if (!isClosing && tag == 'img') {
        flush();
        final src = _htmlAttribute(tail, 'src');
        if (src == null || src.isEmpty) continue;
        final imagePath = _resolvePath(baseDir, src);
        final file = findFile(imagePath);
        if (file == null) continue;
        final bytes = _bytes(file);
        if (bytes.isEmpty) continue;
        final extension = p.posix.extension(imagePath).toLowerCase();
        if (extension == '.svg') continue;
        final alt = _normalizeText(
          _decodeHtml(_htmlAttribute(tail, 'alt') ?? ''),
        );
        blocks.add(
          DocumentBlock.image(
            paragraphIndex: blocks.length,
            imageBytes: bytes,
            alt: alt.isEmpty ? '插图' : alt,
          ),
        );
        continue;
      }
      if (tag == 'br') {
        buffer.write(' ');
      } else if (_blockTags.contains(tag)) {
        flush();
      }
    }
    if (lastEnd < cleaned.length) {
      buffer.write(cleaned.substring(lastEnd));
    }
    flush();

    final maxParagraph = blocks.isEmpty ? 0 : blocks.length - 1;
    final normalizedAnchors = <String, int>{
      for (final entry in anchors.entries)
        entry.key: entry.value > maxParagraph ? maxParagraph : entry.value,
    };
    return ParsedChapter(
      index: index,
      title: title,
      blocks: List.unmodifiable(blocks),
      plainText: plain.toString(),
      anchorParagraphs: Map.unmodifiable(normalizedAnchors),
    );
  }
}

const _blockTags = <String>{
  'address',
  'article',
  'aside',
  'blockquote',
  'body',
  'dd',
  'div',
  'dl',
  'dt',
  'figcaption',
  'figure',
  'footer',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'header',
  'hr',
  'li',
  'main',
  'nav',
  'ol',
  'p',
  'pre',
  'section',
  'table',
  'td',
  'th',
  'tr',
  'ul',
};

String _normalizeText(String input) {
  return input
      .replaceAll('\u00A0', ' ')
      .replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ')
      .trim();
}

String _decodeHtml(String raw) {
  var text = raw;
  text = text.replaceAllMapped(RegExp(r'&#[xX]([0-9a-fA-F]+);'), (m) {
    return _safeChar(int.tryParse(m.group(1)!, radix: 16));
  });
  text = text.replaceAllMapped(RegExp(r'&#([0-9]+);'), (m) {
    return _safeChar(int.tryParse(m.group(1)!));
  });
  text = text.replaceAllMapped(RegExp(r'&([a-zA-Z][a-zA-Z0-9]+);'), (m) {
    final codePoint = _namedEntities[m.group(1)!.toLowerCase()];
    return codePoint == null ? m.group(0)! : String.fromCharCode(codePoint);
  });
  return text;
}

const _namedEntities = <String, int>{
  'nbsp': 0x00A0,
  'amp': 0x0026,
  'lt': 0x003C,
  'gt': 0x003E,
  'quot': 0x0022,
  'apos': 0x0027,
  'hellip': 0x2026,
  'mdash': 0x2014,
  'ndash': 0x2013,
  'ldquo': 0x201C,
  'rdquo': 0x201D,
  'lsquo': 0x2018,
  'rsquo': 0x2019,
  'middot': 0x00B7,
  'times': 0x00D7,
  'copy': 0x00A9,
  'reg': 0x00AE,
  'shy': 0x00AD,
};

String _safeChar(int? codePoint) {
  if (codePoint == null || codePoint <= 0 || codePoint > 0x10FFFF) return '';
  if (codePoint >= 0xD800 && codePoint <= 0xDFFF) return '';
  return String.fromCharCode(codePoint);
}

String? _htmlAttribute(String attrs, String name) {
  final pattern = RegExp(
    '(?:^|\\s)${RegExp.escape(name)}\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s>]+))',
    caseSensitive: false,
  );
  final match = pattern.firstMatch(attrs);
  if (match == null) return null;
  return match.group(1) ?? match.group(2) ?? match.group(3) ?? '';
}

String _normalizePath(String path) {
  var value = path.replaceAll('\\', '/');
  while (value.startsWith('/')) {
    value = value.substring(1);
  }
  return p.posix.normalize(value);
}

String _resolvePath(String baseDir, String href) {
  var raw = href.trim();
  final hash = raw.indexOf('#');
  if (hash >= 0) raw = raw.substring(0, hash);
  final question = raw.indexOf('?');
  if (question >= 0) raw = raw.substring(0, question);
  String decoded;
  try {
    decoded = Uri.decodeComponent(raw);
  } on ArgumentError {
    decoded = raw;
  }
  if (decoded.startsWith('/')) decoded = decoded.substring(1);
  return _normalizePath(
    baseDir.isEmpty ? decoded : p.posix.join(baseDir, decoded),
  );
}

({String path, String? anchor}) _splitHref(String href) {
  final hash = href.indexOf('#');
  final pathPart = hash >= 0 ? href.substring(0, hash) : href;
  final anchor = hash >= 0 && hash + 1 < href.length
      ? href.substring(hash + 1)
      : null;
  return (path: pathPart, anchor: anchor);
}

String _sanitizeXmlEntities(String text) {
  const allowed = {'amp', 'lt', 'gt', 'quot', 'apos'};
  return text.replaceAllMapped(RegExp(r'&([a-zA-Z][a-zA-Z0-9]+);'), (m) {
    final name = m.group(1)!;
    if (allowed.contains(name)) return m.group(0)!;
    final codePoint = _namedEntities[name.toLowerCase()];
    return codePoint == null ? '&amp;$name;' : '&#$codePoint;';
  });
}

XmlDocument _parseXml(String text) {
  final body = text.startsWith('\uFEFF') ? text.substring(1) : text;
  return XmlDocument.parse(_sanitizeXmlEntities(body));
}

Uint8List _bytes(ArchiveFile file) {
  final content = file.content;
  if (content is Uint8List) return content;
  if (content is List<int>) return Uint8List.fromList(content);
  return Uint8List(0);
}

Iterable<XmlElement> _elements(XmlNode node, String localName) {
  return node.descendants.whereType<XmlElement>().where(
    (element) => element.name.local == localName,
  );
}

XmlElement? _firstElement(XmlNode node, String localName) {
  return _elements(node, localName).firstOrNull;
}

Iterable<XmlElement> _children(XmlElement element, String localName) {
  return element.childElements.where((child) => child.name.local == localName);
}

String? _attribute(XmlElement? element, String localName) {
  if (element == null) return null;
  for (final attribute in element.attributes) {
    if (attribute.name.local == localName) return attribute.value;
  }
  return null;
}

String _textOf(XmlNode node) => node.innerText;

class _ManifestItem {
  const _ManifestItem({
    required this.id,
    required this.path,
    required this.mediaType,
    required this.properties,
  });

  final String id;
  final String path;
  final String mediaType;
  final String properties;
}

class _SpineItem {
  const _SpineItem({required this.path, required this.mediaType});
  final String path;
  final String mediaType;
}

class _RawTocEntry {
  const _RawTocEntry({
    required this.title,
    required this.path,
    required this.anchor,
    required this.depth,
  });

  final String title;
  final String path;
  final String? anchor;
  final int depth;
}
