import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/services/epub_parser.dart';

const _tinyPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';

const _containerXml = '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>
''';

const _opf = '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>纸页测试书</dc:title>
    <dc:creator>测试作者</dc:creator>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="cover" href="Text/cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
    <item id="img" href="Images/pic.png" media-type="image/png"/>
    <item id="css" href="Styles/main.css" media-type="text/css"/>
  </manifest>
  <spine>
    <itemref idref="cover"/>
    <itemref idref="c1"/>
    <itemref idref="c2"/>
  </spine>
</package>
''';

const _nav = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
  <head><title>目录</title></head>
  <body>
    <nav epub:type="toc">
      <ol>
        <li><a href="Text/cover.xhtml">扉页</a></li>
        <li><a href="Text/ch1.xhtml">第一章 纸页</a>
          <ol><li><a href="Text/ch1.xhtml#sec-one">第一节 光</a></li></ol>
        </li>
        <li><a href="Text/ch2.xhtml">第二章 回声</a></li>
      </ol>
    </nav>
  </body>
</html>
''';

const _cover = '''
<html xmlns="http://www.w3.org/1999/xhtml"><body>
  <h1>扉页</h1>
  <img src="../Images/pic.png" alt="星图 &amp; 夜"/>
  <p>插图之前</p>
</body></html>
''';

const _chapterOne = '''
<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title>
<style>p { color: red; }</style></head><body>
  <h1 id="sec-one">第一节 光</h1>
  <!-- 注释不应进入正文 -->
  <p>第一段&nbsp;文字，&mdash;有&#21313;个字符。</p>
  <p>第二段<br/>换行 &amp; 继续。</p>
  <div><span id="inline">行内</span>锚点后。</div>
  <p><img src="../Images/pic.png" alt="星图 &amp; 夜"/></p>
  <p>图后段落。</p>
</body></html>
''';

const _chapterTwo = '''
<html xmlns="http://www.w3.org/1999/xhtml"><body><p>终章正文。</p></body></html>
''';

void main() {
  Uint8List buildEpub({
    bool withNav = true,
    bool withNcx = false,
    bool encrypted = false,
    bool includeMissingImage = false,
  }) {
    final archive = Archive();
    void add(String name, String text) {
      final bytes = utf8.encode(text);
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add('mimetype', 'application/epub+zip');
    add('META-INF/container.xml', _containerXml);
    var opf = _opf;
    if (!withNav) {
      opf = opf.replaceFirst(RegExp(r'\s*<item id="nav"[^>]*/>'), '');
    }
    if (withNcx) {
      opf = opf.replaceFirst(
        '</manifest>',
        '  <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>\n  </manifest>',
      );
      opf = opf.replaceFirst('<spine>', '<spine toc="ncx">');
      add('OEBPS/toc.ncx', _ncx);
    }
    add('OEBPS/content.opf', opf);
    if (withNav) add('OEBPS/nav.xhtml', _nav);
    add('OEBPS/Text/cover.xhtml', _cover);
    add('OEBPS/Text/ch1.xhtml', _chapterOne);
    add('OEBPS/Text/ch2.xhtml', _chapterTwo);
    add('OEBPS/Styles/main.css', 'body { margin: 0; }');
    if (!includeMissingImage) {
      final png = base64Decode(_tinyPngBase64);
      archive.addFile(ArchiveFile('OEBPS/Images/pic.png', png.length, png));
    }
    if (encrypted) {
      add(
        'META-INF/encryption.xml',
        '''<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <EncryptedData xmlns="http://www.w3.org/2001/04/xmlenc#">
    <CipherData><CipherReference URI="OEBPS/Text/ch1.xhtml"/></CipherData>
  </EncryptedData>
