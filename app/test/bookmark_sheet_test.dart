import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/bookmark_repository.dart';
import 'package:reader_app/theme/reader_palette.dart';
import 'package:reader_app/widgets/bookmark_sheet.dart';

Finder _byKey(String key) => find.byKey(ValueKey<String>(key));

/// Pumps fake time frame by frame until [condition] holds, so route
/// animations and the sheet's database round trips can finish without
/// relying on a spinner-free tree (pumpAndSettle would never settle while the
/// loading indicator is animating).
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String reason,
}) async {
  for (var i = 0; i < 120; i++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 25));
  }
  fail('Timed out waiting for $reason');
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(_byKey('open-bookmark-sheet'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late AppDatabase db;
  late BookmarkRepository repository;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    repository = BookmarkRepository(db);
    await _seedBook(
      db,
      bookId: 'book-a',
      title: '书签抽屉测试书',
      fileHash: 'sheet-hash-a',
      chapters: const [
        (id: 'chap-a-0', index: 0, title: '第一章 起程'),
        (id: 'chap-a-1', index: 1, title: '第二章 夜航'),
        (id: 'chap-a-2', index: 2, title: '第三章 归途'),
      ],
    );
    await _seedBook(
      db,
      bookId: 'book-b',
      title: '另一本书',
      fileHash: 'sheet-hash-b',
      chapters: const [(id: 'chap-b-0', index: 0, title: '另一章')],
    );
  });

  tearDown(() => db.close());

  Future<void> pumpHost(
    WidgetTester tester, {
    required ReaderPalette palette,
    String bookId = 'book-a',
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: _SheetHost(
          bookId: bookId,
          repository: repository,
          palette: palette,
        ),
      ),
    );
  }

  testWidgets(
    'empty state is readable, hides other books, follows the palette and closes with null',
    (tester) async {
      final otherBook = await repository.add(
        bookId: 'book-b',
        chapterId: 'chap-b-0',
        chapterIndex: 0,
        chapterTitle: '另一章',
        paragraphIndex: 0,
        charOffset: 0,
        excerpt: '别的书的书签不该出现',
      );

      await pumpHost(tester, palette: ReaderPalettes.night);
      await _openSheet(tester);
      await _pumpUntil(
        tester,
        () => _byKey('bookmark-empty').evaluate().isNotEmpty,
        reason: 'empty state',
      );
      await tester.pumpAndSettle();

      expect(_byKey('bookmark-sheet'), findsOneWidget);
      expect(_byKey('bookmark-empty'), findsOneWidget);
      expect(_byKey('bookmark-list'), findsNothing);
      expect(find.byType(Dismissible), findsNothing);
      expect(find.text('书签'), findsOneWidget);
      expect(find.text('还没有书签'), findsOneWidget);
      expect(find.textContaining('阅读时添加书签'), findsOneWidget);
      expect(
        find.byKey(ValueKey<String>('bookmark-tile-${otherBook.bookmark.id}')),
        findsNothing,
      );
      expect(find.text('别的书的书签不该出现'), findsNothing);
      expect(find.text('另一章'), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);

      // 抽屉表面与空态文字都取当前 ReaderPalette，而不是固定的日间配色。
      final sheet = tester.widget<Material>(_byKey('bookmark-sheet'));
      expect(sheet.color, ReaderPalettes.night.surface);
      expect(sheet.color, isNot(ReaderPalettes.day.surface));
      final sheetTitle = tester.widget<Text>(_byKey('bookmark-sheet-title'));
      expect(sheetTitle.style?.color, ReaderPalettes.night.ink);
      final emptyTitle = tester.widget<Text>(find.text('还没有书签'));
      expect(emptyTitle.style?.color, ReaderPalettes.night.ink);
      final emptyHint = tester.widget<Text>(find.textContaining('阅读时添加书签'));
      expect(emptyHint.style?.color, ReaderPalettes.night.mutedInk);

      await tester.tap(_byKey('bookmark-sheet-close'));
      await tester.pumpAndSettle();

      expect(_byKey('bookmark-sheet'), findsNothing);
      final host = tester.state<_SheetHostState>(find.byType(_SheetHost));
      expect(host.openCount, 1);
      expect(host.closedCount, 1);
      expect(host.lastResult, isNull);
      expect(find.text('no-result'), findsOneWidget);
      // 关闭空抽屉不动数据：别的书的书签仍原样保留。
      expect(await repository.listForBook('book-a'), isEmpty);
      expect(
        (await repository.listForBook('book-b')).single.bookmark.id,
        otherBook.bookmark.id,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'lists this book in reading order with palette styling and returns the tapped entry',
    (tester) async {
      // 故意打乱添加顺序，验证展示顺序来自排序而不是创建时间。
      final thirdChapter = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-2',
        chapterIndex: 2,
        chapterTitle: '第三章 归途',
        paragraphIndex: 0,
        charOffset: 0,
        excerpt: '第三章的摘录',
      );
      final laterOffset = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 1,
        charOffset: 6,
        excerpt: '同一段靠后的摘录',
      );
      final earlierOffset = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 1,
        charOffset: 2,
        excerpt: '同一段靠前的摘录',
      );
      await repository.add(
        bookId: 'book-b',
        chapterId: 'chap-b-0',
        chapterIndex: 0,
        chapterTitle: '另一章',
        paragraphIndex: 0,
        charOffset: 0,
        excerpt: '别的书的书签不该出现',
      );

      await pumpHost(tester, palette: ReaderPalettes.night);
      await _openSheet(tester);
      await _pumpUntil(
        tester,
        () =>
            _byKey('bookmark-tile-${earlierOffset.bookmark.id}')
                .evaluate()
                .isNotEmpty,
        reason: 'bookmark tiles',
      );
      await tester.pumpAndSettle();

      final expectedOrder = [earlierOffset, laterOffset, thirdChapter];
      final listTiles = find.descendant(
        of: _byKey('bookmark-list'),
        matching: find.byType(Dismissible),
      );
      expect(listTiles, findsNWidgets(3));
      expect(find.text('书签'), findsOneWidget);
      expect(_byKey('bookmark-count'), findsOneWidget);
      expect(find.text('3 条'), findsOneWidget);
      expect(find.text('另一章'), findsNothing);
      expect(find.text('别的书的书签不该出现'), findsNothing);

      double? previousTop;
      for (final entry in expectedOrder) {
        final tile = _byKey('bookmark-tile-${entry.bookmark.id}');
        expect(tile, findsOneWidget);
        final top = tester.getTopLeft(tile).dy;
        if (previousTop != null) {
          expect(
            top,
            greaterThan(previousTop),
            reason: '书签应按 chapterIndex/paragraphIndex/charOffset 从上到下排列',
          );
        }
        previousTop = top;
        expect(
          find.descendant(of: tile, matching: find.text(entry.chapterTitle)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: tile,
            matching: find.text(entry.bookmark.excerpt),
          ),
          findsOneWidget,
        );
        final timeText = tester.widget<Text>(
          _byKey('bookmark-time-${entry.bookmark.id}'),
        );
        expect(
          timeText.data,
          matches(RegExp(r'^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$')),
        );
      }

      // 标题、章节名、时间、分隔线都跟随夜间 palette。
      expect(
        tester.widget<Material>(_byKey('bookmark-sheet')).color,
        ReaderPalettes.night.surface,
      );
      expect(
        tester.widget<Text>(_byKey('bookmark-sheet-title')).style?.color,
        ReaderPalettes.night.ink,
      );
      expect(
        tester
            .widget<Text>(
              _byKey('bookmark-chapter-${earlierOffset.bookmark.id}'),
            )
            .style
            ?.color,
        ReaderPalettes.night.ink,
      );
      expect(
        tester
            .widget<Text>(
              _byKey('bookmark-excerpt-${earlierOffset.bookmark.id}'),
            )
            .style
            ?.color,
        ReaderPalettes.night.ink.withValues(alpha: 0.82),
      );
      expect(
        tester
            .widget<Text>(_byKey('bookmark-time-${earlierOffset.bookmark.id}'))
            .style
            ?.color,
        ReaderPalettes.night.mutedInk,
      );
      final dividers = tester.widgetList<Divider>(
        find.descendant(
          of: _byKey('bookmark-list'),
          matching: find.byType(Divider),
        ),
      );
      expect(dividers, isNotEmpty);
      expect(
        dividers.every(
          (divider) => divider.color == ReaderPalettes.night.divider,
        ),
        isTrue,
      );

      // 点按中间那条：抽屉关闭，根页面拿到可供跳转的完整 BookmarkEntry。
      await tester.tap(_byKey('bookmark-tile-${laterOffset.bookmark.id}'));
      await tester.pumpAndSettle();

      expect(_byKey('bookmark-sheet'), findsNothing);
      final host = tester.state<_SheetHostState>(find.byType(_SheetHost));
      expect(host.closedCount, 1);
      final picked = host.lastResult;
      expect(picked, isNotNull);
      expect(picked!.bookmark.id, laterOffset.bookmark.id);
      expect(picked.bookmark, laterOffset.bookmark);
      expect(picked.chapterIndex, 0);
      expect(picked.chapterTitle, '第一章 起程');
      expect(picked.bookmark.paragraphIndex, 1);
      expect(picked.bookmark.charOffset, 6);
      expect(picked.bookmark.excerpt, '同一段靠后的摘录');
      expect(find.text('picked:${laterOffset.bookmark.id}'), findsOneWidget);

      // 点选只返回条目，不改动任何书签。
      expect(await repository.listForBook('book-a'), hasLength(3));
      expect(await repository.listForBook('book-b'), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'swiping a tile left deletes it immediately, refreshes from the repository, and reaches the empty state safely',
    (tester) async {
      final first = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 0,
        charOffset: 0,
        excerpt: '第一条书签摘录',
      );
      final second = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 1,
        charOffset: 3,
        excerpt: '第二条书签摘录',
      );

      await pumpHost(tester, palette: ReaderPalettes.night);
      await _openSheet(tester);
      await _pumpUntil(
        tester,
        () =>
            _byKey('bookmark-tile-${first.bookmark.id}').evaluate().isNotEmpty,
        reason: 'bookmark tiles',
      );
      await tester.pumpAndSettle();

      // 只是轻轻向左挪一点、没过删除阈值：不能误删。
      await tester.drag(
        _byKey('bookmark-tile-${first.bookmark.id}'),
        const Offset(-60, 0),
      );
      await tester.pumpAndSettle();
      expect(_byKey('bookmark-tile-${first.bookmark.id}'), findsOneWidget);
      expect(await repository.listForBook('book-a'), hasLength(2));

      // 左滑第一条：没有二次确认，直接删除并刷新。
      await tester.drag(
        _byKey('bookmark-tile-${first.bookmark.id}'),
        const Offset(-600, 0),
      );
      await _pumpUntil(
        tester,
        () => _byKey('bookmark-tile-${first.bookmark.id}').evaluate().isEmpty,
        reason: 'first tile dismissed',
      );
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(_byKey('bookmark-sheet'), findsOneWidget);
      expect(_byKey('bookmark-tile-${first.bookmark.id}'), findsNothing);
      expect(_byKey('bookmark-tile-${second.bookmark.id}'), findsOneWidget);
      expect(find.text('第一条书签摘录'), findsNothing);
      expect(find.text('第二条书签摘录'), findsOneWidget);
      expect(find.text('1 条'), findsOneWidget);
      expect(find.text('2 条'), findsNothing);
      expect(find.byType(Dismissible), findsOneWidget);
      final afterFirst = await repository.listForBook('book-a');
      expect(afterFirst.map((entry) => entry.bookmark.id).toList(), [
        second.bookmark.id,
      ]);
      expect(afterFirst.single.bookmark.excerpt, '第二条书签摘录');
      expect(tester.takeException(), isNull);

      // 左滑最后一条：列表直接切到空态，不残留没有子项的 Dismissible。
      await tester.drag(
        _byKey('bookmark-tile-${second.bookmark.id}'),
        const Offset(-600, 0),
      );
      await _pumpUntil(
        tester,
        () => _byKey('bookmark-empty').evaluate().isNotEmpty,
        reason: 'empty state after deleting the last bookmark',
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(Dismissible), findsNothing);
      expect(_byKey('bookmark-list'), findsNothing);
      expect(_byKey('bookmark-tile-${second.bookmark.id}'), findsNothing);
      expect(find.text('第二条书签摘录'), findsNothing);
      expect(find.text('还没有书签'), findsOneWidget);
      expect(find.text('1 条'), findsNothing);
      expect(find.text('2 条'), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(await repository.listForBook('book-a'), isEmpty);
      expect((await repository.listForBook('book-b')), isEmpty);

      // 删除后关闭抽屉不会返回条目，根页面保持未选择状态。
      await tester.tap(_byKey('bookmark-sheet-close'));
      await tester.pumpAndSettle();
      expect(_byKey('bookmark-sheet'), findsNothing);
      final host = tester.state<_SheetHostState>(find.byType(_SheetHost));
      expect(host.closedCount, 1);
      expect(host.lastResult, isNull);
      expect(find.text('no-result'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'BookmarkListPane embeds in a tabbed drawer, reports taps without popping, and reloads when reactivated',
    (tester) async {
      final first = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-0',
        chapterIndex: 0,
        chapterTitle: '第一章 起程',
        paragraphIndex: 0,
        charOffset: 1,
        excerpt: '嵌入组件第一条',
      );
      await tester.pumpWidget(
        _PaneHost(
          repository: repository,
          palette: ReaderPalettes.eyeCare,
          initialActive: true,
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            _byKey('bookmark-tile-${first.bookmark.id}').evaluate().isNotEmpty,
        reason: 'embedded pane tiles',
      );
      await tester.pumpAndSettle();

      // 只渲染列表内容：没有外层抽屉壳、标题或关闭按钮，由宿主提供抽屉框。
      expect(_byKey('embedded-bookmark-pane'), findsOneWidget);
      expect(_byKey('bookmark-list'), findsOneWidget);
      expect(_byKey('bookmark-sheet'), findsNothing);
      expect(_byKey('bookmark-sheet-title'), findsNothing);
      expect(_byKey('bookmark-sheet-close'), findsNothing);
      expect(_byKey('toc-placeholder'), findsNothing);
      expect(find.text('书签'), findsNothing);

      // 点击只回调给宿主，抽屉不自行关闭，条目仍在。
      await tester.tap(_byKey('bookmark-tile-${first.bookmark.id}'));
      await tester.pump();
      var host = tester.state<_PaneHostState>(find.byType(_PaneHost));
      expect(host.selectedCount, 1);
      expect(host.lastSelected?.bookmark.id, first.bookmark.id);
      expect(host.lastSelected?.chapterTitle, '第一章 起程');
      expect(find.text('picked:${first.bookmark.id}#1'), findsOneWidget);
      expect(_byKey('bookmark-tile-${first.bookmark.id}'), findsOneWidget);

      // 切到目录页签：书签 pane 仍挂载但 active=false，被 IndexedStack 隐藏。
      await tester.tap(_byKey('toggle-pane-active'));
      await tester.pumpAndSettle();
      host = tester.state<_PaneHostState>(find.byType(_PaneHost));
      expect(host.active, isFalse);
      expect(_byKey('toc-placeholder'), findsOneWidget);
      expect(_byKey('bookmark-tile-${first.bookmark.id}'), findsNothing);
      expect(
        find.byKey(
          const ValueKey<String>('embedded-bookmark-pane'),
          skipOffstage: false,
        ),
        findsOneWidget,
      );

      // 目录页签可见期间新增一条书签；隐藏的 pane 不会凭空多出这一行。
      final second = await repository.add(
        bookId: 'book-a',
        chapterId: 'chap-a-1',
        chapterIndex: 1,
        chapterTitle: '第二章 夜航',
        paragraphIndex: 2,
        charOffset: 4,
        excerpt: '嵌入组件第二条',
      );
      await tester.pump();
      expect(_byKey('bookmark-tile-${second.bookmark.id}'), findsNothing);

      // 切回书签页签：active 从 false 变回 true，重新从仓库加载到两条。
      await tester.tap(_byKey('toggle-pane-active'));
      await _pumpUntil(
        tester,
        () =>
            _byKey('bookmark-tile-${second.bookmark.id}').evaluate().isNotEmpty,
        reason: 'embedded pane reload after reactivation',
      );
      await tester.pumpAndSettle();
      expect(_byKey('bookmark-tile-${first.bookmark.id}'), findsOneWidget);
      expect(
        tester.getTopLeft(_byKey('bookmark-tile-${first.bookmark.id}')).dy,
        lessThan(
          tester.getTopLeft(_byKey('bookmark-tile-${second.bookmark.id}')).dy,
        ),
      );
      expect(find.text('嵌入组件第一条'), findsOneWidget);
      expect(find.text('嵌入组件第二条'), findsOneWidget);

      // 重新加载后的条目仍通过宿主回调返回，且之前的选择记录未被重置。
      host = tester.state<_PaneHostState>(find.byType(_PaneHost));
      expect(host.selectedCount, 1);
      await tester.tap(_byKey('bookmark-tile-${second.bookmark.id}'));
      await tester.pump();
      host = tester.state<_PaneHostState>(find.byType(_PaneHost));
      expect(host.selectedCount, 2);
      expect(host.lastSelected?.bookmark.id, second.bookmark.id);
      expect(find.text('picked:${second.bookmark.id}#2'), findsOneWidget);

      // 嵌入态下左滑删除同样生效，删除后列表仍留在宿主内。
      await tester.drag(
        _byKey('bookmark-tile-${second.bookmark.id}'),
        const Offset(-500, 0),
      );
      await _pumpUntil(
        tester,
        () => _byKey('bookmark-tile-${second.bookmark.id}').evaluate().isEmpty,
        reason: 'embedded tile dismissed',
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(_byKey('bookmark-sheet'), findsNothing);
      expect(_byKey('bookmark-tile-${first.bookmark.id}'), findsOneWidget);
      expect(
        (await repository.listForBook('book-a'))
            .map((entry) => entry.bookmark.id)
            .toList(),
        [first.bookmark.id],
      );

      // 删掉最后一条后显示空态，不残留 Dismissible 或异常。
      await tester.drag(
        _byKey('bookmark-tile-${first.bookmark.id}'),
        const Offset(-500, 0),
      );
      await _pumpUntil(
        tester,
        () => _byKey('bookmark-empty').evaluate().isNotEmpty,
        reason: 'embedded empty state',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(Dismissible), findsNothing);
      expect(find.text('还没有书签'), findsOneWidget);
      expect(await repository.listForBook('book-a'), isEmpty);
    },
  );
}

/// Test host that mimics the reader's tabbed drawer: both a directory tab and
/// the bookmark pane stay mounted in an IndexedStack and the pane is told
/// which tab is visible through [BookmarkListPane.active].
class _PaneHost extends StatefulWidget {
  const _PaneHost({
    required this.repository,
    required this.palette,
    required this.initialActive,
  });

  final BookmarkRepository repository;
  final ReaderPalette palette;
  final bool initialActive;

  @override
  State<_PaneHost> createState() => _PaneHostState();
}

class _PaneHostState extends State<_PaneHost> {
  late bool active = widget.initialActive;
  BookmarkEntry? lastSelected;
  int selectedCount = 0;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Scaffold(
        body: Column(
          children: [
            Row(
              children: [
                TextButton(
                  key: const ValueKey<String>('toggle-pane-active'),
                  onPressed: () => setState(() => active = !active),
                  child: const Text('切换页签'),
                ),
                Text(
                  active ? 'pane-active' : 'pane-inactive',
                  key: const ValueKey<String>('pane-state'),
                ),
              ],
            ),
            Text(
              'picked:${lastSelected?.bookmark.id ?? 'none'}#$selectedCount',
              key: const ValueKey<String>('pane-selected'),
            ),
            Expanded(
              child: IndexedStack(
                index: active ? 1 : 0,
                children: [
                  const Center(
                    key: ValueKey<String>('toc-placeholder'),
                    child: Text('目录页签占位'),
                  ),
                  BookmarkListPane(
                    key: const ValueKey<String>('embedded-bookmark-pane'),
                    bookId: 'book-a',
                    repository: widget.repository,
                    palette: widget.palette,
                    showHeader: false,
                    active: active,
                    onSelected: (entry) {
                      setState(() {
                        lastSelected = entry;
                        selectedCount++;
                      });
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SheetHost extends StatefulWidget {
  const _SheetHost({
    required this.bookId,
    required this.repository,
    required this.palette,
  });

  final String bookId;
  final BookmarkRepository repository;
  final ReaderPalette palette;

  @override
  State<_SheetHost> createState() => _SheetHostState();
}

class _SheetHostState extends State<_SheetHost> {
  BookmarkEntry? lastResult;
  int openCount = 0;
  int closedCount = 0;

  Future<void> _open() async {
    openCount++;
    final result = await showBookmarkListSheet(
      context,
      bookId: widget.bookId,
      repository: widget.repository,
      palette: widget.palette,
    );
    if (!mounted) return;
    setState(() {
      lastResult = result;
      closedCount++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Scaffold(
        backgroundColor: widget.palette.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(
                key: const ValueKey<String>('open-bookmark-sheet'),
                onPressed: () => unawaited(_open()),
                child: const Text('打开书签'),
              ),
              const SizedBox(height: 12),
              Text(
                lastResult == null
                    ? 'no-result'
                    : 'picked:${lastResult!.bookmark.id}',
                key: const ValueKey<String>('sheet-result'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _seedBook(
  AppDatabase db, {
  required String bookId,
  required String title,
  required String fileHash,
  required List<({String id, int index, String title})> chapters,
}) async {
  await db
      .into(db.books)
      .insert(
        BooksCompanion.insert(
          id: bookId,
          title: title,
          format: BookFormat.txt,
          filePath: '/books/$bookId.txt',
          fileHash: fileHash,
          fileSize: 2048,
          addedAt: DateTime.utc(2026, 12, 30, 10),
        ),
      );
  for (final chapter in chapters) {
    final content = '${chapter.title}的正文内容，用于书签抽屉测试。';
    await db
        .into(db.chapters)
        .insert(
          ChaptersCompanion.insert(
            id: chapter.id,
            bookId: bookId,
            chapterIndex: chapter.index,
            title: chapter.title,
            content: content,
            charCount: content.length,
          ),
        );
  }
}
