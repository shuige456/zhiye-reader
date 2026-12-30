import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/services/document_loader.dart';

import 'support/epub_fixtures.dart';
import 'support/pdf_fixtures.dart';

Future<void> _expectReadable(Future<Object?> future, Matcher messageMatcher) {
  return expectLater(
    future,
    throwsA(
      isA<ReaderDocumentException>().having(
        (error) => error.message,
        'message',
        messageMatcher,
      ),
    ),
  );
}

void main() {
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('reader_abnormal_test_');
  });

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  File write(String name, List<int> bytes) {
    final file = File('${temp.path}${Platform.pathSeparator}$name');
    file.writeAsBytesSync(bytes, flush: true);
    return file;
  }

  Future<DocumentSource> open(BookFormat format, String path) {
    return DocumentLoader.openFile(
      path: path,
      format: format,
      bookId: 'abnormal-${format.name}',
      fallbackTitle: '异常样本',
    );
  }

  test(
    'missing files produce the same readable message for all formats',
    () async {
      final missing = '${temp.path}${Platform.pathSeparator}不存在.bin';
      for (final format in BookFormat.values) {
        await _expectReadable(open(format, missing), equals('找不到这本书的文件'));
      }
    },
  );

  test(
    'TXT empty, blank, corrupt, binary and UTF-16 inputs fail readably',
    () async {
      await _expectReadable(
        open(BookFormat.txt, write('empty.txt', const []).path),
        equals('TXT 文件为空'),
      );
      await _expectReadable(
        open(BookFormat.txt, write('blank.txt', utf8.encode(' \r\n\t\n')).path),
        equals('TXT 文件没有可显示的正文'),
      );
      await _expectReadable(
        open(
          BookFormat.txt,
          write('corrupt.txt', List<int>.filled(600, 0xFF)).path,
        ),
        equals('TXT 文件编码无法识别或内容已损坏'),
      );
      await _expectReadable(
        open(
          BookFormat.txt,
          write('binary.txt', [0x41, 0x00, 0x42, 0x00]).path,
        ),
        equals('TXT 文件编码无法识别或内容已损坏'),
      );
      await _expectReadable(
        open(
          BookFormat.txt,
          write('utf16.txt', [0xFF, 0xFE, 0x41, 0x00, 0x42, 0x00]).path,
        ),
        contains('UTF-16'),
      );
      await _expectReadable(
        open(
          BookFormat.txt,
          write(
            'overlong-line.txt',
            utf8.encode('a' * (DocumentLimits.maxLineBytes + 1)),
          ).path,
        ),
        contains('过长的单行'),
      );
    },
  );

  test(
    'EPUB zero-byte, corrupt, DRM and overlong-paragraph inputs fail readably',
    () async {
      await _expectReadable(
        open(BookFormat.epub, write('empty.epub', const []).path),
        equals('EPUB 文件为空'),
      );
      await _expectReadable(
        open(
          BookFormat.epub,
          write(
            'corrupt.epub',
            utf8.encode('this is not an epub archive'),
          ).path,
        ),
        contains('EPUB 文件损坏'),
      );
      await _expectReadable(
        open(
          BookFormat.epub,
          write('encrypted.epub', buildSimpleEpub(encrypted: true)).path,
        ),
        equals('EPUB 受 DRM 保护，暂不支持打开'),
      );

      final overlong = write(
        'overlong-paragraph.epub',
        buildSimpleEpub(
          chapterBody:
              '<p>${'长' * (DocumentLimits.maxBlockCharacters + 1)}</p>',
        ),
      );
      final source = await open(BookFormat.epub, overlong.path);
      addTearDown(source.dispose);
      await _expectReadable(source.loadChapter(0), contains('过长的段落'));
    },
  );

  test('PDF zero-byte, corrupt and encrypted inputs fail readably', () async {
    await _expectReadable(
      open(BookFormat.pdf, write('empty.pdf', const []).path),
      equals('这个 PDF 是空文件'),
    );
    await _expectReadable(
      open(BookFormat.pdf, write('corrupt.pdf', buildCorruptPdfFixture()).path),
      equals('无法打开这个 PDF：文件可能已损坏'),
    );
    await _expectReadable(
      open(
        BookFormat.pdf,
        write('encrypted.pdf', buildEncryptedPdfFixture()).path,
      ),
      equals('这个 PDF 已加密，当前版本无法打开'),
    );
    await _expectReadable(
      open(
        BookFormat.pdf,
        write('truncated.pdf', buildSamplePdf().sublist(0, 10)).path,
      ),
      equals('无法打开这个 PDF：文件可能已损坏'),
    );
  });

  test(
    'valid tiny EPUB and TXT open through the loader and yield text offsets',
    () async {
      final epub = await open(
        BookFormat.epub,
        write('valid.epub', buildSimpleEpub()).path,
      );
      addTearDown(epub.dispose);
      expect(epub.formatLabel, 'EPUB');
      expect(epub.title, '异常样本测试书');
      final epubChapter = await epub.loadChapter(0);
      expect(epubChapter.plainText, '第一段。\n第二段。');
      expect(
        epubChapter.plainText.substring(
          epubChapter.textBlocks.last.start,
          epubChapter.textBlocks.last.end,
        ),
        '第二段。',
      );

      final txt = await open(
        BookFormat.txt,
        write(
          'valid.txt',
          Uint8List.fromList(utf8.encode('第一章 开始\n第一段。\n第二段。\n')),
        ).path,
      );
      addTearDown(txt.dispose);
      expect(txt.formatLabel, 'TXT');
      expect(txt.metadata.title, txt.title);
      expect(txt.toc, isNotEmpty);
      final txtChapter = await txt.loadChapter(0);
      expect(txtChapter.plainText, '第一段。\n第二段。');
      expect(txtChapter.textBlocks.last.start, '第一段。\n'.length);
      expect(
        txtChapter.plainText.substring(
          txtChapter.textBlocks.last.start,
          txtChapter.textBlocks.last.end,
        ),
        '第二段。',
      );
    },
  );
}
