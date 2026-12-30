import 'package:material_ui/material_ui.dart';

import '../models/document.dart';
import '../theme/reader_palette.dart';

/// Opens the chapter drawer and resolves to the chosen table-of-contents
/// entry, or null when the reader dismisses it without choosing a chapter.
Future<TocEntry?> showReaderTocSheet(
  BuildContext context, {
  required String bookTitle,
  required List<TocEntry> entries,
  required int? activeIndex,
  required ReaderPalette palette,
  required String emptyTitle,
  required String emptyDetail,
}) {
  return showModalBottomSheet<TocEntry>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (sheetContext) {
      return FractionallySizedBox(
        heightFactor: 0.68,
        child: ReaderTocSheet(
          bookTitle: bookTitle,
          entries: entries,
          activeIndex: activeIndex,
          palette: palette,
          emptyTitle: emptyTitle,
          emptyDetail: emptyDetail,
        ),
      );
    },
  );
}

/// Read-only chapter list shown from the bottom of the reader. The active
/// chapter is marked both visually and for accessibility; tapping a row only
/// returns the entry, leaving the actual jump to the reader controller.
class ReaderTocSheet extends StatelessWidget {
  const ReaderTocSheet({
    super.key,
    required this.bookTitle,
    required this.entries,
    required this.activeIndex,
    required this.palette,
    required this.emptyTitle,
    required this.emptyDetail,
  });

  final String bookTitle;
  final List<TocEntry> entries;
  final int? activeIndex;
  final ReaderPalette palette;
  final String emptyTitle;
  final String emptyDetail;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('reader-toc-sheet'),
      color: palette.surface,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 10),
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: palette.divider,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  '目录',
                  key: const ValueKey('reader-toc-heading'),
                  style: TextStyle(
                    color: palette.ink,
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    bookTitle,
                    key: const ValueKey('reader-toc-book-title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.mutedInk, fontSize: 13),
                  ),
                ),
                if (entries.isNotEmpty)
                  Text(
                    '${entries.length} 章',
                    style: TextStyle(color: palette.mutedInk, fontSize: 12),
                  ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: palette.divider),
          Expanded(
            child: entries.isEmpty
                ? _EmptyToc(
                    palette: palette,
                    title: emptyTitle,
                    detail: emptyDetail,
                  )
                : ListView.builder(
                    key: const ValueKey('reader-toc-list'),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final selected = index == activeIndex;
                      return _TocRow(
                        key: ValueKey('reader-toc-entry-$index'),
                        entry: entry,
                        selected: selected,
                        palette: palette,
                        onTap: () => Navigator.of(context).pop(entry),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: SizedBox(
              height: 8,
              child: ColoredBox(color: palette.surface),
            ),
          ),
        ],
      ),
    );
  }
}

class _TocRow extends StatelessWidget {
  const _TocRow({
    super.key,
    required this.entry,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final TocEntry entry;
  final bool selected;
  final ReaderPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final indent = entry.depth.clamp(0, 7) * 16.0;
    return Semantics(
      selected: selected,
      button: true,
      label: selected ? '${entry.title}，当前章节' : entry.title,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        child: Material(
          color: selected
              ? palette.accent.withValues(alpha: 0.13)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: EdgeInsets.fromLTRB(12 + indent, 8, 12, 8),
                child: Row(
                  children: [
                    if (selected)
                      Container(
                        key: const ValueKey('reader-toc-active-marker'),
                        width: 3,
                        height: 18,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          color: palette.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? palette.accent : palette.ink,
                          fontSize: 15,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                          height: 1.35,
                        ),
                      ),
                    ),
                    if (selected)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          '当前',
                          style: TextStyle(
                            color: palette.accent,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyToc extends StatelessWidget {
  const _EmptyToc({
    required this.palette,
    required this.title,
    required this.detail,
  });

  final ReaderPalette palette;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const ValueKey('reader-toc-empty'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.menu_book_rounded, size: 32, color: palette.mutedInk),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.ink,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              detail,
              key: const ValueKey('reader-toc-empty-detail'),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: palette.mutedInk,
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
