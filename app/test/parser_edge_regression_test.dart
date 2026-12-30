// QA edge-regression coverage for the three document parsers and the loader.
//
// This file intentionally focuses on gaps left by the existing suites:
// txt_parser_test.dart, epub_parser_test.dart, pdf_book_source_test.dart,
// document_loader_test.dart and document_abnormal_test.dart already cover
// empty/corrupt/encrypted fixtures, nested navigation to depth one, overlong
// EPUB paragraphs and missing-file messages. Only the boundaries that those
// suites do not pin down are exercised here.
//
// The parser edge cases below were first reported as defects. They stay as
// regression guards for those contracts and must not be weakened.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:enough_convert/big5.dart';
import 'package:enough_convert/gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdf_reader/pdf_reader.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/services/document_loader.dart';
import 'package:reader_app/services/epub_parser.dart';
import 'package:reader_app/services/pdf_book_source.dart';
import 'package:reader_app/services/txt_parser.dart';

import 'support/epub_fixtures.dart';
import 'support/pdf_fixtures.dart';

const _containerXml = '''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''';

Matcher _readerError(String message) => isA<ReaderDocumentException>()
    .having((error) => error.message, 'message', message)
    .having((error) => error.toString(), 'toString()', message);

/// Builds an in-memory archive so every EPUB fixture is reproducible without
/// touching the checked-in samples.
Uint8List _zip(Map<String, Object> entries) {
  final archive = Archive();
  entries.forEach((name, content) {
    final List<int> bytes = content is String
        ? utf8.encode(content)
        : List<int>.from(content as List<int>);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

String _xhtml(String body) =>
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml">'
    '<head><title>fixture</title></head><body>$body</body></html>';

String _opf({required String manifest, required String spine}) =>
    '<?xml version="1.0" encoding="utf-8"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" '
    'unique-identifier="id">'
    '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
    '<dc:title>边界之书</dc:title><dc:creator>边界作者</dc:creator>'
    '</metadata>'
    '<manifest>$manifest</manifest>'
    '$spine'
    '</package>';

EpubSource _openEpub(
  Map<String, Object> packageFiles, {
  String bookId = 'edge-epub',
  String? fallbackTitle,
}) {
  return const EpubParser().openBytes(
    bytes: _zip(<String, Object>{
      'mimetype': 'application/epub+zip',
      'META-INF/container.xml': _containerXml,
      ...packageFiles,
    }),
    bookId: bookId,
    fallbackTitle: fallbackTitle,
  );
}

void main() {
  group('TXT edge cases', () {
    late Directory dir;
    const parser = TxtParser();

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('parser_edge_txt_');
    });

    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    String tempPath(String name) => p.join(dir.path, name);

    test('BOM-only and BOM+whitespace files are empty, while BOM+CRLF prose indexes cleanly', () async {
      final emptyPayloads = <String, List<int>>{
        'bom_only.txt': <int>[0xEF, 0xBB, 0xBF],
        'bom_whitespace.txt': <int>[
          0xEF,
          0xBB,
          0xBF,
          ...utf8.encode('\r\n \t\u3000\r\n'),
        ],
      };
      for (final entry in emptyPayloads.entries) {
        final file = File(tempPath(entry.key));
        await file.writeAsBytes(entry.value, flush: true);
        await expectLater(
          parser.indexFile(file.path),
          throwsA(_readerError('TXT 文件没有可显示的正文')),
          reason: '${entry.key} 只有 BOM 和空白，不应产生可读章节',
        );
      }

      final mixed = File(tempPath('bom_crlf.txt'));
      await mixed.writeAsBytes(<int>[
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('\r\n第一章 灯下\r\n第一行。\r\n\r\n第二行。\r\n'),
      ], flush: true);
      final index = await parser.indexFile(mixed.path);
      expect(index.encoding.kind, TextEncodingKind.utf8Bom);
      expect(index.encoding.bomBytes, 3);
      expect(index.title, 'bom_crlf');
      expect(index.chapters.map((c) => c.title).toList(), ['第一章 灯下']);

      final chapter = await parser.readChapter(index, 0);
      expect(chapter.plainText, '第一行。\n第二行。');
      expect(chapter.blocks.map((b) => b.text).toList(), ['第一行。', '第二行。']);
    });

    test(
      'UTF-16 probes are rejected with the dedicated conversion hint',
      () async {
        final payloads = <String, List<int>>{
          'utf16be_body.txt': <int>[0xFE, 0xFF, 0x00, 0x41, 0x00, 0x42],
          'utf16be_bom_only.txt': <int>[0xFE, 0xFF],
        };
        for (final entry in payloads.entries) {
          final file = File(tempPath(entry.key));
          await file.writeAsBytes(entry.value, flush: true);
          await expectLater(
            parser.indexFile(file.path),
            throwsA(_readerError('暂不支持 UTF-16 编码的 TXT，请转换为 UTF-8 后重试')),
            reason: entry.key,
          );
        }
      },
    );

    test(
      'a long heading-less UTF-8 line is read intact across several blocks',
      () async {
        // No newline and no heading: the whole file is one paragraph spanning
        // multiple 64 KiB read chunks, and the 64 KiB probe ends mid-character.
        final body = '风吹过书页，灯光落在桌面。' * 2000;
        expect(utf8.encode(body).length, greaterThan(64 * 1024));
        final file = File(tempPath('long_line.txt'));
        await file.writeAsString(body, flush: true);

        final index = await parser.indexFile(file.path);
        expect(index.encoding.kind, TextEncodingKind.utf8);
        expect(index.title, 'long_line');
        expect(index.chapters.map((c) => c.title).toList(), ['long_line']);

        final chapter = await parser.readChapter(index, 0);
        expect(chapter.plainText, body);
        expect(chapter.blocks, hasLength(1));
        expect(chapter.blocks.single.text, body);
        expect(chapter.blocks.single.text.length, body.length);
        expect(chapter.blocks.single.start, 0);
        expect(chapter.blocks.single.end, body.length);
      },
    );

    test(
      'maxLineBytes is inclusive at the limit and rejected one byte above it',
      () async {
        final atLimit = File(tempPath('line_at_limit.txt'));
        await atLimit.writeAsBytes(
          List<int>.filled(DocumentLimits.maxLineBytes, 0x61),
          flush: true,
        );
        final index = await parser.indexFile(atLimit.path);
        expect(index.chapters, hasLength(1));
        final chapter = await parser.readChapter(index, 0);
        expect(chapter.plainText.length, DocumentLimits.maxLineBytes);
        expect(chapter.plainText, 'a' * DocumentLimits.maxLineBytes);
        expect(chapter.blocks.map((b) => b.text.length).toList(), <int>[
          DocumentLimits.maxBlockCharacters,
          DocumentLimits.maxLineBytes - DocumentLimits.maxBlockCharacters,
        ]);
        expect(chapter.blocks[0].start, 0);
        expect(chapter.blocks[1].start, DocumentLimits.maxBlockCharacters);
        expect(chapter.blocks[1].end, DocumentLimits.maxLineBytes);
        for (final block in chapter.blocks) {
          expect(
            block.text.length,
            lessThanOrEqualTo(DocumentLimits.maxBlockCharacters),
          );
          expect(
            chapter.plainText.substring(block.start, block.end),
            block.text,
          );
        }
        expect(chapter.blocks.map((b) => b.text).join(), chapter.plainText);

        final overLimit = File(tempPath('line_over_limit.txt'));
        await overLimit.writeAsBytes(
          List<int>.filled(DocumentLimits.maxLineBytes + 1, 0x61),
          flush: true,
        );
        await expectLater(
          parser.indexFile(overLimit.path),
          throwsA(_readerError('TXT 中有过长的单行，当前版本无法打开')),
        );
      },
    );

    test('corruption past the 64 KiB probe indexes lazily and fails readably on read', () async {
      final bytes = <int>[...utf8.encode('${'a' * 70000}\n'), 0xFF, 0x0A];
      final file = File(tempPath('corrupt_after_probe.txt'));
      await file.writeAsBytes(bytes, flush: true);

      final index = await parser.indexFile(file.path);
      expect(index.encoding.kind, TextEncodingKind.utf8);
      expect(index.chapters, hasLength(1));

      await expectLater(
        parser.readChapter(index, 0),
        throwsA(_readerError('TXT 文本解码失败，文件可能已损坏')),
      );
    });

    test(
      'deleting the file after indexing yields a readable load error',
      () async {
        final file = File(tempPath('deleted_after_index.txt'));
        await file.writeAsString('没有标题的正文。\n', flush: true);
        final source = await TxtBookSource.openFile(
          path: file.path,
          bookId: 'txt-deleted',
        );
        expect(source.chapters, hasLength(1));
        await file.delete();

        await expectLater(
          source.loadChapter(0),
          throwsA(_readerError('无法读取 TXT 文件，请确认文件仍在设备上')),
        );
        await source.dispose();
      },
    );

    // A legacy multi-byte character may straddle the fixed 64 KiB probe
    // boundary; that is probe truncation, not a damaged file.
    test('a GBK probe ending on a lead byte still detects GBK and reads the chapter', () async {
      final codec = GbkCodec();
      const heading = '第一章 旧书';
      final headingBytes = codec.encode('$heading\n');
      final filler = 'a' * (64 * 1024 - headingBytes.length - 1);
      final line = '$filler旧${'a' * 20}';
      final body = '$line\n正文在灯下。\n';
      final file = File(tempPath('gbk_probe_boundary.txt'));
      await file.writeAsBytes(codec.encode('$heading\n$body'), flush: true);

      final index = await parser.indexFile(file.path);
      expect(index.encoding.kind, TextEncodingKind.gbk);
      expect(index.chapters.map((c) => c.title).toList(), [heading]);
      final chapter = await parser.readChapter(index, 0);
      expect(chapter.plainText, '$line\n正文在灯下。');
    });

    test('a Big5 probe ending on a lead byte still detects Big5 and reads the chapter', () async {
      final codec = Big5Codec();
      const heading = '第一章 舊書';
      final headingBytes = codec.encode('$heading\n');
      final filler = 'a' * (64 * 1024 - headingBytes.length - 1);
      final line = '$filler舊${'a' * 20}';
      final body = '$line\n正文在燈下。\n';
      final file = File(tempPath('big5_probe_boundary.txt'));
      await file.writeAsBytes(codec.encode('$heading\n$body'), flush: true);

      final index = await parser.indexFile(file.path);
      expect(index.encoding.kind, TextEncodingKind.big5);
      expect(index.chapters.map((c) => c.title).toList(), [heading]);
      final chapter = await parser.readChapter(index, 0);
      expect(chapter.plainText, '$line\n正文在燈下。');
    });

    test('truncated or malformed legacy bytes inside a short file are still reported', () async {
      final codec = GbkCodec();
      final truncated = File(tempPath('gbk_trailing_lead.txt'));
      // Shorter than 64 KiB, so the whole file is the probe: the final lead
      // byte is real truncation and must not be trimmed away by the detector.
      final truncatedBytes = <int>[...codec.encode('第一章 旧书\n正文在灯下。'), 0xB0];
      expect(truncatedBytes.length, lessThan(64 * 1024));
      await truncated.writeAsBytes(truncatedBytes, flush: true);
      await expectLater(
        parser.indexFile(truncated.path),
        throwsA(_readerError('TXT 文件编码无法识别或内容已损坏')),
      );

      final malformed = File(tempPath('gbk_invalid_pair.txt'));
      await malformed.writeAsBytes(<int>[
        ...codec.encode('第一章 旧书\n'),
        0xB0,
        0x0A,
        ...codec.encode('正文在灯下。\n'),
      ], flush: true);
      await expectLater(
        parser.indexFile(malformed.path),
        throwsA(_readerError('TXT 文件编码无法识别或内容已损坏')),
      );
    });

    // A blank fallback title used to trim to an empty string instead of
    // falling back to the file stem (or '未命名' for a blank stem).
    test('a whitespace-only fallbackTitle falls back to the file stem, not an empty title', () async {
      final file = File(tempPath('edge_blank_title.txt'));
      await file.writeAsString('没有章节标题的正文。\n', flush: true);
      final source = await TxtBookSource.openFile(
        path: file.path,
        bookId: 'txt-blank-title',
        fallbackTitle: '   ',
      );
      expect(source.title, 'edge_blank_title');
      expect(source.metadata.title, 'edge_blank_title');
      await source.dispose();

      final unnamed = File(tempPath(' .txt'));
      await unnamed.writeAsString('没有章节标题的正文。\n', flush: true);
      final second = await TxtBookSource.openFile(
        path: unnamed.path,
        bookId: 'txt-unnamed-title',
        fallbackTitle: '\t ',
      );
      expect(second.title, '未命名');
      expect(second.metadata.title, '未命名');
      await second.dispose();
    });

    // A physical line between maxBlockCharacters and maxLineBytes used to be
    // handed to layout as one oversized block; it must be split instead.
    test('a TXT line above maxBlockCharacters is split into bounded, lossless blocks', () async {
      final length = DocumentLimits.maxBlockCharacters + 1;
      final file = File(tempPath('oversized_block.txt'));
      await file.writeAsBytes(List<int>.filled(length, 0x61), flush: true);

      final index = await parser.indexFile(file.path);
      expect(index.chapters, hasLength(1));
      final chapter = await parser.readChapter(index, 0);
      expect(chapter.plainText, 'a' * length);
      expect(chapter.blocks.map((b) => b.text.length).toList(), <int>[
        DocumentLimits.maxBlockCharacters,
        1,
      ]);
      expect(chapter.blocks.map((b) => b.text).join(), 'a' * length);
      expect(chapter.blocks.map((b) => b.paragraphIndex).toList(), <int>[0, 1]);
      expect(chapter.blocks[0].start, 0);
      expect(chapter.blocks[1].start, DocumentLimits.maxBlockCharacters);
      for (final block in chapter.blocks) {
        expect(
          block.text.length,
          lessThanOrEqualTo(DocumentLimits.maxBlockCharacters),
        );
        expect(chapter.plainText.substring(block.start, block.end), block.text);
      }
      expect(chapter.blocks.last.end, chapter.plainText.length);
    });

    test('chunks never split a surrogate pair and keep offsets aligned across lines', () async {
      final prefixLength = DocumentLimits.maxBlockCharacters - 1;
      final longLine = '${'a' * prefixLength}😀${'b' * 100}终点';
      final text = '开篇\n$longLine\n结尾';
      final file = File(tempPath('surrogate_boundary.txt'));
      await file.writeAsString(text, flush: true);

      final index = await parser.indexFile(file.path);
      expect(index.chapters, hasLength(1));
      final chapter = await parser.readChapter(index, 0);
      expect(chapter.plainText, text);
      expect(chapter.plainText.length, text.length);
      // The emoji's high surrogate sits at maxBlockCharacters - 1 and its low
      // surrogate at maxBlockCharacters, so the naive cut would split the pair.
      expect(longLine.codeUnitAt(prefixLength), 0xD83D);
      expect(longLine.codeUnitAt(prefixLength + 1), 0xDE00);
      expect(chapter.blocks.map((b) => b.text.length).toList(), <int>[
        2,
        prefixLength,
        longLine.length - prefixLength,
        2,
      ]);
      expect(chapter.blocks[0].text, '开篇');
      expect(chapter.blocks[1].text, 'a' * prefixLength);
      expect(chapter.blocks[2].text, '😀${'b' * 100}终点');
      expect(chapter.blocks[3].text, '结尾');
      expect(chapter.blocks.map((b) => b.paragraphIndex).toList(), <int>[
        0,
        1,
        2,
        3,
      ]);

      final expectedStarts = <int>[
        0,
        3,
        3 + prefixLength,
        3 + longLine.length + 1,
      ];
      for (var i = 0; i < chapter.blocks.length; i++) {
        final block = chapter.blocks[i];
        expect(block.start, expectedStarts[i], reason: 'block $i start');
        expect(
          block.end,
          block.start + block.text.length,
          reason: 'block $i end',
        );
        expect(chapter.plainText.substring(block.start, block.end), block.text);
        expect(
          block.text.length,
          lessThanOrEqualTo(DocumentLimits.maxBlockCharacters),
        );
        final units = block.text.codeUnits;
        final highs = units.where((u) => u >= 0xD800 && u <= 0xDBFF).length;
        final lows = units.where((u) => u >= 0xDC00 && u <= 0xDFFF).length;
        expect(
          highs,
          lows,
          reason: 'block $i must not end on half a surrogate',
        );
      }
      expect(chapter.blocks.last.end, chapter.plainText.length);
    });
  });

  group('EPUB edge cases', () {
    test(
      'container pointing at a missing OPF reports the package is absent',
      () {
        expect(
          () => EpubParser().openBytes(
            bytes: _zip(<String, Object>{
              'META-INF/container.xml': '''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/missing.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
            }),
            bookId: 'missing-opf',
          ),
          throwsA(_readerError('EPUB 缺少内容清单，无法打开')),
        );
      },
    );

    test(
      'container without a rootfile and malformed container XML fail readably',
      () {
        final noRootfile = _zip(<String, Object>{
          'META-INF/container.xml':
              '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
              '<rootfiles/></container>',
        });
        expect(
          () =>
              EpubParser().openBytes(bytes: noRootfile, bookId: 'no-rootfile'),
          throwsA(_readerError('EPUB 缺少内容清单，无法打开')),
        );

        final malformed = _zip(<String, Object>{
          'META-INF/container.xml': '<container><rootfiles><rootfile',
        });
        expect(
          () =>
              EpubParser().openBytes(bytes: malformed, bookId: 'bad-container'),
          throwsA(_readerError('EPUB 文件损坏或格式不受支持')),
        );
      },
    );

    test('missing, empty, non-linear and dangling spines report no readable chapters', () {
      const manifest =
          '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>';
      final variants = <String, String>{
        'no spine element': _opf(manifest: manifest, spine: ''),
        'empty spine': _opf(manifest: manifest, spine: '<spine></spine>'),
        'only linear=no': _opf(
          manifest: manifest,
          spine: '<spine><itemref idref="c1" linear="no"/></spine>',
        ),
        'dangling idref and linear=NO': _opf(
          manifest: manifest,
          spine: '<spine><itemref idref="ghost"/><itemref idref="c1" linear="NO"/></spine>',
        ),
      };
      for (final entry in variants.entries) {
        expect(
          () => _openEpub(<String, Object>{
            'OEBPS/content.opf': entry.value,
            'OEBPS/ch1.xhtml': _xhtml('<p>不应被读到。</p>'),
          }, bookId: 'empty-spine'),
          throwsA(_readerError('EPUB 中没有可读取的正文章节')),
          reason: entry.key,
        );
      }
    });

    test(
      'linear=no chapters leave the spine and TOC while reading order survives',
      () async {
        final opf = _opf(
          manifest:
              '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="c3" href="ch3.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
          spine:
              '<spine><itemref idref="c1"/><itemref idref="c2" linear="yes"/>'
              '<itemref idref="c3" linear="no"/></spine>',
        );
        final nav = _xhtml(
          '<nav epub:type="toc" xmlns:epub="http://www.idpf.org/2007/ops"><ol>'
          '<li><a href="ch1.xhtml">开篇</a></li>'
          '<li><a href="ch2.xhtml">正文</a></li>'
          '<li><a href="ch3.xhtml">广告附页</a></li>'
          '</ol></nav>',
        );
        final source = _openEpub(<String, Object>{
          'OEBPS/content.opf': opf,
          'OEBPS/nav.xhtml': nav,
          'OEBPS/ch1.xhtml': _xhtml('<p>开篇正文。</p>'),
          'OEBPS/ch2.xhtml': _xhtml('<p>正文内容。</p>'),
          'OEBPS/ch3.xhtml': _xhtml('<p>附页内容。</p>'),
        }, bookId: 'linear');

        expect(source.chapters.map((c) => c.title).toList(), ['开篇', '正文']);
        expect(source.toc.map((e) => e.title).toList(), ['开篇', '正文']);
        expect(source.toc.map((e) => e.chapterIndex).toList(), [0, 1]);
        expect((await source.loadChapter(1)).plainText, '正文内容。');
        await expectLater(
          source.loadChapter(2),
          throwsA(_readerError('章节不存在')),
        );
        await source.dispose();
      },
    );

    test(
      'EPUB3 nav keeps three levels of nesting, group spans and deep anchors',
      () async {
        final opf = _opf(
          manifest:
              '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="c3" href="ch3.xhtml" media-type="application/xhtml+xml"/>'
              '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
          spine: '<spine><itemref idref="c1"/><itemref idref="c2"/><itemref idref="c3"/></spine>',
        );
        final nav = _xhtml(
          '<nav epub:type="toc" xmlns:epub="http://www.idpf.org/2007/ops"><h1>目录</h1><ol>'
          '<li><span>第一部 旧卷</span><ol>'
          '<li><a href="ch1.xhtml">第一章 开卷</a><ol>'
          '<li><a href="ch1.xhtml#note">注释一</a></li>'
          '</ol></li>'
          '<li><span>分组标题无链接</span><ol>'
          '<li><a href="ch2.xhtml#mid">第二章 中段</a></li>'
          '</ol></li>'
          '</ol></li>'
          '<li><a href="ch3.xhtml">第三章 收束</a></li>'
          '<li><a href="missing.xhtml">不存在的章节</a></li>'
          '</ol></nav>'
          '<nav epub:type="landmarks" xmlns:epub="http://www.idpf.org/2007/ops"><ol>'
          '<li><a href="ch2.xhtml">地标</a></li></ol></nav>',
        );
        final source = _openEpub(<String, Object>{
          'OEBPS/content.opf': opf,
          'OEBPS/nav.xhtml': nav,
          'OEBPS/ch1.xhtml': _xhtml('<h1 id="note">注释落点</h1><p>开卷正文。</p>'),
          'OEBPS/ch2.xhtml': _xhtml('<p>前段。</p><p id="mid">中段。</p>'),
          'OEBPS/ch3.xhtml': _xhtml('<p>收束。</p>'),
        }, bookId: 'nav-depth');

        expect(source.toc.map((e) => e.title).toList(), [
          '第一章 开卷',
          '注释一',
          '第二章 中段',
          '第三章 收束',
        ]);
        expect(source.toc.map((e) => e.depth).toList(), [1, 2, 2, 0]);
        expect(source.toc.map((e) => e.chapterIndex).toList(), [0, 0, 1, 2]);
        expect(source.toc.map((e) => e.anchor).toList(), [
          null,
          'note',
          'mid',
          null,
        ]);
        expect(source.chapters.map((c) => c.title).toList(), [
          '第一章 开卷',
          '第二章 中段',
          '第三章 收束',
        ]);

        final first = await source.loadChapter(0);
        expect(first.anchorParagraphs['note'], 0);
        expect(first.blocks.map((b) => b.text).toList(), ['注释落点', '开卷正文。']);
        final second = await source.loadChapter(1);
        expect(second.anchorParagraphs['mid'], 1);
        expect(second.blocks.map((b) => b.text).toList(), ['前段。', '中段。']);
        await source.dispose();
      },
    );

    test('NCX keeps three levels, unnamed entries and missing content landmarks in order', () async {
      final opf = _opf(
        manifest:
            '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="c3" href="ch3.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
        spine: '<spine toc="ncx"><itemref idref="c1"/><itemref idref="c2"/><itemref idref="c3"/></spine>',
      );
      const ncx = '''<?xml version="1.0" encoding="utf-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head><meta name="dtb:uid" content="edge"/></head>
  <docTitle><text>嵌套目录</text></docTitle>
  <navMap>
    <navPoint id="p1" playOrder="1"><navLabel><text>卷一</text></navLabel><content src="ch1.xhtml"/>
      <navPoint id="p2" playOrder="2"><navLabel><text>第一章</text></navLabel><content src="ch1.xhtml#s1"/>
        <navPoint id="p3" playOrder="3"><navLabel><text>第一节</text></navLabel><content src="ch1.xhtml#s1-1"/></navPoint>
        <navPoint id="nolabel" playOrder="4"><navLabel><text></text></navLabel><content src="ch2.xhtml#s2"/></navPoint>
      </navPoint>
      <navPoint id="nosrc" playOrder="5"><navLabel><text>无链接分组</text></navLabel></navPoint>
    </navPoint>
    <navPoint id="p4" playOrder="6"><navLabel><text>卷二</text></navLabel><content src="ch3.xhtml"/></navPoint>
  </navMap>
</ncx>''';
      final source = _openEpub(<String, Object>{
        'OEBPS/content.opf': opf,
        'OEBPS/toc.ncx': ncx,
        'OEBPS/ch1.xhtml': _xhtml('<p>卷一正文。</p>'),
        'OEBPS/ch2.xhtml': _xhtml('<p>无标题条目指向的正文。</p>'),
        'OEBPS/ch3.xhtml': _xhtml('<p>卷二正文。</p>'),
      }, bookId: 'ncx-depth');

      expect(source.toc.map((e) => e.title).toList(), [
        '卷一',
        '第一章',
        '第一节',
        '未命名章节',
        '卷二',
      ]);
      expect(source.toc.map((e) => e.depth).toList(), [0, 1, 2, 2, 0]);
      expect(source.toc.map((e) => e.chapterIndex).toList(), [0, 0, 0, 1, 2]);
      expect(source.toc.map((e) => e.anchor).toList(), [
        null,
        's1',
        's1-1',
        's2',
        null,
      ]);
      expect(source.chapters.map((c) => c.title).toList(), [
        '卷一',
        '未命名章节',
        '卷二',
      ]);
      await source.dispose();
    });

    test('empty or malformed EPUB3 nav falls back to the NCX table of contents', () async {
      final opf = _opf(
        manifest:
            '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="c2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
            '<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
        spine: '<spine toc="ncx"><itemref idref="c1"/><itemref idref="c2"/></spine>',
      );
      const ncx = '''<?xml version="1.0" encoding="utf-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head><meta name="dtb:uid" content="edge"/></head>
  <docTitle><text>回退目录</text></docTitle>
  <navMap>
    <navPoint id="n1"><navLabel><text>旧式目录</text></navLabel><content src="ch1.xhtml"/></navPoint>
    <navPoint id="n2"><navLabel><text>次章</text></navLabel><content src="ch2.xhtml#a"/></navPoint>
  </navMap>
</ncx>''';
      final navVariants = <String, String>{
        'empty nav': _xhtml(
          '<nav epub:type="toc" xmlns:epub="http://www.idpf.org/2007/ops"><ol></ol></nav>',
        ),
        'only a group label': _xhtml(
          '<nav epub:type="toc" xmlns:epub="http://www.idpf.org/2007/ops"><ol>'
          '<li><span>仅有分组</span></li></ol></nav>',
        ),
        'malformed nav XML':
            '<html><body><nav><ol><li><a href="ch1.xhtml">坏掉的目录</a></li>',
      };
      for (final variant in navVariants.entries) {
        final source = _openEpub(<String, Object>{
          'OEBPS/content.opf': opf,
          'OEBPS/toc.ncx': ncx,
          'OEBPS/nav.xhtml': variant.value,
          'OEBPS/ch1.xhtml': _xhtml('<p>第一章。</p>'),
          'OEBPS/ch2.xhtml': _xhtml('<p>第二章。</p>'),
        }, bookId: 'ncx-fallback-${variant.key}');
        expect(source.toc.map((e) => e.title).toList(), [
          '旧式目录',
          '次章',
        ], reason: variant.key);
        expect(source.toc.map((e) => e.anchor).toList(), [
          null,
          'a',
        ], reason: variant.key);
        expect(source.chapters.map((c) => c.title).toList(), [
          '旧式目录',
          '次章',
        ], reason: variant.key);
        await source.dispose();
      }
    });

    test('a spine file missing from the archive fails only when its chapter is loaded', () async {
      final opf = _opf(
        manifest:
            '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="c2" href="missing.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
        spine: '<spine><itemref idref="c1"/><itemref idref="c2"/></spine>',
      );
      final nav = _xhtml(
        '<nav epub:type="toc" xmlns:epub="http://www.idpf.org/2007/ops"><ol>'
        '<li><a href="ch1.xhtml">第一章 在</a></li>'
        '<li><a href="missing.xhtml">第二章 缺</a></li>'
        '</ol></nav>',
      );
      final source = _openEpub(<String, Object>{
        'OEBPS/content.opf': opf,
        'OEBPS/nav.xhtml': nav,
        'OEBPS/ch1.xhtml': _xhtml('<p>在的正文。</p>'),
      }, bookId: 'missing-chapter');

      expect(source.chapters.map((c) => c.title).toList(), ['第一章 在', '第二章 缺']);
      expect(source.toc.map((e) => e.title).toList(), ['第一章 在', '第二章 缺']);
      expect((await source.loadChapter(0)).plainText, '在的正文。');
      await expectLater(
        source.loadChapter(1),
        throwsA(_readerError('EPUB 章节内容缺失：第二章 缺')),
      );
      // The healthy neighbour stays readable after the failed load.
      expect((await source.loadChapter(0)).plainText, '在的正文。');
      await source.dispose();
    });

    test('an image-only chapter keeps its images, default alt text and empty plain text', () async {
      final opf = _opf(
        manifest:
            '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>',
        spine: '<spine><itemref idref="c1"/></spine>',
      );
      final nav = _xhtml(
        '<nav epub:type="toc" xmlns:epub="http://www.idpf.org/2007/ops"><ol>'
        '<li><a href="ch1.xhtml">图版</a></li></ol></nav>',
      );
      const coverBytes = <int>[
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        1,
        2,
        3,
      ];
      const detailBytes = <int>[10, 20, 30, 40];
      final source = _openEpub(<String, Object>{
        'OEBPS/content.opf': opf,
        'OEBPS/nav.xhtml': nav,
        'OEBPS/ch1.xhtml': _xhtml(
          '<div class="plate"><img src="images/cover.png" alt=""/>'
          '<img src="images/detail.png" alt="书页 &amp; 灯光"/></div>',
        ),
        'OEBPS/images/cover.png': coverBytes,
        'OEBPS/images/detail.png': detailBytes,
      }, bookId: 'image-only');

      final chapter = await source.loadChapter(0);
      expect(chapter.title, '图版');
      expect(chapter.plainText, isEmpty);
      expect(chapter.blocks, hasLength(2));
      expect(chapter.blocks.map((b) => b.kind).toList(), [
        DocumentBlockKind.image,
        DocumentBlockKind.image,
      ]);
      expect(chapter.blocks.map((b) => b.paragraphIndex).toList(), [0, 1]);
      expect(chapter.blocks.map((b) => b.alt).toList(), ['插图', '书页 & 灯光']);
      expect(chapter.blocks[0].imageBytes, orderedEquals(coverBytes));
      expect(chapter.blocks[1].imageBytes, orderedEquals(detailBytes));
      expect(
        chapter.blocks.every(
          (b) => b.text.isEmpty && b.start == 0 && b.end == 0,
        ),
        isTrue,
      );
      await source.dispose();
    });

    test(
      'an EPUB paragraph of exactly maxBlockCharacters is still accepted',
      () async {
        final limitText = '字' * DocumentLimits.maxBlockCharacters;
        final source = _openEpub(<String, Object>{
          'OEBPS/content.opf': _opf(
            manifest: '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>',
            spine: '<spine><itemref idref="c1"/></spine>',
          ),
          'OEBPS/ch1.xhtml': _xhtml('<p>$limitText</p>'),
        }, bookId: 'limit-paragraph');

        final chapter = await source.loadChapter(0);
        expect(chapter.blocks, hasLength(1));
        expect(
          chapter.blocks.single.text.length,
          DocumentLimits.maxBlockCharacters,
        );
        expect(chapter.plainText.length, DocumentLimits.maxBlockCharacters);
        await source.dispose();
      },
    );

    test('font and stylesheet obfuscation is tolerated, image encryption still is not', () async {
      String encryptionXml(List<String> uris) {
        final references = uris
            .map(
              (uri) =>
                  '<enc:EncryptedData><enc:CipherData>'
                  '<enc:CipherReference URI="$uri"/>'
                  '</enc:CipherData></enc:EncryptedData>',
            )
            .join();
        return '<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" '
            'xmlns:enc="http://www.w3.org/2001/04/xmlenc#">$references</encryption>';
      }

      final textOpf = _opf(
        manifest:
            '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="css" href="style.css" media-type="text/css"/>'
            '<item id="font" href="fonts/reader.otf" media-type="font/otf"/>',
        spine: '<spine><itemref idref="c1"/></spine>',
      );
      final textSource = _openEpub(<String, Object>{
        'OEBPS/content.opf': textOpf,
        'OEBPS/ch1.xhtml': _xhtml('<p>字体与样式被混淆，正文仍可读。</p>'),
        'OEBPS/style.css': 'p { color: #333; }',
        'OEBPS/fonts/reader.otf': <int>[1, 2, 3, 4],
        'META-INF/encryption.xml': encryptionXml(<String>[
          'OEBPS/style.css',
          'OEBPS/fonts/reader.otf',
        ]),
      }, bookId: 'font-css-encryption');
      expect(textSource.title, '边界之书');
      expect((await textSource.loadChapter(0)).plainText, '字体与样式被混淆，正文仍可读。');
      await textSource.dispose();

      final imageOpf = _opf(
        manifest:
            '<item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
            '<item id="pic" href="images/cover.png" media-type="image/png"/>',
        spine: '<spine><itemref idref="c1"/></spine>',
      );
      expect(
        () => _openEpub(<String, Object>{
          'OEBPS/content.opf': imageOpf,
          'OEBPS/ch1.xhtml': _xhtml(
            '<p>带图章节。</p><img src="images/cover.png"/>',
          ),
          'OEBPS/images/cover.png': <int>[9, 8, 7, 6],
          'META-INF/encryption.xml': encryptionXml(<String>[
            'OEBPS/images/cover.png',
          ]),
        }, bookId: 'image-encryption'),
        throwsA(_readerError('EPUB 受 DRM 保护，暂不支持打开')),
      );
    });
  });

  group('PDF edge cases', () {
    test(
      'outline entries with zero or negative pages clamp to the first page',
      () {
        const outline = <PdfBookmark>[
          PdfBookmark(id: 'zero', title: '第零页书签', pageNumber: 0),
          PdfBookmark(
            id: 'negative',
            title: '负页码书签',
            pageNumber: -3,
            children: <PdfBookmark>[
              PdfBookmark(id: 'child-zero', title: '子书签', pageNumber: 0),
            ],
          ),
          PdfBookmark(id: 'normal', title: '正常书签', pageNumber: 2),
        ];
        final toc = PdfBookSource.outlineToToc(outline, 3);
        expect(
          toc.map((e) => '${e.depth}:${e.title}@${e.chapterIndex}').toList(),
          <String>['0:第零页书签@0', '0:负页码书签@0', '1:子书签@0', '0:正常书签@1'],
        );
      },
    );

    test('a builder-produced PDF with zero pages is rejected, not padded with a blank page', () {
      final builder = PdfDocumentBuilder(title: '没有页面的书');
      final bytes = builder.toPdfBytes();
      expect(
        () => PdfBookSource.fromBytes(bytes: bytes, bookId: 'zero-pages'),
        throwsA(_readerError('无法打开这个 PDF：文件可能已损坏')),
      );
    });

    test('a blank page with a bookmark keeps the bookmark and yields an empty chapter', () async {
      final builder = PdfDocumentBuilder(title: '空白一页', author: '边界作者');
      builder.addPage(bookmarkTitle: '只有书签的一页', build: (_) {});
      final source = PdfBookSource.fromBytes(
        bytes: builder.toPdfBytes(),
        bookId: 'blank-page',
      );
      addTearDown(source.dispose);

      expect(source.title, '空白一页');
      expect(source.pageCount, 1);
      // The author outline keeps the bookmark title; chapter rows stay
      // page-based in PDF, even when the page has no text at all.
      expect(source.toc.map((e) => e.title).toList(), ['只有书签的一页']);
      expect(source.toc.single.chapterIndex, 0);
      expect(source.toc.single.depth, 0);
      expect(source.chapters.single.title, '第 1 页');
      expect(source.chapters.single.charCount, 0);

      final chapter = await source.loadChapter(0);
      expect(chapter.title, '第 1 页');
      expect(chapter.plainText, isEmpty);
      expect(chapter.blocks, isEmpty);
    });

    // A raw "/Encrypt" substring used to mark the whole file as encrypted,
    // including metadata titles, bookmarks and page text that mention it.
    test(
      'a PDF whose metadata and text merely mention /Encrypt opens normally',
      () async {
        final builder = PdfDocumentBuilder(
          title: 'Notes on /Encrypt 9 0 R Handling',
          author: 'Edge Case Author',
          subject: 'Not an encrypted document',
        );
        builder.addPage(
          bookmarkTitle: 'Bookmark /Encrypt 8 0 R',
          build: (page) {
            page
              ..addHeading('A plain page')
              ..addParagraph(
                'The body mentions /Encrypt 7 0 R but is not encrypted.',
              );
          },
        );
        // Uncompressed so the page content stream literally contains the text.
        final bytes = builder.toPdfBytes(compressStreams: false);

        final source = PdfBookSource.fromBytes(
          bytes: bytes,
          bookId: 'slash-encrypt-title',
        );
        addTearDown(source.dispose);
        expect(source.title, 'Notes on /Encrypt 9 0 R Handling');
        expect(source.pageCount, 1);
        expect(source.toc.map((e) => e.title).toList(), <String>[
          'Bookmark /Encrypt 8 0 R',
        ]);
        expect(
          (await source.loadChapter(0)).plainText,
          contains('/Encrypt 7 0 R'),
        );
      },
    );

    test('an /Encrypt mention in comments, hex strings or non-reference values is ignored', () async {
      final builder = PdfDocumentBuilder(title: 'Lexical decoys', author: 'QA');
      builder.addPage(
        bookmarkTitle: 'Still plain',
        build: (page) {
          page
            ..addHeading('Plain')
            ..addParagraph('Readable body.');
        },
      );
      final original = latin1.decode(
        builder.toPdfBytes(compressStreams: false),
      );
      final eofAt = original.lastIndexOf('%%EOF');
      expect(eofAt, greaterThan(0));
      // Injected after the xref and trailer so every existing byte offset
      // stays valid: a comment, plus a new informational object holding
      // nested literal and hex strings, a non-indirect /Encrypt value and
      // names that merely start with "Encrypt".
      const decoys =
          '% trailing comment mentioning /Encrypt 5 0 R\n'
          '11 0 obj\n'
          '<< /Literal (outer (nested) mention /Encrypt 5 0 R with \\) escape) '
          '/Hex <2F456E6372797074203520302052> '
          '/Encrypt null /EncryptMetadata true /Mark /EncryptX >>\n'
          'endobj\n';
      final decoyBytes = Uint8List.fromList(
        latin1.encode(original.replaceRange(eofAt, eofAt, decoys)),
      );
      final source = PdfBookSource.fromBytes(
        bytes: decoyBytes,
        bookId: 'slash-encrypt-decoys',
      );
      addTearDown(source.dispose);
      expect(source.title, 'Lexical decoys');
      expect(source.pageCount, 1);
      expect(
        (await source.loadChapter(0)).plainText,
        contains('Readable body.'),
      );
    });

    test('an /Encrypt indirect reference in the trailer is still rejected as encrypted', () {
      final builder = PdfDocumentBuilder(
        title: 'Actually encrypted',
        author: 'QA',
      );
      builder.addPage(
        bookmarkTitle: 'Page',
        build: (page) {
          page.addParagraph('Unreadable once encrypted.');
        },
      );
      final original = latin1.decode(
        builder.toPdfBytes(compressStreams: false),
      );
      const trailer = '/Info 3 0 R >>';
      expect(trailer.allMatches(original).length, 1);
      final encrypted = original.replaceFirst(
        trailer,
        '/Info 3 0 R /Encrypt 4 0 R >>',
      );
      expect(
        () => PdfBookSource.fromBytes(
          bytes: Uint8List.fromList(latin1.encode(encrypted)),
          bookId: 'trailer-encrypt',
        ),
        throwsA(_readerError('这个 PDF 已加密，当前版本无法打开')),
      );
    });
  });

  group('DocumentLoader edge cases', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('parser_edge_loader_');
    });

    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test(
      'a directory in place of a book file is reported as a missing file',
      () async {
        for (final format in BookFormat.values) {
          await expectLater(
            DocumentLoader.openFile(
              path: dir.path,
              format: format,
              bookId: 'directory-${format.name}',
            ),
            throwsA(_readerError('找不到这本书的文件')),
            reason: '目录被当作 ${format.name} 打开',
          );
        }
      },
    );

    test('opening a file as the wrong supported format always yields readable errors', () async {
      final payloads = <String, List<int>>{
        'text.txt': utf8.encode('第一章 真正的文本\n这里是文本内容。\n'),
        'book.pdf': buildNoOutlinePdf(),
        'book.epub': buildSimpleEpub(),
      };
      final paths = <String, String>{};
      for (final entry in payloads.entries) {
        final file = File(p.join(dir.path, entry.key));
        await file.writeAsBytes(entry.value, flush: true);
        paths[entry.key] = file.path;
      }

      Future<void> expectFails(
        String fileKey,
        BookFormat format,
        String message,
      ) async {
        await expectLater(
          DocumentLoader.openFile(
            path: paths[fileKey]!,
            format: format,
            bookId: '$fileKey-as-${format.name}',
          ),
          throwsA(_readerError(message)),
          reason: '$fileKey 当作 ${format.name} 阅读',
        );
      }

      await expectFails('text.txt', BookFormat.epub, 'EPUB 文件损坏或格式不受支持');
      await expectFails('book.pdf', BookFormat.epub, 'EPUB 文件损坏或格式不受支持');
      await expectFails('text.txt', BookFormat.pdf, '无法打开这个 PDF：文件可能已损坏');
      await expectFails('book.epub', BookFormat.pdf, '无法打开这个 PDF：文件可能已损坏');
      await expectFails('book.epub', BookFormat.txt, 'TXT 文件编码无法识别或内容已损坏');
    });
  });
}
