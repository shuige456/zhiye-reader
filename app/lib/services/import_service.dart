import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/app_database.dart';
import '../data/library_repository.dart';

class PickedBook {
  const PickedBook({required this.path, required this.name});

  final String path;
  final String name;
}

class ImportFailure {
  const ImportFailure(this.name, this.reason);

  final String name;
  final String reason;
}

class ImportBatchResult {
  const ImportBatchResult({
    required this.imported,
    required this.duplicates,
    required this.failures,
  });

  final List<Book> imported;
  final List<Book> duplicates;
  final List<ImportFailure> failures;
}

/// Imports user-selected local files into app-private storage.
///
/// The original picker file is never modified or deleted. A selected file is
/// copied under its SHA-256 content hash; the same content is not copied or
/// inserted twice.
class ImportService {
  ImportService({
    required AppDatabase database,
    LibraryRepository? repository,
    Future<Directory> Function()? documentsDirectory,
    Future<List<PickedBook>> Function()? pickBooks,
  }) : _repository = repository ?? LibraryRepository(database),
       _documentsDirectory =
           documentsDirectory ?? getApplicationDocumentsDirectory,
       _pickBooks = pickBooks ?? _pickFromDevice;

  final LibraryRepository _repository;
  final Future<Directory> Function() _documentsDirectory;
  final Future<List<PickedBook>> Function() _pickBooks;

  static const supportedExtensions = <String>['epub', 'pdf', 'txt'];

  static Future<List<PickedBook>> _pickFromDevice() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: supportedExtensions,
    );
    return files
        .map((file) => PickedBook(path: file.path ?? '', name: file.name))
        .toList(growable: false);
  }

  /// Returns `null` when the user cancels the picker.
  Future<ImportBatchResult?> pickAndImport() async {
    final picked = await _pickBooks();
    if (picked.isEmpty) return null;
    return importPicked(picked);
  }

  Future<ImportBatchResult> importPicked(List<PickedBook> picked) async {
    final imported = <Book>[];
    final duplicates = <Book>[];
    final failures = <ImportFailure>[];

    for (final item in picked) {
      try {
        final outcome = await _importOne(item);
        if (outcome.wasDuplicate) {
          duplicates.add(outcome.book);
        } else {
          imported.add(outcome.book);
        }
      } catch (error) {
        failures.add(ImportFailure(item.name, _friendlyReason(error)));
      }
    }
    return ImportBatchResult(
      imported: imported,
      duplicates: duplicates,
      failures: failures,
    );
  }

  Future<_ImportOutcome> _importOne(PickedBook item) async {
    final source = File(item.path);
    if (item.path.isEmpty || !await source.exists()) {
      throw const FormatException('无法读取文件');
    }
    final extension = p
        .extension(item.name)
        .toLowerCase()
        .replaceFirst('.', '');
    if (!supportedExtensions.contains(extension)) {
      throw const FormatException('仅支持 EPUB、PDF、TXT');
    }
    final format = BookFormat.values.byName(extension);
    final bytes = await source.openRead().transform(sha256).first;
    final hash = bytes.toString();

    final existing = await _repository.findBookByHash(hash);
    if (existing != null) return _ImportOutcome(existing, wasDuplicate: true);

    final documents = await _documentsDirectory();
    final folder = Directory(p.join(documents.path, 'books'));
    await folder.create(recursive: true);
    final destination = File(p.join(folder.path, '$hash.$extension'));
    var created = false;
    try {
      if (!await destination.exists()) {
        final partial = File('${destination.path}.part');
        if (await partial.exists()) await partial.delete();
        await source.copy(partial.path);
        await partial.rename(destination.path);
        created = true;
      }
      final length = await destination.length();
      final rawTitle = p.basenameWithoutExtension(item.name).trim();
      final title = rawTitle.isEmpty ? '未命名' : rawTitle;
      final entry = BooksCompanion.insert(
        id: hash,
        title: title.length > 512 ? title.substring(0, 512) : title,
        format: format,
        filePath: destination.path,
        fileHash: hash,
        fileSize: length,
        addedAt: DateTime.now().toUtc(),
      );
      try {
        final book = await _repository.addImportedBook(entry);
        return _ImportOutcome(book, wasDuplicate: false);
      } catch (_) {
        // A concurrent import may have won the unique-hash race.
        final raced = await _repository.findBookByHash(hash);
        if (raced != null) return _ImportOutcome(raced, wasDuplicate: true);
        rethrow;
      }
    } catch (_) {
      if (created && await destination.exists()) await destination.delete();
      rethrow;
    }
  }

  static String _friendlyReason(Object error) {
    if (error is FormatException) return error.message;
    if (error is FileSystemException) return '文件读写失败';
    return '导入失败';
  }
}

class _ImportOutcome {
  const _ImportOutcome(this.book, {required this.wasDuplicate});

  final Book book;
  final bool wasDuplicate;
}
