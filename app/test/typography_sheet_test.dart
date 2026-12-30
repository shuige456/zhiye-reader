import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/theme/reader_palette.dart';
import 'package:reader_app/widgets/typography_sheet.dart';

const _sheetKey = ValueKey('typography-sheet');
const _openKey = ValueKey('open-sheet');
const _previewTextKey = ValueKey('typography-preview-text');
const _previewText2Key = ValueKey('typography-preview-text-2');
const _previewGapKey = ValueKey('typography-preview-paragraph-gap');
const _previewMarginKey = ValueKey('typography-preview-margin');

const _sliderNames = <String>[
  'fontSize',
  'lineHeight',
  'paragraphSpacing',
  'pageMargin',
];

/// Mirrors how ReaderPage owns the appearance: [onChanged] updates the host
/// and the next open passes the latest value back into the sheet.
class _SheetHost extends StatefulWidget {
  const _SheetHost({required this.initial, required this.palette});

  final ReaderAppearance initial;
  final ReaderPalette palette;

  @override
  State<_SheetHost> createState() => _SheetHostState();
}

class _SheetHostState extends State<_SheetHost> {
  late ReaderAppearance appearance = widget.initial;
  final List<ReaderAppearance> changes = <ReaderAppearance>[];
  bool completed = false;

  void open() {
    completed = false;
    showTypographySheet(
      context,
      appearance: appearance,
      palette: widget.palette,
      onChanged: (next) {
        changes.add(next);
        setState(() => appearance = next);
      },
    ).whenComplete(() => completed = true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          key: _openKey,
          onPressed: open,
          child: const Text('打开排版'),
        ),
      ),
    );
  }
}

Future<_SheetHostState> _openSheet(
  WidgetTester tester, {
  ReaderAppearance initial = const ReaderAppearance(),
  ReaderPalette palette = ReaderPalettes.day,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      home: _SheetHost(initial: initial, palette: palette),
    ),
  );
  await tester.tap(find.byKey(_openKey));
  await tester.pumpAndSettle();
  expect(find.byKey(_sheetKey), findsOneWidget);
  return tester.state<_SheetHostState>(find.byType(_SheetHost));
}

Text _text(WidgetTester tester, Object key) {
  return tester.widget<Text>(
    find.byKey(key is ValueKey<String> ? key : ValueKey(key as String)),
  );
}

Slider _slider(WidgetTester tester, String name) {
  return tester.widget<Slider>(find.byKey(ValueKey('typography-$name')));
}

Future<void> _dragSlider(WidgetTester tester, String name, double dx) async {
  await tester.drag(find.byKey(ValueKey('typography-$name')), Offset(dx, 0));
  await tester.pumpAndSettle();
}

Text _fontButtonText(WidgetTester tester, ReaderFontPreset preset) {
  return tester.widget<Text>(
    find.descendant(
      of: find.byKey(ValueKey('typography-font-${preset.name}')),
      matching: find.byType(Text),
    ),
  );
}

