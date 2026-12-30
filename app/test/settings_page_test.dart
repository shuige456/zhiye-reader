import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/pages/settings_page.dart';
import 'package:reader_app/reading/reader_settings_store.dart';
import 'package:reader_app/theme/reader_palette.dart';

const _pageKey = ValueKey('settings-page');
const _previewKey = ValueKey('reader_settings_preview');
const _previewTextKey = ValueKey('reader_settings_preview_text');

late AppDatabase db;
late ReaderSettingsStore store;

/// Words that would give away an out-of-scope or prohibited feature.
const _forbiddenWords = <String>[
  '搜索',
  '笔记',
  '统计',
  '登录',
  '注册',
  '账号',
  '账户',
  '广告',
  '反馈',
  '下载',
  '分享',
  '同步',
  '亮度',
  '手势',
  '动画',
  '付费',
  '会员',
  '书城',
  '推荐',
  '网络',
  '上传',
  '云端',
  '字体商店',
  '更多字体',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = ReaderSettingsStore(db);
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('renders the four groups with built-in options and about info', (
    tester,
  ) async {
    await _useLargeSurface(tester);
    await _pumpSettings(tester, db);
    await _settle(tester);

    for (final key in <String>[
      'settings-page',
      'settings-back',
      'settings_section_typography',
      'settings_section_theme',
      'settings_section_paging',
      'settings_section_about',
      'reader_settings_preview',
      'reader_settings_preview_text',
      'reader_settings_licenses',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    for (final title in <String>['排版', '主题', '翻页', '关于']) {
      expect(find.text(title), findsWidgets, reason: title);
    }

    // Typography: exactly the four built-in font presets and four sliders.
    final typography = find.byKey(
      const ValueKey('settings_section_typography'),
    );
    for (final font in ReaderFontPreset.values) {
      final pill = find.byKey(ValueKey('reader_settings_font_${font.name}'));
      expect(pill, findsOneWidget);
      expect(
        find.descendant(of: pill, matching: find.text(font.label)),
        findsOneWidget,
        reason: font.label,
      );
    }
    final sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(4));
    expect(sliders.every((slider) => slider.onChanged != null), isTrue);
    for (final key in <String>[
      'reader_settings_font_size',
      'reader_settings_line_height',
      'reader_settings_paragraph_spacing',
      'reader_settings_page_margin',
    ]) {
      expect(
        find.descendant(of: typography, matching: find.byKey(ValueKey(key))),
        findsOneWidget,
        reason: key,
      );
    }
    // Defaults are displayed next to the live preview.
    expect(_valueText(tester, 'reader_settings_font_size_value'), '18');
    expect(_valueText(tester, 'reader_settings_line_height_value'), '1.7');
    expect(_valueText(tester, 'reader_settings_paragraph_spacing_value'), '12');
    expect(_valueText(tester, 'reader_settings_page_margin_value'), '24');

    // Theme: exactly three choices.
    final theme = find.byKey(const ValueKey('settings_section_theme'));
    for (final entry in <String, String>{
      'day': '日间',
      'night': '夜间',
      'eyeCare': '护眼',
    }.entries) {
      final pill = find.byKey(ValueKey('reader_settings_palette_${entry.key}'));
      expect(pill, findsOneWidget);
      expect(find.descendant(of: theme, matching: pill), findsOneWidget);
      expect(
        find.descendant(of: pill, matching: find.text(entry.value)),
        findsOneWidget,
      );
    }

    // Paging: exactly two choices.
    for (final entry in <String, String>{
      'scroll': '滚动',
      'paged': '翻页',
    }.entries) {
      final pill = find.byKey(ValueKey('reader_settings_mode_${entry.key}'));
      expect(pill, findsOneWidget);
      expect(
        find.descendant(of: pill, matching: find.text(entry.value)),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const ValueKey('reader_settings_mode_scroll')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('reader_settings_mode_paged')),
      findsOneWidget,
    );

    // About: version, local-only storage note, license entry.
    expect(_valueText(tester, 'reader_settings_version'), '0.1.0+1');
    expect(find.text('本地存储'), findsOneWidget);
    final storageNote = _valueText(tester, 'reader_settings_storage_note');
    expect(storageNote, contains('reader.sqlite'));
    expect(storageNote, contains('本机'));
    final licenseButton = tester.widget<TextButton>(
      find.byKey(const ValueKey('reader_settings_licenses')),
    );
    expect(licenseButton.onPressed, isNotNull);
    expect(find.text('开源许可'), findsOneWidget);
  });

  testWidgets('offers no prohibited entries or free-form inputs', (
    tester,
  ) async {
    await _useLargeSurface(tester);
    await _pumpSettings(tester, db);
    await _settle(tester);

    // Only the back button, the appearance choices, four sliders and the
    // local-only about entries are interactive; there is no search, login,
    // feedback, ads, account, downloads or other extra entry.
    final visibleText = tester
        .widgetList<Text>(find.byType(Text))
        .map((text) => text.data ?? text.textSpan?.toPlainText() ?? '')
        .join('\n');
    for (final word in _forbiddenWords) {
      expect(
        visibleText.contains(word),
        isFalse,
        reason: 'must not mention "$word"',
      );
    }
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(EditableText), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Switch ||
            widget is Checkbox ||
            widget is Radio ||
            widget is SwitchListTile ||
            widget is CheckboxListTile,
      ),
      findsNothing,
    );
    expect(find.byType(Slider), findsNWidgets(4));
    // Back, license and replay-onboarding are the only button-style controls.
    final buttons = tester.widgetList<TextButton>(
      find.byWidgetPredicate((widget) => widget is TextButton),
    );
    expect(buttons, hasLength(3));
    for (final key in <String>[
      'settings-back',
      'reader_settings_licenses',
      'reader_settings_replay_onboarding',
    ]) {
      expect(
        tester.widget<TextButton>(find.byKey(ValueKey(key))).onPressed,
        isNotNull,
        reason: key,
      );
    }
    // Built-in typography, palette, accent and paging choices plus the local
    // font import entry are the remaining tappables (no remote font store).
    final pills = <String>[
      for (final font in ReaderFontPreset.values)
        'reader_settings_font_${font.name}',
      'reader_settings_import_font',
      for (final choice in ReaderPaletteChoice.values)
        'reader_settings_palette_${choice.name}',
      for (final accent in ReaderAccentChoice.values)
        'reader_settings_accent_${accent.name}',
      for (final mode in ReaderViewMode.values)
        'reader_settings_mode_${mode.name}',
    ];
    expect(pills, hasLength(19));
    for (final key in pills) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(ElevatedButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(IconButton), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byType(PopupMenuButton<Object?>), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets(
    'loads the saved appearance and paints the page and preview with its palette',
    (tester) async {
      await _useLargeSurface(tester);
      const saved = ReaderAppearance(
        font: ReaderFontPreset.song,
        fontSize: 24,
        lineHeight: 2.0,
        paragraphSpacing: 18,
        pageMargin: 30,
        palette: ReaderPaletteChoice.night,
        mode: ReaderViewMode.scroll,
      );
      await tester.runAsync(() => store.saveAppearance(saved));
      await _pumpSettings(tester, db);
      await _pumpUntil(
        tester,
        () =>
            tester
                .widget<Text>(
                  find.byKey(const ValueKey('reader_settings_font_size_value')),
                )
                .data ==
            '24',
        reason: 'saved appearance to load',
      );

      expect(_valueText(tester, 'reader_settings_line_height_value'), '2.0');
      expect(
        _valueText(tester, 'reader_settings_paragraph_spacing_value'),
        '18',
      );
      expect(_valueText(tester, 'reader_settings_page_margin_value'), '30');

      final night = ReaderPalettes.of(ReaderPaletteChoice.night);
      final scaffold = tester.widget<Scaffold>(find.byKey(_pageKey));
      expect(scaffold.backgroundColor, night.background);

      final preview = tester.widget<Container>(find.byKey(_previewKey));
      final decoration = preview.decoration! as BoxDecoration;
      expect(decoration.color, night.background);
      expect(
        preview.padding,
        const EdgeInsets.symmetric(horizontal: 30, vertical: 14),
      );

      final style = _previewStyle(tester);
      expect(style.color, night.ink);
      expect(style.fontSize, 24);
      expect(style.height, 2.0);
      expect(style.fontFamily, 'serif');
      expect(style.fontFamilyFallback, <String>[
        'Noto Serif CJK SC',
        'Noto Serif SC',
        'Source Han Serif SC',
        'Source Han Serif CN',
        'Songti SC',
        'STSong',
        'serif',
      ]);

      expect(_pillColor(tester, 'reader_settings_font_song'), night.accent);
      expect(_pillColor(tester, 'reader_settings_font_hei'), night.background);
      expect(_pillColor(tester, 'reader_settings_palette_night'), night.accent);
      expect(
        _pillColor(tester, 'reader_settings_palette_day'),
        night.background,
      );
      expect(_pillColor(tester, 'reader_settings_mode_scroll'), night.accent);
      expect(
        _pillColor(tester, 'reader_settings_mode_paged'),
        night.background,
      );
    },
  );

  testWidgets(
    'tapping font, theme and paging options applies them at once and saves each change',
    (tester) async {
      await _useLargeSurface(tester);
      await _pumpSettings(tester, db);
      await _settle(tester);

      // Built-in fonts only, each mapped to its built-in family.
      for (final font in <ReaderFontPreset>[
        ReaderFontPreset.hei,
        ReaderFontPreset.mono,
        ReaderFontPreset.song,
        ReaderFontPreset.systemDefault,
      ]) {
        await _tapKey(tester, 'reader_settings_font_${font.name}');
        await _waitSaved(
          tester,
          (value) => value.font == font,
          reason: font.name,
        );
        // The tap itself must have applied and saved the same value.
        expect((await _readSaved(tester)).font, font);
        expect(
          _previewStyle(tester).fontFamily,
          font.family,
          reason: 'live preview for ${font.name}',
        );
        expect(
          _pillColor(tester, 'reader_settings_font_${font.name}'),
          ReaderPalettes.of(ReaderPaletteChoice.day).accent,
        );
      }
      await _tapKey(tester, 'reader_settings_font_song');
      await _waitSaved(
        tester,
        (value) => value.font == ReaderFontPreset.song,
        reason: 'song font kept',
      );
      expect(_previewStyle(tester).fontFamily, 'serif');

      // Palettes repaint the whole page immediately and persist.
      for (final choice in <ReaderPaletteChoice>[
        ReaderPaletteChoice.night,
        ReaderPaletteChoice.eyeCare,
        ReaderPaletteChoice.day,
      ]) {
        await _tapKey(tester, 'reader_settings_palette_${choice.name}');
        final palette = ReaderPalettes.of(choice);
        expect(
          tester.widget<Scaffold>(find.byKey(_pageKey)).backgroundColor,
          palette.background,
          reason: 'scaffold ${choice.name}',
        );
        expect(_previewStyle(tester).color, palette.ink);
        expect(
          (tester.widget<Container>(find.byKey(_previewKey)).decoration!
                  as BoxDecoration)
              .color,
          palette.background,
        );
        await _waitSaved(
          tester,
          (value) => value.palette == choice,
          reason: 'palette ${choice.name}',
        );
      }

      // Paging: two modes, each saved while still on the page.
      await _tapKey(tester, 'reader_settings_mode_scroll');
      await _waitSaved(
        tester,
        (value) => value.mode == ReaderViewMode.scroll,
        reason: 'scroll mode',
      );
      await _tapKey(tester, 'reader_settings_mode_paged');
      await _waitSaved(
        tester,
        (value) => value.mode == ReaderViewMode.paged,
        reason: 'paged mode',
      );

      // A fresh store read sees all changes together.
      final finalValue = await _readSaved(tester);
      expect(
        finalValue,
        const ReaderAppearance(
          font: ReaderFontPreset.song,
          palette: ReaderPaletteChoice.day,
          mode: ReaderViewMode.paged,
        ),
      );
    },
  );

  testWidgets('sliders update the live preview and persist immediately', (
    tester,
  ) async {
    await _useLargeSurface(tester);
    await _pumpSettings(tester, db);
    await _settle(tester);

    // Font size: drag to the right.
    await _dragSlider(
      tester,
      'reader_settings_font_size',
      const Offset(500, 0),
    );
    final saved = await _waitSaved(
      tester,
      (value) => value.fontSize > 18,
      reason: 'font size increase',
    );
    expect(saved.fontSize, inInclusiveRange(12, 36));
    expect(
      _valueText(tester, 'reader_settings_font_size_value'),
      '${saved.fontSize.round()}',
    );
    expect(_previewStyle(tester).fontSize, saved.fontSize);

    // Line height: drag to the right.
    await _dragSlider(
      tester,
      'reader_settings_line_height',
      const Offset(120, 0),
    );
    var latest = await _waitSaved(
      tester,
      (value) => value.lineHeight > 1.7,
      reason: 'line height increase',
    );
    expect(latest.lineHeight, inInclusiveRange(1.2, 2.4));
    expect(
      _valueText(tester, 'reader_settings_line_height_value'),
      latest.lineHeight.toStringAsFixed(1),
    );
    expect(_previewStyle(tester).height, latest.lineHeight);
    expect(latest.fontSize, saved.fontSize);
    final lineHeightAfterDrag = latest.lineHeight;

    // Paragraph spacing: drag to the right.
    await _dragSlider(
      tester,
      'reader_settings_paragraph_spacing',
      const Offset(120, 0),
    );
    latest = await _waitSaved(
      tester,
      (value) => value.paragraphSpacing > 12,
      reason: 'paragraph spacing increase',
    );
    expect(latest.paragraphSpacing, inInclusiveRange(0, 32));
    expect(
      _valueText(tester, 'reader_settings_paragraph_spacing_value'),
      '${latest.paragraphSpacing.round()}',
    );
    expect(latest.lineHeight, lineHeightAfterDrag);
    expect(latest.fontSize, saved.fontSize);
    final previewGaps = tester.widgetList<SizedBox>(
      find.descendant(
        of: find.byKey(_previewKey),
        matching: find.byType(SizedBox),
      ),
    );
    expect(
      previewGaps.any((gap) => gap.height == latest.paragraphSpacing),
      isTrue,
      reason: 'preview paragraph gap follows the paragraph spacing slider',
    );

    // Page margin: drag to the left, preview padding follows.
    await _dragSlider(
      tester,
      'reader_settings_page_margin',
      const Offset(-120, 0),
    );
    latest = await _waitSaved(
      tester,
      (value) => value.pageMargin < 24,
      reason: 'page margin decrease',
    );
    expect(latest.pageMargin, inInclusiveRange(8, 48));
    expect(
      _valueText(tester, 'reader_settings_page_margin_value'),
      '${latest.pageMargin.round()}',
    );
    final preview = tester.widget<Container>(find.byKey(_previewKey));
    expect(
      preview.padding,
      EdgeInsets.symmetric(horizontal: latest.pageMargin, vertical: 14),
    );

    // Every slider change was kept alongside the previous ones.
    expect(latest.fontSize, saved.fontSize);
    expect(latest.lineHeight, greaterThan(1.7));
    expect(latest.paragraphSpacing, greaterThan(12));
    expect(latest.pageMargin, lessThan(24));
    expect(latest.font, saved.font);
    expect(latest.palette, saved.palette);
    expect(latest.mode, saved.mode);
  });

  testWidgets(
    'about section shows version and storage, opens Flutter licenses and returns',
    (tester) async {
      await _useLargeSurface(tester);
      await _pumpSettings(tester, db);
      await _settle(tester);

      expect(_valueText(tester, 'reader_settings_version'), '0.1.0+1');
      final storageNote = tester
          .widget<Text>(
            find.byKey(const ValueKey('reader_settings_storage_note')),
          )
          .data!;
      expect(storageNote, contains('reader.sqlite'));
      expect(storageNote, contains('本机'));
      expect(find.text('本地存储'), findsOneWidget);

      await _tapKey(tester, 'reader_settings_licenses');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      final licenseFinder = find.byType(LicensePage);
      expect(licenseFinder, findsOneWidget);
      final page = tester.widget<LicensePage>(licenseFinder);
      expect(page.applicationName, '纸页阅读');
      expect(page.applicationVersion, '0.1.0+1');

      // The built-in license page resolves its registry asynchronously; let
      // it settle without pumpAndSettle (its spinner animates while loading).
      await _settle(tester, rounds: 8);
      expect(find.byType(LicensePage), findsOneWidget);

      // Leave the license page with its own back affordance.
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await _settle(tester, rounds: 4);
      expect(find.byType(LicensePage), findsNothing);
      expect(find.byKey(_pageKey), findsOneWidget);
    },
  );

  testWidgets('settings-back returns to the previous route', (tester) async {
    await _useLargeSurface(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey('open-settings'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SettingsPage(database: db),
                  ),
                ),
                child: const Text('打开设置'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-settings')));
    await tester.pumpAndSettle();
    expect(find.byKey(_pageKey), findsOneWidget);
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('settings-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(_pageKey), findsNothing);
    expect(find.byKey(const ValueKey('open-settings')), findsOneWidget);
  });

  testWidgets('compact phone width has no overflow and keeps 48px targets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpSettings(tester, db);
    await _settle(tester);
    expect(tester.takeException(), isNull);

    for (final key in <String>[
      'settings-back',
      'reader_settings_font_systemDefault',
      'reader_settings_font_song',
      'reader_settings_font_hei',
      'reader_settings_font_mono',
      'reader_settings_font_size',
      'reader_settings_line_height',
      'reader_settings_paragraph_spacing',
      'reader_settings_page_margin',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
      expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
    }

    // The about section is reachable by scrolling on a short display.
    final license = find.byKey(const ValueKey('reader_settings_licenses'));
    await tester.ensureVisible(license);
    await tester.pump();
    expect(tester.getSize(license).height, greaterThanOrEqualTo(48));
    await tester.tap(license);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(LicensePage), findsOneWidget);
    await _settle(tester, rounds: 8);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings screen syncs system bar icons with the palette', (
    tester,
  ) async {
    await _useLargeSurface(tester);
    await store.saveAppearance(
      const ReaderAppearance(palette: ReaderPaletteChoice.night),
    );

    await _pumpSettings(tester, db);
    await _settle(tester);

    AnnotatedRegion<SystemUiOverlayStyle> bars() =>
        tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        );

    expect(bars().value.statusBarIconBrightness, Brightness.light);
    expect(bars().value.systemNavigationBarIconBrightness, Brightness.light);

    await _tapKey(tester, 'reader_settings_palette_eyeCare');
    await tester.pump();
    expect(bars().value.statusBarIconBrightness, Brightness.dark);
    expect(bars().value.systemNavigationBarIconBrightness, Brightness.dark);

    await _tapKey(tester, 'reader_settings_palette_night');
    await tester.pump();
    expect(bars().value.statusBarIconBrightness, Brightness.light);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

Future<void> _useLargeSurface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1500);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpSettings(WidgetTester tester, AppDatabase db) async {
  await tester.pumpWidget(MaterialApp(home: SettingsPage(database: db)));
  await tester.pump();
}

/// Advances real async work (drift) alongside widget frames.
Future<void> _settle(WidgetTester tester, {int rounds = 5}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String reason,
}) async {
  for (var i = 0; i < 300; i++) {
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail('Timed out waiting for $reason');
}

Future<ReaderAppearance> _readSaved(WidgetTester tester) async {
  final value = await tester.runAsync(() => store.loadAppearance());
  return value!;
}

Future<ReaderAppearance> _waitSaved(
  WidgetTester tester,
  bool Function(ReaderAppearance value) predicate, {
  required String reason,
}) async {
  for (var i = 0; i < 300; i++) {
    final value = await tester.runAsync(() => store.loadAppearance());
    if (value != null && predicate(value)) return value;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail('Timed out waiting for persisted appearance: $reason');
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

Future<void> _dragSlider(WidgetTester tester, String key, Offset offset) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.drag(finder, offset);
  await tester.pump();
}

String _valueText(WidgetTester tester, String key) {
  return tester.widget<Text>(find.byKey(ValueKey(key))).data!;
}

TextStyle _previewStyle(WidgetTester tester) {
  return tester.widget<Text>(find.byKey(_previewTextKey)).style!;
}

Color? _pillColor(WidgetTester tester, String key) {
  final material = tester.widget<Material>(
    find
        .descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(Material),
        )
        .first,
  );
  return material.color;
}