</encryption>''',
      );
    }
    final encoded = ZipEncoder().encode(archive)!;
    return Uint8List.fromList(encoded);
  }

  group('EpubParser', () {
    test(
      'reads metadata, spine chapters and nested navigation lazily',
      () async {
        final source = const EpubParser().openBytes(
          bytes: buildEpub(),
          bookId: 'book123',
        );

        expect(source.title, '纸页测试书');
        expect(source.author, '测试作者');
        expect(source.formatLabel, 'EPUB');
        expect(source.chapters.map((c) => c.title), ['扉页', '第一章 纸页', '第二章 回声']);
        expect(source.toc, hasLength(4));
        expect(source.toc.map((e) => e.title), [
          '扉页',
          '第一章 纸页',
          '第一节 光',
          '第二章 回声',
        ]);
        expect(source.toc.map((e) => e.chapterIndex), [0, 1, 1, 2]);
        expect(source.toc.map((e) => e.depth), [0, 0, 1, 0]);
        expect(source.toc[2].anchor, 'sec-one');

        final chapter = await source.loadChapter(1);
        expect(chapter.anchorParagraphs['sec-one'], 0);
        expect(chapter.anchorParagraphs['inline'], 3);
        expect(chapter.blocks, hasLength(6));
        expect(chapter.blocks[0].text, '第一节 光');
        expect(chapter.blocks[1].text, '第一段 文字，—有十个字符。');
        expect(chapter.blocks[2].text, '第二段 换行 & 继续。');
        expect(chapter.blocks[3].text, '行内锚点后。');
        expect(chapter.blocks[4].kind, DocumentBlockKind.image);
        expect(chapter.blocks[4].alt, '星图 & 夜');
        expect(chapter.blocks[4].imageBytes, base64Decode(_tinyPngBase64));
        expect(chapter.blocks[5].text, '图后段落。');
        expect(chapter.plainText.contains('注释不应进入正文'), isFalse);
        expect(chapter.plainText.contains('color: red'), isFalse);
        for (final block in chapter.textBlocks) {
          expect(
            chapter.plainText.substring(block.start, block.end),
            block.text,
          );
        }

        final again = await source.loadChapter(1);
        expect(identical(chapter, again), isTrue);
        await source.dispose();
        await expectLater(
          source.loadChapter(1),
          throwsA(isA<ReaderDocumentException>()),
        );
      },
    );

    test('cover chapter keeps an image between paragraphs', () async {
      final source = const EpubParser().openBytes(
        bytes: buildEpub(),
        bookId: 'cover',
      );
      final chapter = await source.loadChapter(0);
      expect(chapter.blocks.map((b) => b.kind), [
        DocumentBlockKind.text,
        DocumentBlockKind.image,
        DocumentBlockKind.text,
      ]);
      expect(chapter.blocks[2].text, '插图之前');
      await source.dispose();
    });

    test('falls back to NCX navigation with nested depth', () async {
      final source = const EpubParser().openBytes(
        bytes: buildEpub(withNav: false, withNcx: true),
        bookId: 'ncx',
      );
      expect(source.toc, hasLength(4));
      expect(source.toc.map((e) => e.title), [
        '扉页',
        '第一章 纸页',
        '第一节 光',
        '第二章 回声',
      ]);
      expect(source.toc[2].depth, 1);
      expect(source.toc[2].anchor, 'sec-one');
      await source.dispose();
    });

    test('uses spine fallback when no navigation exists', () async {
      final source = const EpubParser().openBytes(
        bytes: buildEpub(withNav: false),
        bookId: 'plain',
      );
      expect(source.toc, hasLength(3));
      expect(source.toc.map((e) => e.chapterIndex), [0, 1, 2]);
      expect(source.toc.every((e) => e.anchor == null), isTrue);
      await source.dispose();
    });

    test('tolerates a missing image while keeping text', () async {
      final source = const EpubParser().openBytes(
        bytes: buildEpub(includeMissingImage: true),
        bookId: 'noimg',
      );
      final chapter = await source.loadChapter(1);
      expect(
        chapter.blocks.where((b) => b.kind == DocumentBlockKind.image),
        isEmpty,
      );
      expect(chapter.blocks.last.text, '图后段落。');
      await source.dispose();
    });

    test(
      'rejects corrupt archives and missing containers with user-facing errors',
      () {
        expect(
          () => const EpubParser().openBytes(bytes: [1, 2, 3], bookId: 'bad'),
          throwsA(
            isA<ReaderDocumentException>().having(
              (e) => e.message,
              'message',
              contains('损坏'),
            ),
          ),
        );
        final emptyArchive = Archive()
          ..addFile(
            ArchiveFile('mimetype', 20, utf8.encode('application/epub+zip')),
          );
        final bytes = Uint8List.fromList(ZipEncoder().encode(emptyArchive)!);
        expect(
          () =>
              const EpubParser().openBytes(bytes: bytes, bookId: 'nocontainer'),
          throwsA(
            isA<ReaderDocumentException>().having(
              (e) => e.message,
              'message',
              contains('容器'),
            ),
          ),
        );
      },
    );

    test('rejects DRM encrypted chapters', () {
      expect(
        () => const EpubParser().openBytes(
          bytes: buildEpub(encrypted: true),
          bookId: 'drm',
        ),
        throwsA(
          isA<ReaderDocumentException>().having(
            (e) => e.message,
            'message',
            contains('DRM'),
          ),
        ),
      );
    });
  });
}

const _ncx = '''
<?xml version="1.0" encoding="utf-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="p1" playOrder="1">
      <navLabel><text>扉页</text></navLabel>
      <content src="Text/cover.xhtml"/>
    </navPoint>
    <navPoint id="p2" playOrder="2">
      <navLabel><text>第一章 纸页</text></navLabel>
      <content src="Text/ch1.xhtml"/>
      <navPoint id="p3" playOrder="3">
        <navLabel><text>第一节 光</text></navLabel>
        <content src="Text/ch1.xhtml#sec-one"/>
      </navPoint>
    </navPoint>
    <navPoint id="p4" playOrder="4">
      <navLabel><text>第二章 回声</text></navLabel>
      <content src="Text/ch2.xhtml"/>
    </navPoint>
  </navMap>
</ncx>
''';
