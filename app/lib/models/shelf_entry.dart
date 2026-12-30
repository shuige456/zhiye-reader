import '../data/app_database.dart';
import 'reading_progress.dart';

/// One row on the shelf: the stored book plus the last known reading snapshot.
class ShelfEntry {
  const ShelfEntry({required this.book, this.progress});

  final Book book;
  final ReadingProgress? progress;

  /// The effective time used for ordering and the "last read" label.
  DateTime? get lastReadAt => book.lastOpenedAt ?? progress?.updatedAt;

  bool get hasBeenRead => lastReadAt != null;

  double get percent => progress?.percent ?? 0;

  int get progressPercent => (percent.clamp(0.0, 1.0) * 100).round();
}

/// Shelves sort by their effective read time, newest first. Never-opened books
/// stay reachable below them in the order they entered the library.
int compareShelfEntries(ShelfEntry a, ShelfEntry b) {
  final aReadAt = a.lastReadAt;
  final bReadAt = b.lastReadAt;
  if (aReadAt != null && bReadAt != null) {
    final byReadAt = bReadAt.compareTo(aReadAt);
    if (byReadAt != 0) return byReadAt;
  } else if (aReadAt != null) {
    return -1;
  } else if (bReadAt != null) {
    return 1;
  }
  final byAddedAt = b.book.addedAt.compareTo(a.book.addedAt);
  if (byAddedAt != 0) return byAddedAt;
  return a.book.id.compareTo(b.book.id);
}

String shelfAuthorLabel(Book book) {
  final author = book.author?.trim();
  return (author == null || author.isEmpty) ? '作者未知' : author;
}

/// A compact, local-time "last read" label without adding an i18n dependency.
String formatShelfLastRead(DateTime? readAt, {required DateTime now}) {
  if (readAt == null) return '尚未阅读';
  final local = readAt.toLocal();
  final current = now.toLocal();
  final day = DateTime(local.year, local.month, local.day);
  final today = DateTime(current.year, current.month, current.day);
  final dayDiff = today.difference(day).inDays;
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  if (dayDiff == 0) return '今天 $hour:$minute';
  if (dayDiff == 1) return '昨天 $hour:$minute';
  if (local.year == current.year) {
    return '${local.month}月${local.day}日 $hour:$minute';
  }
  return '${local.year}年${local.month}月${local.day}日 $hour:$minute';
}
