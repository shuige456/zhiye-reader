import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/app_database.dart';

/// Metadata for one user-imported font. Files stay in the app's private
/// support directory; nothing is uploaded or fetched from the network.
class LocalFontRecord {
  const LocalFontRecord({
    required this.id,
    required this.label,
    required this.family,
    required this.fileName,
    required this.addedAt,
  });

  final String id;
  final String label;
  final String family;
  final String fileName;
  final int addedAt;

  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'label': label,
    'family': family,
    'fileName': fileName,
    'addedAt': addedAt,
  };

  static LocalFontRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final label = raw['label'];
    final family = raw['family'];
    final fileName = raw['fileName'];
    final addedAt = raw['addedAt'];
    if (id is! String ||
        label is! String ||
        family is! String ||
        fileName is! String ||
        addedAt is! int) {
      return null;
    }
    if (id.isEmpty ||
        label.isEmpty ||
        !family.startsWith('reader_local_') ||
        fileName.contains('/') ||
        fileName.contains(r'\')) {
      return null;
    }
    return LocalFontRecord(
      id: id,
      label: label,
      family: family,
      fileName: fileName,
      addedAt: addedAt,
    );
  }
}

/// Registers a runtime font family with the Flutter engine.
typedef FontRegistrar = Future<void> Function(String family, Uint8List bytes);

/// Stores imported fonts as Setting JSON and registers them with [FontLoader].
class LocalFontRepository {
  LocalFontRepository(this._db, {this.directory, this.registrar, this.clock});

  static const String storageKey = 'reader.local_fonts';
  static const int maxFontBytes = 32 * 1024 * 1024;
  static const Set<String> allowedExtensions = <String>{'.ttf', '.otf'};

  final AppDatabase _db;
  final Directory? directory;
  final FontRegistrar? registrar;
  final DateTime Function()? clock;

  Future<Directory> _fontDirectory() async {
    final existing = directory;
    if (existing != null) {
      await existing.create(recursive: true);
      return existing;
    }
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'fonts'));
    await dir.create(recursive: true);
    return dir;
  }

  Future<List<LocalFontRecord>> list() async {
    final row = await (_db.select(
      _db.settings,
    )..where((table) => table.key.equals(storageKey))).getSingleOrNull();
    if (row == null) return const <LocalFontRecord>[];
    final Object? decoded;
    try {
      decoded = jsonDecode(row.valueJson);
    } on FormatException {
      return const <LocalFontRecord>[];
    }
    if (decoded is! List) return const <LocalFontRecord>[];
    final records = decoded
        .map(LocalFontRecord.fromJson)
        .whereType<LocalFontRecord>()
        .toList();
    records.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    return records;
  }

  Future<void> _save(List<LocalFontRecord> records) async {
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: storageKey,
            valueJson: jsonEncode(
              records.map((record) => record.toJson()).toList(growable: false),
            ),
          ),
        );
  }

  Future<void> restoreAll() async {
    final dir = await _fontDirectory();
    for (final record in await list()) {
      final file = File(p.join(dir.path, record.fileName));
      if (!await file.exists()) continue;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty || bytes.length > maxFontBytes) continue;
      await _register(record.family, bytes);
    }
  }

  Future<void> _register(String family, Uint8List bytes) async {
    final registrar = this.registrar;
    if (registrar != null) {
      await registrar(family, bytes);
      return;
    }
    final loader = FontLoader(family);
    loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  /// Copies a chosen `.ttf` / `.otf` into the private font directory,
  /// registers it immediately, and persists its metadata. Throws
  /// [LocalFontException] with a user-safe Chinese message on invalid input.
  Future<LocalFontRecord> importFont({
    required String sourcePath,
    String? displayName,
  }) async {
    final extension = p.extension(sourcePath).toLowerCase();
    if (!allowedExtensions.contains(extension)) {
      throw const LocalFontException('仅支持 TTF 或 OTF 字体文件');
    }
    final source = File(sourcePath);
    final Uint8List bytes;
    try {
      bytes = await source.readAsBytes();
    } on FileSystemException {
      throw const LocalFontException('无法读取字体文件');
    }
    if (bytes.length < 1024) {
      throw const LocalFontException('字体文件内容不完整');
    }
    if (bytes.length > maxFontBytes) {
      throw const LocalFontException('字体文件过大（上限 32 MB）');
    }
    // sfnt signature: \x00\x01\x00\x00 (TTF), OTTO (OTF), or true/apple.
    final isSfnt =
        (bytes[0] == 0x00 &&
            bytes[1] == 0x01 &&
            bytes[2] == 0x00 &&
            bytes[3] == 0x00) ||
        (bytes[0] == 0x4F &&
            bytes[1] == 0x54 &&
            bytes[2] == 0x54 &&
            bytes[3] == 0x4F) ||
        (bytes[0] == 0x74 &&
            bytes[1] == 0x72 &&
            bytes[2] == 0x75 &&
            bytes[3] == 0x65);
    if (!isSfnt) {
      throw const LocalFontException('这不是有效的 TTF/OTF 字体文件');
    }

    final digest = sha1.convert(bytes).toString();
    final id = 'lf_${digest.substring(0, 12)}';
    final family = 'reader_local_$id';
    final dir = await _fontDirectory();
    final fileName = '$id$extension';
    final target = File(p.join(dir.path, fileName));
    if (!await target.exists()) {
      await target.writeAsBytes(bytes, flush: true);
    }
    try {
      await _register(family, bytes);
    } on Object {
      throw const LocalFontException('字体无法加载，可能已损坏或不受支持');
    }

    final stem = p.basenameWithoutExtension(sourcePath).trim();
    var label = (displayName ?? stem).trim();
    if (label.isEmpty) label = '本地字体';
    if (label.length > 24) label = label.substring(0, 24);

    final existing = await list();
    final record = LocalFontRecord(
      id: id,
      label: label,
      family: family,
      fileName: fileName,
      addedAt: (clock?.call() ?? DateTime.now()).millisecondsSinceEpoch,
    );
    final next = <LocalFontRecord>[
      record,
      ...existing.where((item) => item.id != id),
    ];
    await _save(next);
    return record;
  }
}

class LocalFontException implements Exception {
  const LocalFontException(this.message);
  final String message;
  @override
  String toString() => message;
}
