import 'package:material_ui/material_ui.dart';

import '../data/app_database.dart';
import '../data/library_repository.dart';
import '../models/reader_appearance.dart';
import '../models/shelf_entry.dart';
import '../reading/reader_appearance_scope.dart';
import '../reading/reader_settings_store.dart';
import '../routes/app_routes.dart';
import '../services/import_service.dart';
import '../services/system_platform_service.dart';
import '../theme/app_theme.dart';
import '../theme/reader_palette.dart';
import 'reader_page.dart';

class ShelfPage extends StatefulWidget {
  const ShelfPage({super.key, this.database, this.importService});

  final AppDatabase? database;
  final ImportService? importService;

  @override
  State<ShelfPage> createState() => _ShelfPageState();
}

class _ShelfPageState extends State<ShelfPage> {
  late final LibraryRepository _repository;
  late final ImportService _imports;
  late final Stream<List<ShelfEntry>> _entries;
  bool _isImporting = false;

  @override
  void initState() {
    super.initState();
    final database = widget.database ?? AppDatabase.instance;
    _repository = LibraryRepository(database);
    _entries = _repository.watchShelfEntries();
    _imports =
        widget.importService ??
        ImportService(database: database, repository: _repository);
  }

  ReaderPalette _paletteOf(BuildContext context) {
    final scope = ReaderAppearanceScope.maybeOf(context);
    return ReaderPalettes.resolve(
      scope?.appearance ?? const ReaderAppearance(),
      platformBrightness: MediaQuery.platformBrightnessOf(context),
      systemAccentColor: scope?.systemAccentColor,
    );
  }

