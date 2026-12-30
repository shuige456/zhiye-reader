import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_reader/pdf_reader.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/services/pdf_book_source.dart';

import 'support/pdf_fixtures.dart';

void main() {
  group('PdfBookSource', () {
    test('maps metadata, pages, outline and plain text offsets', () async {
      final source = PdfBookSource.fromBytes(
        bytes: buildSamplePdf(),
        bookId: 'pdf-sample',
        fallbackTitle: 'fallback name',
      );
      addTearDown(source.dispose);

      expect(source.bookId, 'pdf-sample');
      expect(source.title, samplePdfTitle);
      expect(source.author, samplePdfAuthor);
      expect(source.formatLabel, 'PDF');
      expect(source.pageCount, samplePdfPageCount);
      expect(source.chapters, hasLength(samplePdfPageCount));
      expect(source.chapters.first.id, 'page-1');
      expect(source.chapters.first.title, '第 1 页');
      expect(
        source.chapters.first.charCount,
        source.pageAt(0).plainText.length,
      );

      expect(
        source.toc.map((entry) => entry.title).toList(),
        samplePdfBookmarks,
      );
      expect(source.toc.map((entry) => entry.depth), everyElement(0));
      expect(source.toc.map((entry) => entry.chapterIndex).toList(), <int>[
        0,
        1,
        2,
        3,
      ]);

      final parsed = await source.loadChapter(0);
      final page = source.pageAt(0);
      expect(parsed.index, 0);
      expect(parsed.title, '第 1 页');
      expect(parsed.plainText, page.plainText);
      expect(parsed.textBlocks, isNotEmpty);
      expect(parsed.plainText, contains('quiet things'));
      for (final block in parsed.textBlocks) {
        expect(parsed.plainText.substring(block.start, block.end), block.text);
      }
      expect(parsed.textBlocks.last.end, parsed.plainText.length);
      // Same chapter comes from the small LRU cache with equal content.
      expect((await source.loadChapter(0)).plainText, parsed.plainText);
      await expectLater(
        source.loadChapter(99),
        throwsA(isA<ReaderDocumentException>()),
      );
    });

    test('falls back to filename title and anonymous author', () {
      final builder =
          PdfDocumentBuilder(
            title: '',
            author: '',
            subject: 'fallback fixture',
            keywords: '',
            creator: '',
            producer: '',
          )..addPage(
            build: (page) => page.addParagraph('A leaf without metadata.'),
          );
      final source = PdfBookSource.fromBytes(
        bytes: builder.toPdfBytes(),
        bookId: 'fallback',
        fallbackTitle: '本地文件',
      );

      expect(source.title, '本地文件');
      expect(source.author, '佚名');
      expect(source.pageCount, 1);
      expect(source.toc, isEmpty);
    });

    test('PDF without outline keeps pages but reports an empty TOC', () {
      final source = PdfBookSource.fromBytes(
        bytes: buildNoOutlinePdf(),
        bookId: 'no-outline',
      );

      expect(source.title, 'Pages Without Outline');
      expect(source.pageCount, 2);
      expect(source.chapters, hasLength(2));
      expect(source.toc, isEmpty);
    });

    test('nested outline preserves reading order, depth and page mapping', () {
      const outline = <PdfBookmark>[
        PdfBookmark(
          id: 'root',
          title: 'Part One',
          pageNumber: 1,
          children: <PdfBookmark>[
            PdfBookmark(id: 'child', title: 'Chapter A', pageNumber: 2),
            PdfBookmark(
              id: 'branch',
              title: 'Chapter B',
              pageNumber: 3,
              children: <PdfBookmark>[
                PdfBookmark(id: 'leaf', title: 'Section B.1', pageNumber: 4),
              ],
            ),
          ],
        ),
        PdfBookmark(id: 'tail', title: ' ', pageNumber: 99),
        PdfBookmark(id: 'part2', title: 'Part Two', pageNumber: 1),
      ];

      final toc = PdfBookSource.outlineToToc(outline, 4);
      expect(
        toc.map(
          (entry) => '${entry.depth}:${entry.title}@${entry.chapterIndex}',
        ),
        <String>[
          '0:Part One@0',
          '1:Chapter A@1',
          '1:Chapter B@2',
          '2:Section B.1@3',
          '0:未命名书签@3',
          '0:Part Two@0',
        ],
      );
    });

    test(
      'rejects empty, non-PDF and encrypted payloads with calm messages',
      () {
        void expectMessage(Uint8List bytes, String message) {
          expect(
            () => PdfBookSource.fromBytes(bytes: bytes, bookId: 'bad'),
            throwsA(
              isA<ReaderDocumentException>().having(
                (error) => error.message,
                'message',
                message,
              ),
            ),
          );
        }

        expectMessage(Uint8List(0), '这个 PDF 是空文件');
        expectMessage(
          Uint8List.fromList('plain text, not a PDF'.codeUnits),
          '无法打开这个 PDF：文件可能已损坏',
        );
        expectMessage(buildEncryptedPdfFixture(), '这个 PDF 已加密，当前版本无法打开');
      },
    );

    test('rejects structural corruption and a PDF with zero pages', () {
      final sample = buildSamplePdf();
      final payloads = <String, Uint8List>{
        'unparseable body': buildCorruptPdfFixture(),
        'truncated sample': Uint8List.sublistView(
          sample,
          0,
          sample.length ~/ 2,
        ),
        'header only': Uint8List.fromList('%PDF-1.7\n%%EOF\n'.codeUnits),
      };
      for (final entry in payloads.entries) {
        expect(
          () => PdfBookSource.fromBytes(bytes: entry.value, bookId: 'corrupt'),
          throwsA(
            isA<ReaderDocumentException>().having(
              (error) => error.message,
              'message',
              '无法打开这个 PDF：文件可能已损坏',
            ),
          ),
          reason: '损坏的 PDF 应被拒绝：${entry.key}',
        );
      }
    });

    test('missing local file and disposed source fail gently', () async {
      await expectLater(
        PdfBookSource.openFile(
          path: '../samples/这份文件不存在.pdf',
          bookId: 'missing',
        ),
        throwsA(
          isA<ReaderDocumentException>().having(
            (error) => error.message,
            'message',
            '找不到这本书的文件',
          ),
        ),
      );

      final source = PdfBookSource.fromBytes(
        bytes: buildSamplePdf(),
        bookId: 'dispose',
      );
      await source.dispose();
      expect(
        () => source.pageAt(0),
        throwsA(
          isA<ReaderDocumentException>().having(
            (error) => error.message,
            'message',
            'PDF 已关闭，请重新打开',
          ),
        ),
      );
      await expectLater(
        source.loadChapter(0),
        throwsA(isA<ReaderDocumentException>()),
      );
    });

    test('opens the checked-in sample file from disk', () async {
      final file = File('../samples/纸页测试文档.pdf');
      expect(file.existsSync(), isTrue, reason: 'run the fixture tool first');
      final source = await PdfBookSource.openFile(
        path: file.path,
        bookId: 'checked-in-sample',
      );
      addTearDown(source.dispose);

      expect(source.title, samplePdfTitle);
      expect(source.pageCount, samplePdfPageCount);
      expect(source.toc.first.title, samplePdfBookmarks.first);
      expect((await source.loadChapter(2)).plainText, isNotEmpty);
    });
  });
}
