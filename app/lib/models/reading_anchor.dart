import 'reading_progress.dart';

/// The durable position inside a text book.
///
/// [paragraphIndex] and [charOffset] are deliberately paragraph-local: they
/// stay meaningful when the viewport, font size, line height, or page width
/// changes. Page numbers are only derived UI state and are never stored here.
class ReadingAnchor {
  const ReadingAnchor({
    required this.chapterIndex,
    this.paragraphIndex = 0,
    this.charOffset = 0,
  });

  static const ReadingAnchor start = ReadingAnchor(chapterIndex: 0);

  final int chapterIndex;
  final int paragraphIndex;
  final int charOffset;

  factory ReadingAnchor.fromProgress(ReadingProgress progress) {
    return ReadingAnchor(
      chapterIndex: progress.chapterIndex,
      paragraphIndex: progress.paragraphIndex,
      charOffset: progress.charOffset,
    );
  }

  ReadingAnchor copyWith({
    int? chapterIndex,
    int? paragraphIndex,
    int? charOffset,
  }) {
    return ReadingAnchor(
      chapterIndex: chapterIndex ?? this.chapterIndex,
      paragraphIndex: paragraphIndex ?? this.paragraphIndex,
      charOffset: charOffset ?? this.charOffset,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ReadingAnchor &&
        other.chapterIndex == chapterIndex &&
        other.paragraphIndex == paragraphIndex &&
        other.charOffset == charOffset;
  }

  @override
  int get hashCode => Object.hash(chapterIndex, paragraphIndex, charOffset);

  @override
  String toString() =>
      'ReadingAnchor(chapter=$chapterIndex, paragraph=$paragraphIndex, '
      'offset=$charOffset)';
}