  Future<void> _handleImport() async {
    if (_isImporting) return;
    setState(() => _isImporting = true);
    try {
      final result = await _imports.pickAndImport();
      if (!mounted || result == null) return;
      final parts = <String>[];
      if (result.imported.isNotEmpty) {
        parts.add('已导入 ${result.imported.length} 本');
      }
      if (result.duplicates.isNotEmpty) {
        parts.add('跳过重复 ${result.duplicates.length} 本');
      }
      if (result.failures.isNotEmpty) {
        final names = result.failures
            .take(2)
            .map((f) => '${f.name}（${f.reason}）')
            .join('、');
        parts.add(
          '${result.failures.length} 个未导入：$names'
          '${result.failures.length > 2 ? ' 等' : ''}',
        );
      }
      _showMessage(parts.isEmpty ? '没有可导入的文件' : parts.join('，'));
    } catch (_) {
      if (mounted) _showMessage('无法打开文件选择器，请重试');
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<void> _openZLibrary() async {
    final opened = await SystemPlatformService.openZLibrary();
    if (!mounted) return;
    if (!opened) _showMessage('未能打开浏览器，请稍后再试');
  }

  Future<void> _openEntry(ShelfEntry entry) async {
    try {
      await _repository.touchLastOpened(entry.book.id, DateTime.now().toUtc());
    } on Object {
      if (mounted) _showMessage('无法打开这本书，请重试');
      return;
    }
    if (!mounted) return;
    var appearance = const ReaderAppearance();
    try {
      appearance = await ReaderSettingsStore(_repository.db).loadAppearance();
    } on Object {
      // Missing or unreadable settings must never block opening a book; the
      // built-in appearance is the fallback.
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderPage(
          book: entry.book,
          initialPage: entry.progress?.chapterIndex ?? 0,
          initialParagraphIndex: entry.progress?.paragraphIndex ?? 0,
          initialCharOffset: entry.progress?.charOffset ?? 0,
          appearance: appearance,
          repository: _repository,
        ),
      ),
    );
  }

  Future<void> _confirmRemove(ShelfEntry entry) async {
    final book = entry.book;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          key: const ValueKey('remove-book-dialog'),
          title: const Text('从书架移除？'),
          content: Text(
            '只会移除《${book.title}》，不会删除原文件。'
            '这本书的书签、高亮和阅读进度会一并清理。',
          ),
          actions: [
            TextButton(
              key: const ValueKey('remove-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              key: const ValueKey('remove-confirm'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('移除'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    try {
      await _repository.removeFromShelf(book.id);
      if (mounted) _showMessage('已从书架移除，原文件仍然保留');
    } on Object {
      if (mounted) _showMessage('移除失败，请重试');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  ShelfEntry? _continueEntry(List<ShelfEntry> entries) {
    for (final entry in entries) {
      if (entry.hasBeenRead) return entry;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final palette = _paletteOf(context);
    return Theme(
      data: ReaderTheme.forPalette(palette),
      child: Scaffold(
        key: const ValueKey('shelf-page'),
        backgroundColor: palette.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 10),
            child: StreamBuilder<List<ShelfEntry>>(
              stream: _entries,
              builder: _buildShelf,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildShelf(
    BuildContext context,
    AsyncSnapshot<List<ShelfEntry>> snapshot,
  ) {
    final palette = _paletteOf(context);
    if (snapshot.hasError) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ShelfHeader(palette: palette),
          Expanded(
            child: Center(
              child: Text(
                '书架暂时无法读取',
                style: TextStyle(
                  fontSize: 14,
                  letterSpacing: 0.2,
                  color: palette.mutedInk,
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (!snapshot.hasData) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ShelfHeader(palette: palette),
          Expanded(
            child: Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: palette.accent,
                ),
              ),
            ),
          ),
        ],
      );
    }

    final entries = snapshot.data!;
    if (entries.isEmpty) {
      // 首次进入/空书架保持安静：只有一句提示与一个主要导入动作；
      // 设置入口在空态不出现，不放推荐、引导弹窗或评分请求。
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ShelfHeader(palette: palette),
          Expanded(
            child: _EmptyShelf(
              palette: palette,
              isImporting: _isImporting,
              onImport: _isImporting ? null : _handleImport,
              onZLibrary: _openZLibrary,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ShelfHeader(palette: palette, count: entries.length),
        const SizedBox(height: 6),
        Expanded(
          child: _ShelfContent(
            palette: palette,
            entries: entries,
            continueEntry: _continueEntry(entries),
            now: DateTime.now(),
            onOpen: _openEntry,
            onLongPress: _confirmRemove,
          ),
        ),
        const SizedBox(height: 8),
        _ShelfActions(
          palette: palette,
          isImporting: _isImporting,
          onImport: _isImporting ? null : _handleImport,
          onSettings: () => Navigator.of(context).pushNamed(AppRoutes.settings),
          onZLibrary: _openZLibrary,
        ),
      ],
    );
  }
}

class _ShelfHeader extends StatelessWidget {
  const _ShelfHeader({required this.palette, this.count});

  final ReaderPalette palette;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          '书架',
          style: TextStyle(
            fontSize: 34,
            height: 1.16,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: palette.ink,
          ),
        ),
        const Spacer(),
        if (count != null && count! > 0)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: palette.accent.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              '$count 本',
              style: TextStyle(
                fontSize: 12,
                height: 1.3,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
                color: palette.accent,
              ),
            ),
          ),
      ],
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    this.buttonKey,
    required this.palette,
    required this.onPressed,
    required this.label,
    this.icon,
  });

  final Key? buttonKey;
  final ReaderPalette palette;
  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      key: buttonKey,
      style: FilledButton.styleFrom(
        backgroundColor: palette.accent,
        foregroundColor: palette.surface,
        disabledBackgroundColor: palette.divider,
        disabledForegroundColor: palette.mutedInk,
        minimumSize: const Size(148, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        textStyle: const TextStyle(
          fontSize: 15,
          height: 1.25,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
        elevation: 0,
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 7)],
          Text(label),
        ],
      ),
    );
  }
}

class _ZLibraryLink extends StatelessWidget {
  const _ZLibraryLink({
    required this.palette,
    required this.onTap,
    this.alwaysLight = false,
  });

  final ReaderPalette palette;
  final VoidCallback onTap;

  /// Inside the empty state the accent tint stays quiet on the bare canvas.
  final bool alwaysLight;

