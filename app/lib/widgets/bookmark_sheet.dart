import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../data/bookmark_repository.dart';
import '../theme/reader_palette.dart';

/// Opens the bookmark list of one book as a bottom sheet painted with the
/// reader's current [palette].
///
/// This is a convenience wrapper around [BookmarkListPane] for callers that
/// want a dedicated bookmark-only sheet. Resolves to the [BookmarkEntry] the
/// reader tapped so the caller can jump back to it, or null when the sheet is
/// closed without choosing one. Swiping a row from right to left deletes it
/// immediately through [BookmarkRepository.remove].
Future<BookmarkEntry?> showBookmarkListSheet(
  BuildContext context, {
  required String bookId,
  required BookmarkRepository repository,
  required ReaderPalette palette,
}) {
  return showModalBottomSheet<BookmarkEntry>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    elevation: 0,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (sheetContext) {
      final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.72;
      final navigator = Navigator.of(sheetContext);
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Material(
          key: const ValueKey('bookmark-sheet'),
          color: palette.surface,
          clipBehavior: Clip.antiAlias,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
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
                Flexible(
                  child: BookmarkListPane(
                    bookId: bookId,
                    repository: repository,
                    palette: palette,
                    showHeader: true,
                    onClose: () => navigator.pop(),
                    onSelected: (entry) => navigator.pop(entry),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Embeddable bookmark list content for the reader's tabbed bottom drawer
/// (directory / bookmarks) or any other host surface.
///
/// The pane owns loading, retry and swipe-to-delete, but no sheet chrome: the
/// host supplies the rounded surface, grabber and tabs (see
/// [showBookmarkListSheet] for a ready-made single-purpose sheet). Tapping a
/// row calls [onSelected] with the [BookmarkEntry]; the host decides how to
/// close its drawer and jump to the saved position. Swiping a row from right
/// to left deletes it immediately through [repository] and refreshes the list.
///
/// With [showHeader] (the default) the pane renders the "书签" heading, the
/// entry count and — when [onClose] is provided — a close button. Pass
/// `showHeader: false` when the host already shows its own tab labels, and give
/// the pane a bounded height (for example inside [Expanded] or [Flexible]).
///
/// Keep [active] true while the pane is the visible tab. When a host keeps
/// both tabs mounted (for example an [IndexedStack]) it should pass the
/// current tab state as [active]; switching back to true reloads the list from
/// [repository], so bookmarks added while another tab was visible appear.
class BookmarkListPane extends StatefulWidget {
  const BookmarkListPane({
    super.key,
    required this.bookId,
    required this.repository,
    required this.palette,
    required this.onSelected,
    this.onClose,
    this.showHeader = true,
    this.active = true,
  });

  final String bookId;
  final BookmarkRepository repository;
  final ReaderPalette palette;

  /// Called with the tapped bookmark; the pane stays open, the host closes its
  /// drawer (or switches views) and jumps to the entry.
  final ValueChanged<BookmarkEntry> onSelected;

  /// When not null and [showHeader] is true, a close button is shown in the
  /// header and invokes this callback.
  final VoidCallback? onClose;

  /// Whether the pane paints its own "书签" heading and count.
  final bool showHeader;

  /// Whether this pane is the currently visible content. Flipping from false
  /// to true reloads the list; the pane does not watch the repository.
  final bool active;

  @override
  State<BookmarkListPane> createState() => _BookmarkListPaneState();
}

class _BookmarkListPaneState extends State<BookmarkListPane> {
  List<BookmarkEntry>? _entries;
  Object? _loadError;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant BookmarkListPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final targetChanged =
        widget.bookId != oldWidget.bookId ||
        widget.repository != oldWidget.repository;
    if (targetChanged) {
      _entries = null;
      _loadError = null;
      // Bumping the token drops any in-flight load for the previous book.
      _loadToken++;
      if (widget.active) unawaited(_load());
    } else if (widget.active && !oldWidget.active) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    try {
      final entries = await widget.repository.listForBook(widget.bookId);
      if (!mounted || token != _loadToken) return;
      setState(() {
        _entries = List<BookmarkEntry>.unmodifiable(entries);
        _loadError = null;
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      if (_entries == null) {
        setState(() => _loadError = error);
      } else {
        _showMessage('书签刷新失败，请重试');
      }
    }
  }

  /// Drops the row from the local list as soon as the swipe finishes so the
  /// dismissed [Dismissible] leaves the tree before the next build, then
  /// persists the deletion and reloads the list from the database.
  Future<void> _delete(BookmarkEntry entry) async {
    final id = entry.bookmark.id;
    setState(() {
      _entries = (_entries ?? const <BookmarkEntry>[])
          .where((candidate) => candidate.bookmark.id != id)
          .toList(growable: false);
      _loadError = null;
    });
    try {
      await widget.repository.remove(id);
    } catch (_) {
      if (mounted) _showMessage('删除失败，请重试');
    }
    if (!mounted) return;
    await _load();
  }

  void _retry() {
    setState(() => _loadError = null);
    unawaited(_load());
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final entries = _entries;

    final Widget body;
    if (_loadError != null) {
      body = _BookmarkLoadError(palette: palette, onRetry: _retry);
    } else if (entries == null) {
      body = _BookmarkLoading(palette: palette);
    } else if (entries.isEmpty) {
      body = _BookmarkEmpty(palette: palette);
    } else {
      body = ListView.separated(
        key: const ValueKey('bookmark-list'),
        primary: false,
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 8),
        itemCount: entries.length,
        separatorBuilder: (context, index) => Divider(
          height: 1,
          thickness: 1,
          indent: 24,
          endIndent: 24,
          color: palette.divider,
        ),
        itemBuilder: (context, index) {
          final entry = entries[index];
          return Dismissible(
            key: ValueKey('bookmark-tile-${entry.bookmark.id}'),
            direction: DismissDirection.endToStart,
            background: _BookmarkDeleteBackground(palette: palette),
            onDismissed: (_) => unawaited(_delete(entry)),
            child: _BookmarkTile(
              entry: entry,
              palette: palette,
              onTap: () => widget.onSelected(entry),
            ),
          );
        },
      );
    }

    final header = widget.showHeader
        ? Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '书签',
                        key: const ValueKey('bookmark-sheet-title'),
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (entries != null && entries.isNotEmpty) ...[
                        const SizedBox(width: 10),
                        Text(
                          '${entries.length} 条',
                          key: const ValueKey('bookmark-count'),
                          style: TextStyle(
                            color: palette.mutedInk,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (widget.onClose != null)
                  IconButton(
                    key: const ValueKey('bookmark-sheet-close'),
                    tooltip: '关闭',
                    onPressed: widget.onClose,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    icon: Icon(
                      Icons.close_rounded,
                      color: palette.mutedInk,
                      size: 22,
                    ),
                  )
                else
                  const SizedBox(height: 48),
              ],
            ),
          )
        : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) ...[
          header,
          Divider(height: 1, thickness: 1, color: palette.divider),
        ],
        Flexible(child: body),
      ],
    );
  }
}

class _BookmarkTile extends StatelessWidget {
  const _BookmarkTile({
    required this.entry,
    required this.palette,
    required this.onTap,
  });

  final BookmarkEntry entry;
  final ReaderPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bookmark = entry.bookmark;
    final excerpt = bookmark.excerpt.replaceAll(RegExp(r'\s+'), ' ').trim();
    final displayExcerpt = excerpt.isEmpty
        ? '第 ${bookmark.paragraphIndex + 1} 段'
        : excerpt;
    return Material(
      color: palette.surface,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 14, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.chapterTitle,
                        key: ValueKey('bookmark-chapter-${bookmark.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        displayExcerpt,
                        key: ValueKey('bookmark-excerpt-${bookmark.id}'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.ink.withValues(alpha: 0.82),
                          fontSize: 14,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _formatTimestamp(bookmark.createdAt),
                        key: ValueKey('bookmark-time-${bookmark.id}'),
                        style: TextStyle(
                          color: palette.mutedInk,
                          fontSize: 12,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: palette.mutedInk,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BookmarkDeleteBackground extends StatelessWidget {
  const _BookmarkDeleteBackground({required this.palette});

  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: palette.accent,
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.delete_outline_rounded,
                color: palette.surface,
                size: 20,
              ),
              const SizedBox(width: 6),
              Text(
                '删除',
                style: TextStyle(
                  color: palette.surface,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BookmarkLoading extends StatelessWidget {
  const _BookmarkLoading({required this.palette});

  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('bookmark-loading'),
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: palette.accent,
          ),
        ),
      ),
    );
  }
}

class _BookmarkLoadError extends StatelessWidget {
  const _BookmarkLoadError({required this.palette, required this.onRetry});

  final ReaderPalette palette;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('bookmark-error'),
      padding: const EdgeInsets.fromLTRB(36, 32, 36, 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline_rounded, size: 32, color: palette.mutedInk),
          const SizedBox(height: 10),
          Text(
            '书签加载失败',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.ink,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          TextButton(
            key: const ValueKey('bookmark-retry'),
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: palette.accent,
              minimumSize: const Size(64, 48),
            ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

class _BookmarkEmpty extends StatelessWidget {
  const _BookmarkEmpty({required this.palette});

  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      key: const ValueKey('bookmark-empty'),
      padding: const EdgeInsets.fromLTRB(36, 40, 36, 48),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.bookmark_border_rounded,
            size: 34,
            color: palette.mutedInk,
          ),
          const SizedBox(height: 12),
          Text(
            '还没有书签',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.ink,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '阅读时添加书签，之后可在这里点它跳回原文。',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.mutedInk,
              fontSize: 13,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

String _formatTimestamp(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
