import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

enum BookFormat { epub, pdf, txt }

enum HighlightStyle { highlight, underline }

@DataClassName('Book')
class Books extends Table {
  @override
  String get tableName => 'book';

  TextColumn get id => text().withLength(min: 1, max: 64)();
  TextColumn get title => text().withLength(min: 1, max: 512)();
  TextColumn get author => text().nullable()();
  TextColumn get format => textEnum<BookFormat>()();
  TextColumn get filePath => text().withLength(min: 1, max: 2048)();
  TextColumn get fileHash => text().withLength(min: 1, max: 128).unique()();
  IntColumn get fileSize => integer()();
  TextColumn get coverPath => text().withLength(min: 1, max: 2048).nullable()();
  DateTimeColumn get addedAt => dateTime()();
  DateTimeColumn get lastOpenedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => const [
    'CHECK (length(id) BETWEEN 1 AND 64)',
    'CHECK (length(title) BETWEEN 1 AND 512)',
    'CHECK (length(file_path) BETWEEN 1 AND 2048)',
    'CHECK (length(file_hash) BETWEEN 1 AND 128)',
    'CHECK (cover_path IS NULL OR length(cover_path) BETWEEN 1 AND 2048)',
    "CHECK (format IN ('epub', 'pdf', 'txt'))",
    'CHECK (file_size >= 0)',
  ];
}

@DataClassName('Chapter')
class Chapters extends Table {
  @override
  String get tableName => 'chapter';

  TextColumn get id => text().withLength(min: 1, max: 64)();
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  IntColumn get chapterIndex => integer()();
  TextColumn get title => text().withLength(min: 1, max: 512)();
  TextColumn get content => text()();
  IntColumn get charCount => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {bookId, chapterIndex},
  ];

  @override
  List<String> get customConstraints => const [
    'CHECK (length(id) BETWEEN 1 AND 64)',
    'CHECK (length(title) BETWEEN 1 AND 512)',
    'CHECK (chapter_index >= 0)',
    'CHECK (char_count >= 0)',
  ];
}

@DataClassName('Position')
class Positions extends Table {
  @override
  String get tableName => 'position';

  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get chapterId =>
      text().references(Chapters, #id, onDelete: KeyAction.cascade)();
  IntColumn get paragraphIndex => integer()();
  IntColumn get charOffset => integer()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {bookId};

  @override
  List<String> get customConstraints => const [
    'CHECK (paragraph_index >= 0)',
    'CHECK (char_offset >= 0)',
  ];
}

@DataClassName('Bookmark')
class Bookmarks extends Table {
  @override
  String get tableName => 'bookmark';

  TextColumn get id => text().withLength(min: 1, max: 64)();
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get chapterId =>
      text().references(Chapters, #id, onDelete: KeyAction.cascade)();
  IntColumn get paragraphIndex => integer()();
  IntColumn get charOffset => integer()();
  TextColumn get excerpt => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
    {bookId, chapterId, paragraphIndex, charOffset},
  ];

  @override
  List<String> get customConstraints => const [
    'CHECK (length(id) BETWEEN 1 AND 64)',
    'CHECK (paragraph_index >= 0)',
    'CHECK (char_offset >= 0)',
  ];
}

@DataClassName('Highlight')
class Highlights extends Table {
  @override
  String get tableName => 'highlight';

  TextColumn get id => text().withLength(min: 1, max: 64)();
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get chapterId =>
      text().references(Chapters, #id, onDelete: KeyAction.cascade)();
  IntColumn get startParagraph => integer()();
  IntColumn get startOffset => integer()();
  IntColumn get endParagraph => integer()();
  IntColumn get endOffset => integer()();
  TextColumn get excerpt => text()();
  TextColumn get style => textEnum<HighlightStyle>()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => const [
    'CHECK (length(id) BETWEEN 1 AND 64)',
    'CHECK (start_paragraph >= 0)',
    'CHECK (start_offset >= 0)',
    'CHECK (end_paragraph >= 0)',
    'CHECK (end_offset >= 0)',
    "CHECK (style IN ('highlight', 'underline'))",
    'CHECK (end_paragraph > start_paragraph OR '
        '(end_paragraph = start_paragraph AND end_offset >= start_offset))',
  ];
}

@DataClassName('Setting')
class Settings extends Table {
  @override
  String get tableName => 'setting';

  TextColumn get key => text().withLength(min: 1, max: 128)();
  TextColumn get valueJson => text().withLength(min: 1, max: 65535)();

  @override
  Set<Column> get primaryKey => {key};

  @override
  List<String> get customConstraints => const [
    'CHECK (length("key") BETWEEN 1 AND 128)',
    'CHECK (length(value_json) BETWEEN 1 AND 65535)',
  ];
}

@DriftDatabase(
  tables: [Books, Chapters, Positions, Bookmarks, Highlights, Settings],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(driftDatabase(name: 'reader'));

  AppDatabase.forTesting(super.executor);

  static final AppDatabase instance = AppDatabase();

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );

  /// Opens the app database and runs pending migrations without touching UI.
  Future<void> ensureReady() async {
    await customSelect('SELECT 1').get();
  }
}