  @override
  Widget build(BuildContext context) {
    final tint = alwaysLight
        ? palette.accent.withValues(alpha: 0.07)
        : palette.accent.withValues(alpha: 0.11);
    return Semantics(
      button: true,
      label: '在浏览器中打开 Z-Library 找书',
      child: Material(
        color: tint,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('shelf-zlibrary'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.travel_explore_rounded,
                  size: 17,
                  color: palette.accent,
                ),
                const SizedBox(width: 7),
                Text(
                  '去 Z-Library 找书',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.3,
                    fontWeight: FontWeight.w600,
                    color: palette.accent,
                    letterSpacing: 0.2,
                  ),
                ),
                const SizedBox(width: 5),
                Icon(
                  Icons.north_east_rounded,
                  size: 12,
                  color: palette.accent.withValues(alpha: 0.72),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf({
    required this.palette,
    required this.onImport,
    required this.onZLibrary,
    required this.isImporting,
  });

  final ReaderPalette palette;
  final VoidCallback? onImport;
  final VoidCallback onZLibrary;
  final bool isImporting;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Column(
          key: const ValueKey('shelf-empty'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 92,
              height: 108,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    palette.accent.withValues(alpha: 0.16),
                    palette.accent.withValues(alpha: 0.06),
                  ],
                ),
                borderRadius: BorderRadius.circular(32),
                border: Border.all(
                  color: palette.accent.withValues(alpha: 0.18),
                  width: 1,
                ),
              ),
              child: Icon(
                Icons.auto_stories_rounded,
                size: 42,
                color: palette.accent,
              ),
            ),
            const SizedBox(height: 25),
            Text(
              '书架还是空的',
              style: TextStyle(
                fontSize: 20,
                height: 1.3,
                fontWeight: FontWeight.w600,
                color: palette.ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '把第一本书带进来，安静地读。',
              style: TextStyle(
                fontSize: 13,
                height: 1.45,
                color: palette.mutedInk,
                letterSpacing: 0.2,
              ),
            ),
            const SizedBox(height: 25),
            _PrimaryButton(
              buttonKey: const ValueKey('shelf-import'),
              palette: palette,
              onPressed: onImport,
              label: isImporting ? '正在导入…' : '导入文件',
              icon: isImporting
                  ? Icons.hourglass_top_rounded
                  : Icons.add_rounded,
            ),
            const SizedBox(height: 15),
            _ZLibraryLink(
              palette: palette,
              onTap: onZLibrary,
              alwaysLight: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _ShelfActions extends StatelessWidget {
  const _ShelfActions({
    required this.palette,
    required this.isImporting,
    required this.onImport,
    required this.onSettings,
    required this.onZLibrary,
  });

  final ReaderPalette palette;
  final bool isImporting;
  final VoidCallback? onImport;
  final VoidCallback onSettings;
  final VoidCallback onZLibrary;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(
          color: palette.divider.withValues(alpha: 0.55),
          width: 0.8,
        ),
        boxShadow: [
          BoxShadow(
            color: palette.ink.withValues(alpha: 0.055),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 5,
                child: _PrimaryButton(
                  buttonKey: const ValueKey('shelf-import'),
                  palette: palette,
                  onPressed: onImport,
                  label: isImporting ? '正在导入…' : '导入文件',
                  icon: isImporting
                      ? Icons.hourglass_top_rounded
                      : Icons.add_rounded,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: TextButton.icon(
                  key: const ValueKey('shelf-settings'),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.ink,
                    backgroundColor: palette.ink.withValues(alpha: 0.055),
                    minimumSize: const Size(0, 52),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 14,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onPressed: onSettings,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text('设置'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: _ZLibraryLink(palette: palette, onTap: onZLibrary),
          ),
        ],
      ),
    );
  }
}

class _ShelfContent extends StatelessWidget {
  const _ShelfContent({
    required this.palette,
    required this.entries,
    required this.continueEntry,
    required this.now,
    required this.onOpen,
    required this.onLongPress,
  });

  final ReaderPalette palette;
  final List<ShelfEntry> entries;
  final ShelfEntry? continueEntry;
  final DateTime now;
  final ValueChanged<ShelfEntry> onOpen;
  final ValueChanged<ShelfEntry> onLongPress;

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const ValueKey('shelf-list'),
      padding: const EdgeInsets.only(top: 10, bottom: 10),
      children: [
        if (continueEntry != null) ...[
          _ContinueReadingCard(
            palette: palette,
            entry: continueEntry!,
            now: now,
            onTap: () => onOpen(continueEntry!),
            onLongPress: () => onLongPress(continueEntry!),
          ),
          const SizedBox(height: 24),
        ],
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 10),
          child: Row(
            children: [
              Text(
                '最近阅读',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.0,
                  color: palette.mutedInk,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Divider(
                  height: 1,
                  thickness: 0.7,
                  color: palette.divider.withValues(alpha: 0.65),
                ),
              ),
            ],
          ),
        ),
        for (var index = 0; index < entries.length; index++) ...[
          if (index > 0) const SizedBox(height: 8),
          _BookRow(
            palette: palette,
            entry: entries[index],
            now: now,
            onTap: () => onOpen(entries[index]),
            onLongPress: () => onLongPress(entries[index]),
          ),
        ],
      ],
    );
  }
}

