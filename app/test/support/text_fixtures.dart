import 'package:reader_app/models/document.dart';

/// Paragraph marker placed at the start of every generated paragraph. It is
/// short enough to fit on one rendered line even at the largest test font.
String paragraphMarker(int chapterIndex, int paragraphIndex) =>
    'C${chapterIndex}P$paragraphIndex ';

/// Deterministic, in-memory multi-chapter source for layout and widget tests.
///
/// Each paragraph is long enough to wrap over multiple lines, so changing the
/// font size or viewport produces genuinely different pagination.
class MemoryTextSource implements DocumentSource {
  MemoryTextSource({this.chapterCount = 5, this.paragraphsPerChapter = 10}) {
    for (var chapter = 0; chapter < chapterCount; chapter++) {
      final text = <String>[
        for (var paragraph = 0; paragraph < paragraphsPerChapter; paragraph++)
          '${paragraphMarker(chapter, paragraph)}${List<String>.filled(4, '纸页安静地翻过一页，让目光慢下来。').join()}',
      ].join('\n');
      _parsed.add(
        ParsedChapter.fromPlainText(
          index: chapter,
          title: '第${chapter + 1}章',
          text: text,
        ),
      );
      _chapters.add(
        DocumentChapterInfo(
          index: chapter,
          id: 'chapter-$chapter',
          title: '第${chapter + 1}章',
          charCount: _parsed.last.plainText.length,
        ),
      );
    }
  }

  final int chapterCount;
  final int paragraphsPerChapter;
  final List<ParsedChapter> _parsed = <ParsedChapter>[];
  final List<DocumentChapterInfo> _chapters = <DocumentChapterInfo>[];
  final List<int> loadedIndexes = <int>[];
  final Set<int> failingChapters = <int>{};

  @override
  String get bookId => 'memory-text';

  @override
  String get title => '纸页测试书';

  @override
  String get author => '测试作者';

  @override
  String get formatLabel => 'TXT';

  @override
  DocumentMetadata get metadata => DocumentMetadata(
    bookId: bookId,
    title: title,
    author: author,
    formatLabel: formatLabel,
  );

  @override
  List<DocumentChapterInfo> get chapters =>
      List<DocumentChapterInfo>.unmodifiable(_chapters);

  @override
  List<TocEntry> get toc => <TocEntry>[
    for (final chapter in _chapters)
      TocEntry(title: chapter.title, chapterIndex: chapter.index),
  ];

  ParsedChapter chapterAt(int index) => _parsed[index];

  @override
  Future<ParsedChapter> loadChapter(int index) async {
    loadedIndexes.add(index);
    if (failingChapters.contains(index)) {
      throw const ReaderDocumentException('这一章暂时无法显示，请稍后重试');
    }
    return _parsed[index];
  }

  @override
  Future<void> dispose() async {}
}
