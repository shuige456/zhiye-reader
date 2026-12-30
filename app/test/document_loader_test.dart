import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/models/document.dart';
import 'package:reader_app/services/document_loader.dart';

Book _book({
  required BookFormat format,
  required String path,
  String? id,
  String? title,
}) {
  return Book(
    id: id ?? 'loader-${format.name}',
    title: title ?? '统一文档测试',
    format: format,
    filePath: path,
    fileHash: 'hash-${format.name}',
    fileSize: 1,
    addedAt: DateTime.utc(2026, 12, 30),
  );
}

void main() {
  test(
    'all formats expose one metadata, chapter, TOC and text contract',
    () async {
      final cases = <(BookFormat, String, String)>[
        (BookFormat.epub, '../samples/纸页测试书_EPUB3.epub', 'EPUB'),
        (BookFormat.pdf, '../samples/纸页测试文档.pdf', 'PDF'),
        (BookFormat.txt, '../samples/纸页上的星光.txt', 'TXT'),
      ];

      for (final (format, path, label) in cases) {
        final book = _book(format: format, path: path, title: '纸页上的星光');
        final source = await DocumentLoader.openBook(book);

        expect(source.metadata.bookId, book.id);
        expect(source.metadata.title, source.title);
        expect(source.metadata.author, source.author);
        expect(source.metadata.formatLabel, label);
        expect(source.formatLabel, label);
        expect(source.title, isNotEmpty);
        expect(source.author, isNotEmpty);
        expect(source.chapters, isNotEmpty);
        expect(source.toc, isNotEmpty);

        final seenIds = <String>{};
        for (var i = 0; i < source.chapters.length; i++) {
          final info = source.chapters[i];
          expect(info.index, i);
          expect(info.id, isNotEmpty);
          expect(
            seenIds.add(info.id),
            isTrue,
            reason: 'chapter ids must be unique',
          );
          expect(info.title, isNotEmpty);
          if (format == BookFormat.epub) {
            expect(info.charCount, isNull);
          } else {
            expect(info.charCount, isNotNull);
            expect(info.charCount!, greaterThanOrEqualTo(0));
          }
        }

        for (final entry in source.toc) {
          expect(entry.title, isNotEmpty);
          expect(
            entry.chapterIndex,
            inInclusiveRange(0, source.chapters.length - 1),
          );
          expect(entry.depth, greaterThanOrEqualTo(0));
        }

        for (var i = 0; i < source.chapters.length; i++) {
          final chapter = await source.loadChapter(i);
          expect(chapter.index, i);
          expect(chapter.title, source.chapters[i].title);
          expect(chapter.plainText, isNotEmpty);
          expect(chapter.textBlocks, isNotEmpty);
          for (final block in chapter.blocks) {
            if (block.kind == DocumentBlockKind.text) {
              expect(block.start, greaterThanOrEqualTo(0));
              expect(block.end, greaterThanOrEqualTo(block.start));
              expect(block.end, lessThanOrEqualTo(chapter.plainText.length));
              expect(
                chapter.plainText.substring(block.start, block.end),
                block.text,
              );
              expect(block.paragraphIndex, lessThan(chapter.blocks.length));
            } else {
              expect(block.imageBytes, isNotNull);
              expect(block.imageBytes, isNotEmpty);
            }
          }
        }
        await source.dispose();
      }
    },
  );

  test(
    'every source rejects chapter reads after dispose with a readable error',
    () async {
      final paths = <(BookFormat, String)>[
        (BookFormat.epub, '../samples/纸页测试书_EPUB3.epub'),
        (BookFormat.pdf, '../samples/纸页测试文档.pdf'),
        (BookFormat.txt, '../samples/纸页上的星光.txt'),
      ];
      for (final (format, path) in paths) {
        final source = await DocumentLoader.openBook(
          _book(format: format, path: path),
        );
        await source.dispose();
        await expectLater(
          source.loadChapter(0),
          throwsA(
            isA<ReaderDocumentException>().having(
              (error) => error.message,
              'message',
              contains('已关闭'),
            ),
          ),
        );
      }
    },
  );
}
