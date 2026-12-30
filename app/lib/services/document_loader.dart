import 'dart:io';

import '../data/app_database.dart';
import '../models/document.dart';
import 'epub_parser.dart';
import 'pdf_book_source.dart';
import 'txt_parser.dart';

/// Opens any supported local book behind one format-neutral contract.
///
/// Every format-specific failure is converted to a readable
/// [ReaderDocumentException]; callers never receive raw parser or filesystem
/// exceptions.
class DocumentLoader {
  const DocumentLoader._();

  static Future<DocumentSource> openBook(Book book) {
    return openFile(
      path: book.filePath,
      format: book.format,
      bookId: book.id,
      fallbackTitle: book.title,
    );
  }

  static Future<DocumentSource> openFile({
    required String path,
    required BookFormat format,
    required String bookId,
    String? fallbackTitle,
  }) async {
    try {
      if (!await File(path).exists()) {
        throw const ReaderDocumentException('找不到这本书的文件');
      }
      switch (format) {
        case BookFormat.epub:
          return await const EpubParser().openFile(
            path: path,
            bookId: bookId,
            fallbackTitle: fallbackTitle,
          );
        case BookFormat.pdf:
          return await PdfBookSource.openFile(
            path: path,
            bookId: bookId,
            fallbackTitle: fallbackTitle,
          );
        case BookFormat.txt:
          return await TxtBookSource.openFile(
            path: path,
            bookId: bookId,
            fallbackTitle: fallbackTitle,
          );
      }
    } on ReaderDocumentException {
      rethrow;
    } on FileSystemException {
      throw const ReaderDocumentException('无法读取这本书的文件，请确认文件仍在设备上');
    } on Object {
      throw const ReaderDocumentException('文件内容异常，无法打开这本书');
    }
  }
}
