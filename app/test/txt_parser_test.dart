import 'dart:convert';
import 'dart:io';

import 'package:enough_convert/big5.dart';
import 'package:enough_convert/gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/services/txt_parser.dart';

void main() {
  late Directory temp;
  const parser = TxtParser();

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('reader_txt_test_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  File file(String name, List<int> bytes) {
    final f = File('${temp.path}${Platform.pathSeparator}$name');
    f.writeAsBytesSync(bytes, flush: true);
    return f;
  }

  test('encoding probe distinguishes UTF-8, UTF-8 BOM, GBK and Big5', () {
    expect(
      parser.detectEncoding(utf8.encode('测试文本')).kind,
      TextEncodingKind.utf8,
    );
    expect(
      parser.detectEncoding([0xEF, 0xBB, 0xBF, ...utf8.encode('测试文本')]).kind,
      TextEncodingKind.utf8Bom,
    );
    final gbkBytes = const GbkCodec().encode('旧书页在灯下，阅读是一件安静的事。');
    expect(parser.detectEncoding(gbkBytes).kind, TextEncodingKind.gbk);
    final big5Bytes = Big5Codec().encode('閱讀舊書頁，這是一段安靜的時光。');
    expect(parser.detectEncoding(big5Bytes).kind, TextEncodingKind.big5);
  });

  test('BOM + Chinese headings produce chapters and lazy body text', () async {
    final f = file('book.txt', [
      0xEF,
      0xBB,
      0xBF,
      ...utf8.encode('第一章 起点\n第一段。\n\n第二段。\n第二章 远方\n第三段。\n'),
    ]);
    final index = await parser.indexFile(f.path, fallbackTitle: '测试书');
    expect(index.encoding.kind, TextEncodingKind.utf8Bom);
    expect(index.chapters.map((c) => c.title), ['第一章 起点', '第二章 远方']);
    final first = await parser.readChapter(index, 0);
    expect(first.title, '第一章 起点');
    expect(first.plainText, '第一段。\n第二段。');
    expect(first.textBlocks.length, 2);
    expect(first.textBlocks.last.start, '第一段。\n'.length);
    final second = await parser.readChapter(index, 1);
    expect(second.plainText, '第三段。');
  });

  test('GBK with CRLF decodes without mojibake', () async {
    final content = '第一章 老书\r\n旧书页在灯下。\r\n\r\n第二段也在。\r\n第二章 清晨\r\n早安。\r\n';
    final f = file('gbk.txt', const GbkCodec().encode(content));
    final index = await parser.indexFile(f.path, fallbackTitle: '旧书页');
    expect(index.encoding.kind, TextEncodingKind.gbk);
    expect(index.chapters.map((c) => c.title), ['第一章 老书', '第二章 清晨']);
    final text = await parser.readChapter(index, 0);
    expect(text.plainText, '旧书页在灯下。\n第二段也在。');
  });

  test('Big5 traditional text decodes cleanly', () async {
    final content = '第一章 舊書頁\n閱讀是一件安靜的事。\n第二章 清晨\n時光慢慢走。\n';
    final f = file('big5.txt', Big5Codec().encode(content));
    final index = await parser.indexFile(f.path, fallbackTitle: '舊書');
    expect(index.encoding.kind, TextEncodingKind.big5);
    expect(index.chapters.first.title, '第一章 舊書頁');
    expect((await parser.readChapter(index, 0)).plainText, '閱讀是一件安靜的事。');
  });

  test(
    'no heading falls back to a single chapter and preamble is preserved',
    () async {
      final f = file('noheading.txt', utf8.encode('纸页上的星光\n这是第一段。\n这是第二段。'));
      final index = await parser.indexFile(f.path, fallbackTitle: '文件名之外');
      expect(index.chapters, hasLength(1));
      expect(index.chapters.single.title, '文件名之外');
      expect(
        (await parser.readChapter(index, 0)).plainText,
        '纸页上的星光\n这是第一段。\n这是第二段。',
      );
    },
  );

  test(
    'preamble, Chapter X, numbered and named headings are recognised',
    () async {
      final f = file(
        'headings.txt',
        utf8.encode(
          '书名页\n前言正文。\nChapter 1: Dawn\nEnglish body.\n2. 第二节\n数字标题正文。\n尾声\n最后一句。\n',
        ),
      );
      final index = await parser.indexFile(f.path, fallbackTitle: '书名页');
      expect(index.chapters.map((c) => c.title), [
        '书名页',
        'Chapter 1: Dawn',
        '2. 第二节',
        '尾声',
      ]);
      expect((await parser.readChapter(index, 0)).plainText, '书名页\n前言正文。');
      expect((await parser.readChapter(index, 1)).plainText, 'English body.');
      expect((await parser.readChapter(index, 2)).plainText, '数字标题正文。');
      expect((await parser.readChapter(index, 3)).plainText, '最后一句。');
    },
  );

  test('chapters split correctly across tiny read blocks', () async {
    const small = TxtParser(blockSize: 5);
    final f = file(
      'smallblocks.txt',
      utf8.encode('第一章 起点\n短文本。\n第二章 终点\n还有一句。\n'),
    );
    final index = await small.indexFile(f.path, fallbackTitle: '分块');
    expect(index.chapters, hasLength(2));
    expect((await small.readChapter(index, 0)).plainText, '短文本。');
    expect((await small.readChapter(index, 1)).plainText, '还有一句。');
  });

  test(
    'overlong single line stays bounded while readChapter returns it intact',
    () async {
      const tinyPrefix = TxtParser(blockSize: 16, maxLinePrefix: 32);
      final body = '长' * 1000;
      final f = file('longline.txt', utf8.encode(body));
      final index = await tinyPrefix.indexFile(f.path, fallbackTitle: '长行');
      expect(index.chapters, hasLength(1));
      expect((await tinyPrefix.readChapter(index, 0)).plainText, body);
    },
  );

  test('empty and out-of-range requests fail with readable errors', () async {
    final f = file('empty.txt', const []);
    await expectLater(
      parser.indexFile(f.path),
      throwsA(
        isA<ReaderDocumentException>().having(
          (e) => e.message,
          'message',
          'TXT 文件为空',
        ),
      ),
    );
    final normal = file('normal.txt', utf8.encode('正文。'));
    final index = await parser.indexFile(normal.path);
    await expectLater(
      parser.readChapter(index, 3),
      throwsA(isA<ReaderDocumentException>()),
    );
  });
}
