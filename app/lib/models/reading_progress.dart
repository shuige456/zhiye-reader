import 'dart:convert';

/// A small persisted snapshot for shelf progress and "continue reading".
///
/// The long-term position lives in the `position` table. This snapshot belongs
/// to the key-value `setting` table so the shelf can show the last known value
/// without opening and parsing every book. A malformed value is treated as
/// "no saved progress" instead of breaking the shelf.
class ReadingProgress {
  const ReadingProgress({
    required this.chapterIndex,
    this.paragraphIndex = 0,
    this.charOffset = 0,
    required this.percent,
    this.updatedAt,
  });

  final int chapterIndex;
  final int paragraphIndex;
  final int charOffset;

  /// Clamped to the closed interval [0, 1] when constructed from storage.
  final double percent;
  final DateTime? updatedAt;

  static ReadingProgress? tryParse(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map<String, dynamic>) return null;
      final chapterIndex = _nonNegativeInt(decoded['chapterIndex']);
      final paragraphIndex = _nonNegativeInt(decoded['paragraphIndex'] ?? 0);
      final charOffset = _nonNegativeInt(decoded['charOffset'] ?? 0);
      final rawPercent = decoded['percent'];
      if (chapterIndex == null ||
          paragraphIndex == null ||
          charOffset == null ||
          rawPercent is! num ||
          !rawPercent.isFinite) {
        return null;
      }
      DateTime? updatedAt;
      final rawUpdatedAt = decoded['updatedAt'];
      if (rawUpdatedAt != null) {
        if (rawUpdatedAt is! String) return null;
        updatedAt = DateTime.tryParse(rawUpdatedAt);
        if (updatedAt == null) return null;
      }
      return ReadingProgress(
        chapterIndex: chapterIndex,
        paragraphIndex: paragraphIndex,
        charOffset: charOffset,
        percent: rawPercent.toDouble().clamp(0.0, 1.0),
        updatedAt: updatedAt,
      );
    } on FormatException {
      return null;
    }
  }

  String toJsonString() {
    return jsonEncode(<String, Object?>{
      'chapterIndex': chapterIndex,
      'paragraphIndex': paragraphIndex,
      'charOffset': charOffset,
      'percent': percent.clamp(0.0, 1.0),
      if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
    });
  }

  static int? _nonNegativeInt(Object? value) {
    if (value is! int || value < 0) return null;
    return value;
  }
}