class _ContinueReadingCard extends StatelessWidget {
  const _ContinueReadingCard({
    required this.palette,
    required this.entry,
    required this.now,
    required this.onTap,
    required this.onLongPress,
  });

  final ReaderPalette palette;
  final ShelfEntry entry;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final book = entry.book;
    final author = shelfAuthorLabel(book);
    final lastRead = formatShelfLastRead(entry.lastReadAt, now: now);
    return Semantics(
      button: true,
      label: '继续阅读《${book.title}》，$author，进度 ${entry.progressPercent}%',
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          boxShadow: [
            BoxShadow(
              color: palette.ink.withValues(alpha: 0.075),
              blurRadius: 26,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Material(
          color: palette.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
            side: BorderSide(
              color: palette.accent.withValues(alpha: 0.22),
              width: 0.9,
            ),
          ),
          child: InkWell(
            key: const ValueKey('continue-reading-card'),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Stack(
              children: [
                Positioned(
                  right: -38,
                  top: -46,
                  child: Container(
                    width: 132,
                    height: 132,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          palette.accent.withValues(alpha: 0.08),
                          palette.accent.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 20, 22, 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: palette.accent.withValues(alpha: 0.11),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.bookmark_rounded,
                                  size: 12,
                                  color: palette.accent,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '继续阅读',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.35,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.7,
                                    color: palette.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${entry.progressPercent}%',
                            key: const ValueKey('continue-progress'),
                            style: TextStyle(
                              fontSize: 15,
                              height: 1.4,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 13),
                      Text(
                        book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 21,
                          height: 1.36,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.15,
                          color: palette.ink,
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        '$author · $lastRead',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: palette.mutedInk,
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(height: 17),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: entry.percent.clamp(0.0, 1.0),
                          minHeight: 6,
                          backgroundColor: palette.divider.withValues(
                            alpha: 0.55,
                          ),
                          color: palette.accent,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BookRow extends StatelessWidget {
  const _BookRow({
    required this.palette,
    required this.entry,
    required this.now,
    required this.onTap,
    required this.onLongPress,
  });

  final ReaderPalette palette;
  final ShelfEntry entry;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final book = entry.book;
    final author = shelfAuthorLabel(book);
    final lastRead = formatShelfLastRead(entry.lastReadAt, now: now);
    return Semantics(
      button: true,
      label: '打开《${book.title}》，$author，进度 ${entry.progressPercent}%，$lastRead',
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(24),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('book-${book.id}'),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: palette.divider.withValues(alpha: 0.45),
                width: 0.7,
              ),
            ),
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 13),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 54,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        palette.accent.withValues(alpha: 0.17),
                        palette.accent.withValues(alpha: 0.07),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: palette.accent.withValues(alpha: 0.12),
                      width: 0.8,
                    ),
                  ),
                  child: Icon(
                    Icons.menu_book_rounded,
                    size: 21,
                    color: palette.accent,
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        book.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          height: 1.36,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.1,
                          color: palette.ink,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: palette.mutedInk,
                          letterSpacing: 0.1,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        '进度 ${entry.progressPercent}% · $lastRead',
                        key: ValueKey('book-progress-${book.id}'),
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.4,
                          color: palette.mutedInk,
                          letterSpacing: 0.15,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
