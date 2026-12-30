import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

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
    <dc:title>异常样本测试书</dc:title>
    <dc:creator>测试作者</dc:creator>
  </metadata>
  <manifest>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="c1"/></spine>
</package>
''';

const _encryptionXml = '''
<encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container"
            xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
  <enc:EncryptedData>
    <enc:CipherData><enc:CipherReference URI="OEBPS/ch1.xhtml"/></enc:CipherData>
  </enc:EncryptedData>
</encryption>
''';

/// Builds a tiny, valid EPUB with one chapter. Used to exercise the loader
/// with encrypted and overlong inputs that would be impractical as fixtures.
Uint8List buildSimpleEpub({
  String chapterBody = '<p>第一段。</p><p>第二段。</p>',
  bool encrypted = false,
}) {
  final archive = Archive();
  void add(String name, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add('mimetype', 'application/epub+zip');
  add('META-INF/container.xml', _containerXml);
  add('OEBPS/content.opf', _opf);
  add(
    'OEBPS/ch1.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
        '$chapterBody</body></html>',
  );
  if (encrypted) add('META-INF/encryption.xml', _encryptionXml);
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

/// An EPUB whose first spine item is a cover wrapper that produces no readable
/// blocks (only an unsupported SVG image), followed by one real chapter.
Uint8List buildEpubWithBlankLeadingChapter() {
  final archive = Archive();
  void add(String name, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add('mimetype', 'application/epub+zip');
  add('META-INF/container.xml', _containerXml);
  add('OEBPS/content.opf', '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>首章空白测试书</dc:title>
    <dc:creator>测试作者</dc:creator>
  </metadata>
  <manifest>
    <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="cover"/><itemref idref="c1"/></spine>
</package>
''');
  add(
    'OEBPS/cover.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><body>'
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'
        '<rect width="100" height="100" fill="#f6f1e8"/></svg>'
        '</body></html>',
  );
  add(
    'OEBPS/ch1.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html xmlns="http://www.w3.org/1999/xhtml"><head>'
        '<title>可读首章</title></head><body><h1>可读首章</h1>'
        '<p>可读正文，从第一页开始。</p></body></html>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}