void main() {
  testWidgets('T3.5/T4.1 面板经 showTypographySheet 打开，五个控件与初始预览齐全且热区不小于 44', (
    tester,
  ) async {
    final host = await _openSheet(tester);

    expect(find.byKey(const ValueKey('typography-title')), findsOneWidget);
    expect(find.byKey(const ValueKey('typography-close')), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);
    expect(find.byKey(const ValueKey('typography-preview')), findsOneWidget);

    // Four built-in font choices, no download / add-font entry.
    for (final preset in ReaderFontPreset.values) {
      expect(
        find.byKey(ValueKey('typography-font-${preset.name}')),
        findsOneWidget,
        reason: 'font choice ${preset.name}',
      );
      expect(find.text(preset.label), findsOneWidget);
    }
    expect(find.textContaining('下载'), findsNothing);

    for (final name in _sliderNames) {
      expect(find.byKey(ValueKey('typography-$name')), findsOneWidget);
    }

    // Slider bounds and defaults.
    final fontSize = _slider(tester, 'fontSize');
    expect(fontSize.min, 12);
    expect(fontSize.max, 36);
    expect(fontSize.value, 18);
    expect(fontSize.divisions, 24);

    final lineHeight = _slider(tester, 'lineHeight');
    expect(lineHeight.min, 1.2);
    expect(lineHeight.max, 2.4);
    expect(lineHeight.value, 1.7);
    expect(lineHeight.divisions, 12);

    final paragraphSpacing = _slider(tester, 'paragraphSpacing');
    expect(paragraphSpacing.min, 0);
    expect(paragraphSpacing.max, 32);
    expect(paragraphSpacing.value, 12);

    final pageMargin = _slider(tester, 'pageMargin');
    expect(pageMargin.min, 8);
    expect(pageMargin.max, 48);
    expect(pageMargin.value, 24);

    expect(_text(tester, 'typography-fontSize-value').data, '18');
    expect(_text(tester, 'typography-lineHeight-value').data, '1.7');
    expect(_text(tester, 'typography-paragraphSpacing-value').data, '12');
    expect(_text(tester, 'typography-pageMargin-value').data, '24');

    // Preview starts from the supplied appearance, not hardcoded defaults.
    final previewText = _text(tester, 'typography-preview-text');
    expect(previewText.data, '字句自有呼吸。');
    expect(previewText.style?.fontSize, 18);
    expect(previewText.style?.height, 1.7);
    expect(previewText.style?.fontFamily, isNull);
    expect(previewText.style?.color, ReaderPalettes.day.ink);
    expect(_text(tester, _previewText2Key).data, '这一页，还是刚才那一段。');
    final gap = tester.widget<SizedBox>(find.byKey(_previewGapKey));
    expect(gap.height, 12);
    final margin = tester.widget<Padding>(find.byKey(_previewMarginKey));
    expect((margin.padding as EdgeInsets).left, 24);
    expect((margin.padding as EdgeInsets).right, 24);

    // The default preset is the selected one.
    expect(
      _fontButtonText(tester, ReaderFontPreset.systemDefault).style?.fontWeight,
      FontWeight.w600,
    );
    for (final preset in [
      ReaderFontPreset.song,
      ReaderFontPreset.hei,
      ReaderFontPreset.mono,
    ]) {
      expect(
        _fontButtonText(tester, preset).style?.fontWeight,
        FontWeight.w400,
      );
    }

    // Every tappable control is at least 44 x 44 logical pixels.
    final hotKeys = <String>[
      'typography-close',
      for (final preset in ReaderFontPreset.values)
        'typography-font-${preset.name}',
      for (final name in _sliderNames) 'typography-$name',
    ];
    for (final key in hotKeys) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, greaterThanOrEqualTo(44), reason: '$key width');
      expect(size.height, greaterThanOrEqualTo(44), reason: '$key height');
    }

    // Opening alone reports nothing and does not mutate the host.
    expect(host.changes, isEmpty);
    expect(host.appearance, const ReaderAppearance());
    expect(tester.takeException(), isNull);
  });

  testWidgets('字体四项：每次切换立即 onChanged 仅改 font，预览同步更新且重复点击不回调', (tester) async {
    final host = await _openSheet(tester);

    const order = <ReaderFontPreset>[
      ReaderFontPreset.song,
      ReaderFontPreset.hei,
      ReaderFontPreset.mono,
      ReaderFontPreset.systemDefault,
    ];
    var expectedCount = 0;
    for (final preset in order) {
      await tester.tap(find.byKey(ValueKey('typography-font-${preset.name}')));
      await tester.pump();

      expectedCount++;
      expect(host.changes.length, expectedCount, reason: preset.name);
      final reported = host.changes.last;
      expect(reported, const ReaderAppearance().copyWith(font: preset));
      expect(reported.font, preset);
      expect(host.appearance, reported);

      final preview = _text(tester, _previewTextKey);
      expect(preview.style?.fontFamily, preset.family, reason: preset.name);
      expect(
        preview.style?.fontFamilyFallback,
        preset.fallback,
        reason: preset.name,
      );
      // The second preview paragraph follows the same face.
      expect(_text(tester, _previewText2Key).style?.fontFamily, preset.family);

      // Selection state: only the chosen button is emphasized.
      for (final candidate in ReaderFontPreset.values) {
        expect(
          _fontButtonText(tester, candidate).style?.fontWeight,
          candidate == preset ? FontWeight.w600 : FontWeight.w400,
          reason: '${preset.name} selected -> ${candidate.name}',
        );
      }
    }

    // Tapping the already-selected font is a no-op (no duplicate callback).
    await tester.tap(
      find.byKey(
        ValueKey('typography-font-${ReaderFontPreset.systemDefault.name}'),
      ),
    );
    await tester.pump();
    expect(host.changes.length, expectedCount);
    expect(tester.takeException(), isNull);
  });

  testWidgets('字号：滑到两端逐次回调、步进为 1 且限制在 12–36，预览与读数同步', (tester) async {
    final host = await _openSheet(tester);
    const base = ReaderAppearance();

    await _dragSlider(tester, 'fontSize', 400);
    expect(host.changes, isNotEmpty);
    for (final change in host.changes) {
      expect(change.fontSize, greaterThanOrEqualTo(12));
      expect(change.fontSize, lessThanOrEqualTo(36));
      expect(change.fontSize, change.fontSize.roundToDouble());
      // Only the font size moves.
      expect(change.font, base.font);
      expect(change.lineHeight, base.lineHeight);
      expect(change.paragraphSpacing, base.paragraphSpacing);
      expect(change.pageMargin, base.pageMargin);
      expect(change.palette, base.palette);
      expect(change.mode, base.mode);
    }
    // The callback stream never goes backwards while dragging right.
    for (var i = 1; i < host.changes.length; i++) {
      expect(
        host.changes[i].fontSize,
        greaterThanOrEqualTo(host.changes[i - 1].fontSize),
      );
    }
    expect(host.changes.last.fontSize, 36);
    expect(host.appearance.fontSize, 36);
    expect(_slider(tester, 'fontSize').value, 36);
    expect(_text(tester, 'typography-fontSize-value').data, '36');
    expect(_text(tester, _previewTextKey).style?.fontSize, 36);
    expect(_text(tester, _previewText2Key).style?.fontSize, 36);

    final countBefore = host.changes.length;
    await _dragSlider(tester, 'fontSize', -400);
    expect(host.changes.length, greaterThan(countBefore));
    for (final change in host.changes.skip(countBefore)) {
      expect(change.fontSize, greaterThanOrEqualTo(12));
      expect(change.fontSize, lessThanOrEqualTo(36));
      expect(change.fontSize, change.fontSize.roundToDouble());
      expect(change.lineHeight, base.lineHeight);
      expect(change.paragraphSpacing, base.paragraphSpacing);
      expect(change.pageMargin, base.pageMargin);
    }
    expect(host.changes.last.fontSize, 12);
    expect(host.appearance.fontSize, 12);
    expect(_slider(tester, 'fontSize').value, 12);
    expect(_text(tester, 'typography-fontSize-value').data, '12');
    expect(_text(tester, _previewTextKey).style?.fontSize, 12);
    expect(tester.takeException(), isNull);
  });

  testWidgets('行距 / 段距 / 页边距：各自滑到上下限，仅改自身并同步预览与读数', (tester) async {
    final host = await _openSheet(tester);

    // ---- line height: default 1.7 -> 2.4 -> 1.2 --------------------------
    var from = host.changes.length;
    await _dragSlider(tester, 'lineHeight', 400);
    final lineUp = host.changes.sublist(from);
    expect(lineUp, isNotEmpty);
    for (final change in lineUp) {
      expect(change.lineHeight, greaterThanOrEqualTo(1.2));
      expect(change.lineHeight, lessThanOrEqualTo(2.4));
      expect(
        change.lineHeight,
        closeTo((change.lineHeight * 10).round() / 10, 1e-9),
      );
      expect(change.font, ReaderFontPreset.systemDefault);
      expect(change.fontSize, 18);
      expect(change.paragraphSpacing, 12);
      expect(change.pageMargin, 24);
    }
    expect(lineUp.last.lineHeight, 2.4);
    expect(host.appearance, const ReaderAppearance(lineHeight: 2.4));
    expect(_slider(tester, 'lineHeight').value, 2.4);
    expect(_text(tester, 'typography-lineHeight-value').data, '2.4');
    expect(_text(tester, _previewTextKey).style?.height, 2.4);
    expect(_text(tester, _previewText2Key).style?.height, 2.4);

    from = host.changes.length;
    await _dragSlider(tester, 'lineHeight', -400);
    final lineDown = host.changes.sublist(from);
    expect(lineDown, isNotEmpty);
    for (final change in lineDown) {
      expect(change.lineHeight, greaterThanOrEqualTo(1.2));
      expect(change.lineHeight, lessThanOrEqualTo(2.4));
      expect(change.paragraphSpacing, 12);
      expect(change.pageMargin, 24);
    }
    expect(lineDown.last.lineHeight, 1.2);
    expect(host.appearance, const ReaderAppearance(lineHeight: 1.2));
    expect(_slider(tester, 'lineHeight').value, 1.2);
    expect(_text(tester, 'typography-lineHeight-value').data, '1.2');
    expect(_text(tester, _previewTextKey).style?.height, 1.2);

    // ---- paragraph spacing: default 12 -> 32 -> 0 ------------------------
    from = host.changes.length;
    await _dragSlider(tester, 'paragraphSpacing', 400);
    final paragraphUp = host.changes.sublist(from);
    expect(paragraphUp, isNotEmpty);
    for (final change in paragraphUp) {
      expect(change.paragraphSpacing, greaterThanOrEqualTo(0));
      expect(change.paragraphSpacing, lessThanOrEqualTo(32));
      expect(change.paragraphSpacing, change.paragraphSpacing.roundToDouble());
      expect(change.fontSize, 18);
      expect(change.lineHeight, 1.2);
      expect(change.pageMargin, 24);
    }
    expect(paragraphUp.last.paragraphSpacing, 32);
    expect(
      host.appearance,
      const ReaderAppearance(lineHeight: 1.2, paragraphSpacing: 32),
    );
    expect(_slider(tester, 'paragraphSpacing').value, 32);
    expect(_text(tester, 'typography-paragraphSpacing-value').data, '32');
    expect(tester.widget<SizedBox>(find.byKey(_previewGapKey)).height, 32);

    from = host.changes.length;
    await _dragSlider(tester, 'paragraphSpacing', -400);
    final paragraphDown = host.changes.sublist(from);
    expect(paragraphDown, isNotEmpty);
    for (final change in paragraphDown) {
      expect(change.paragraphSpacing, greaterThanOrEqualTo(0));
      expect(change.paragraphSpacing, lessThanOrEqualTo(32));
      expect(change.lineHeight, 1.2);
      expect(change.pageMargin, 24);
    }
    expect(paragraphDown.last.paragraphSpacing, 0);
    expect(
      host.appearance,
      const ReaderAppearance(lineHeight: 1.2, paragraphSpacing: 0),
    );
    expect(_slider(tester, 'paragraphSpacing').value, 0);
    expect(_text(tester, 'typography-paragraphSpacing-value').data, '0');
    expect(tester.widget<SizedBox>(find.byKey(_previewGapKey)).height, 0);

    // ---- page margin: default 24 -> 48 -> 8 ------------------------------
    from = host.changes.length;
    await _dragSlider(tester, 'pageMargin', 400);
    final marginUp = host.changes.sublist(from);
    expect(marginUp, isNotEmpty);
    for (final change in marginUp) {
      expect(change.pageMargin, greaterThanOrEqualTo(8));
      expect(change.pageMargin, lessThanOrEqualTo(48));
      expect(change.pageMargin, change.pageMargin.roundToDouble());
      expect(change.fontSize, 18);
      expect(change.lineHeight, 1.2);
      expect(change.paragraphSpacing, 0);
    }
    expect(marginUp.last.pageMargin, 48);
    expect(
      host.appearance,
      const ReaderAppearance(
        lineHeight: 1.2,
        paragraphSpacing: 0,
        pageMargin: 48,
      ),
    );
    expect(_slider(tester, 'pageMargin').value, 48);
    expect(_text(tester, 'typography-pageMargin-value').data, '48');
    var margin = tester.widget<Padding>(find.byKey(_previewMarginKey));
    expect((margin.padding as EdgeInsets).left, 48);
    expect((margin.padding as EdgeInsets).right, 48);

    from = host.changes.length;
    await _dragSlider(tester, 'pageMargin', -400);
    final marginDown = host.changes.sublist(from);
    expect(marginDown, isNotEmpty);
    for (final change in marginDown) {
      expect(change.pageMargin, greaterThanOrEqualTo(8));
      expect(change.pageMargin, lessThanOrEqualTo(48));
      expect(change.lineHeight, 1.2);
      expect(change.paragraphSpacing, 0);
      expect(change.fontSize, 18);
    }
    expect(marginDown.last.pageMargin, 8);
    expect(
      host.appearance,
      const ReaderAppearance(
        lineHeight: 1.2,
        paragraphSpacing: 0,
        pageMargin: 8,
      ),
    );
    expect(_slider(tester, 'pageMargin').value, 8);
    expect(_text(tester, 'typography-pageMargin-value').data, '8');
    margin = tester.widget<Padding>(find.byKey(_previewMarginKey));
    expect((margin.padding as EdgeInsets).left, 8);
    expect((margin.padding as EdgeInsets).right, 8);

    // Preview stays on the current palette and font throughout.
    final preview = _text(tester, _previewTextKey);
    expect(preview.style?.fontSize, 18);
    expect(preview.style?.height, 1.2);
    expect(preview.style?.color, ReaderPalettes.day.ink);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭按钮可关、遮罩可关，showTypographySheet 的 Future 随之完成', (tester) async {
    final host = await _openSheet(tester);
    expect(host.completed, isFalse);

    // Explicit close button.
    await tester.tap(find.byKey(const ValueKey('typography-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsNothing);
    expect(find.byKey(_openKey), findsOneWidget);
    expect(host.completed, isTrue);
    expect(tester.takeException(), isNull);

    // Reopen, then tap the barrier above the sheet. No changes were made, so
    // the reopened sheet starts from the host's unchanged appearance.
    await tester.tap(find.byKey(_openKey));
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsOneWidget);
    expect(host.completed, isFalse);
    final sheetTop = tester.getTopLeft(find.byKey(_sheetKey)).dy;
    expect(sheetTop, greaterThan(40));
    await tester.tapAt(const Offset(195, 20));
    await tester.pumpAndSettle();
    expect(find.byKey(_sheetKey), findsNothing);
    expect(find.byKey(_openKey), findsOneWidget);
    expect(host.completed, isTrue);
    expect(host.changes, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TypographySheet 可直接嵌入：遵守夜间调色板与自定义初始外观、底部安全区、自定义关闭', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const initial = ReaderAppearance(
      font: ReaderFontPreset.hei,
      fontSize: 22,
      lineHeight: 2.0,
      paragraphSpacing: 20,
      pageMargin: 30,
      palette: ReaderPaletteChoice.night,
    );
    final changes = <ReaderAppearance>[];
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(bottom: 34),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: TypographySheet(
                appearance: initial,
                palette: ReaderPalettes.night,
                onChanged: changes.add,
                onClose: () => closed++,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(_sheetKey), findsOneWidget);
    expect(find.byKey(const ValueKey('typography-close')), findsOneWidget);

    // Night palette is applied to the preview surface and body ink.
    final preview = tester.widget<Container>(
      find.byKey(const ValueKey('typography-preview')),
    );
    final decoration = preview.decoration! as BoxDecoration;
    expect(decoration.color, ReaderPalettes.night.background);
    final previewText = _text(tester, _previewTextKey);
    expect(previewText.style?.color, ReaderPalettes.night.ink);
    expect(previewText.style?.fontFamily, 'sans-serif');
    expect(
      previewText.style?.fontFamilyFallback,
      ReaderFontPreset.hei.fallback,
    );
    expect(previewText.style?.fontSize, 22);
    expect(previewText.style?.height, 2.0);

    // Custom initial values reach every control and the preview.
    expect(_slider(tester, 'fontSize').value, 22);
    expect(_slider(tester, 'lineHeight').value, 2.0);
    expect(_slider(tester, 'paragraphSpacing').value, 20);
    expect(_slider(tester, 'pageMargin').value, 30);
    expect(_text(tester, 'typography-lineHeight-value').data, '2.0');
    expect(tester.widget<SizedBox>(find.byKey(_previewGapKey)).height, 20);
    var margin = tester.widget<Padding>(find.byKey(_previewMarginKey));
    expect((margin.padding as EdgeInsets).left, 30);
    expect(
      _fontButtonText(tester, ReaderFontPreset.hei).style?.fontWeight,
      FontWeight.w600,
    );
    expect(
      _fontButtonText(tester, ReaderFontPreset.systemDefault).style?.fontWeight,
      FontWeight.w400,
    );

    // Bottom safe area: the sheet reaches the screen bottom and reserves the
    // 34 px inset inside its own SafeArea (top disabled).
    expect(tester.getBottomLeft(find.byKey(_sheetKey)).dy, 844);
    final safeAreaFinder = find.byKey(const ValueKey('typography-safe-area'));
    final safeArea = tester.widget<SafeArea>(safeAreaFinder);
    expect(safeArea.top, isFalse);
    expect(safeArea.bottom, isTrue);
    final safePadding = tester.widget<Padding>(
      find.descendant(of: safeAreaFinder, matching: find.byType(Padding)).first,
    );
    expect((safePadding.padding as EdgeInsets).bottom, 34);
    final lastSliderBottom = tester
        .getBottomLeft(find.byKey(const ValueKey('typography-pageMargin')))
        .dy;
    expect(lastSliderBottom, lessThanOrEqualTo(844 - 34));
    expect(
      tester.getRect(find.byKey(_sheetKey)).bottom,
      greaterThanOrEqualTo(
        tester
            .getRect(find.byKey(const ValueKey('typography-pageMargin')))
            .bottom,
      ),
    );

    // Direct-embed changes are reported with only the tapped field altered.
    await tester.tap(find.byKey(const ValueKey('typography-font-song')));
    await tester.pump();
    expect(changes, hasLength(1));
    expect(changes.single, initial.copyWith(font: ReaderFontPreset.song));
    expect(
      _text(tester, _previewTextKey).style?.fontFamily,
      ReaderFontPreset.song.family,
    );
    expect(
      _text(tester, _previewTextKey).style?.color,
      ReaderPalettes.night.ink,
    );

    // A custom onClose overrides route popping without breaking the preview.
    await tester.tap(find.byKey(const ValueKey('typography-close')));
    await tester.pump();
    expect(closed, 1);
    expect(find.byKey(_sheetKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TypographySheet 对外部传入的新 appearance 重新同步，变化只来自外部', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final changes = <ReaderAppearance>[];
    final appearance = ValueNotifier<ReaderAppearance>(
      const ReaderAppearance(),
    );
    addTearDown(appearance.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ValueListenableBuilder<ReaderAppearance>(
              valueListenable: appearance,
              builder: (context, value, _) => TypographySheet(
                appearance: value,
                palette: ReaderPalettes.eyeCare,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(_slider(tester, 'fontSize').value, 18);
    expect(
      _text(tester, _previewTextKey).style?.color,
      ReaderPalettes.eyeCare.ink,
    );

    // User changes are local: the parent is not listening back, so the widget
    // keeps showing the user's adjustment rather than a stale echo.
    await tester.tap(find.byKey(const ValueKey('typography-font-mono')));
    await tester.pump();
    expect(changes, hasLength(1));
    expect(_text(tester, _previewTextKey).style?.fontFamily, 'monospace');
    expect(_text(tester, 'typography-fontSize-value').data, '18');

    // A genuinely new external appearance re-syncs all controls and preview.
    appearance.value = const ReaderAppearance(
      font: ReaderFontPreset.song,
      fontSize: 28,
      lineHeight: 2.2,
      paragraphSpacing: 6,
      pageMargin: 16,
      palette: ReaderPaletteChoice.eyeCare,
    );
    await tester.pump();
    expect(changes, hasLength(1));
    expect(_slider(tester, 'fontSize').value, 28);
    expect(_slider(tester, 'lineHeight').value, 2.2);
    expect(_slider(tester, 'paragraphSpacing').value, 6);
    expect(_slider(tester, 'pageMargin').value, 16);
    expect(_text(tester, 'typography-fontSize-value').data, '28');
    expect(_text(tester, 'typography-lineHeight-value').data, '2.2');
    expect(_text(tester, 'typography-paragraphSpacing-value').data, '6');
    expect(_text(tester, 'typography-pageMargin-value').data, '16');
    final previewText = _text(tester, _previewTextKey);
    expect(previewText.style?.fontFamily, ReaderFontPreset.song.family);
    expect(previewText.style?.fontSize, 28);
    expect(previewText.style?.height, 2.2);
    expect(tester.takeException(), isNull);
  });
}
