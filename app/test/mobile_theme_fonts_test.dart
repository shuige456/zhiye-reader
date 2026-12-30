import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/pages/settings_page.dart';
import 'package:reader_app/reading/reader_settings_store.dart';
import 'package:reader_app/theme/app_theme.dart';
import 'package:reader_app/theme/reader_palette.dart';

const _scaffoldKey = ValueKey('settings-page');
const _previewKey = ValueKey('reader_settings_preview_text');

late AppDatabase db;
late ReaderSettingsStore store;

const Map<String, ReaderPaletteChoice> _paletteChoices =
    <String, ReaderPaletteChoice>{
      'day': ReaderPaletteChoice.day,
      'night': ReaderPaletteChoice.night,
      'eyeCare': ReaderPaletteChoice.eyeCare,
    };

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

  group('ReaderTheme.forPalette', () {
    for (final entry in _paletteChoices.entries) {
      final palette = ReaderPalettes.of(entry.value);

      test('${entry.key}: brightness, palette roles and contrasts', () {
        final theme = ReaderTheme.forPalette(palette);
        final scheme = theme.colorScheme;

        expect(
          palette.brightness,
          entry.key == 'night' ? Brightness.dark : Brightness.light,
        );
        expect(theme.brightness, palette.brightness);
        expect(scheme.brightness, palette.brightness);

        // Primary, page and elevated-surface roles come straight from the
        // reader palette, with no M3 purple or white-surface fallback.
        expect(scheme.primary, palette.accent);
        expect(scheme.onPrimary, palette.surface);
        expect(scheme.secondary, palette.accent);
        expect(scheme.tertiary, palette.accent);
        expect(scheme.surface, palette.background);
        expect(scheme.onSurface, palette.ink);
        expect(scheme.surfaceDim, palette.background);
        expect(scheme.surfaceBright, palette.surface);
        expect(scheme.surfaceContainerLowest, palette.background);
        expect(scheme.surfaceContainerLow, palette.surface);
        expect(scheme.surfaceContainer, palette.surface);
        expect(scheme.surfaceContainerHigh, palette.surface);
        expect(scheme.surfaceContainerHighest, palette.surface);
        expect(scheme.onSurfaceVariant, palette.mutedInk);
        expect(scheme.outline, palette.mutedInk);
        expect(scheme.outlineVariant, palette.divider);
        expect(scheme.inverseSurface, palette.ink);
        expect(scheme.onInverseSurface, palette.background);
        expect(scheme.surfaceTint, Colors.transparent);

        expect(theme.scaffoldBackgroundColor, palette.background);
        expect(theme.canvasColor, palette.background);
        expect(theme.cardColor, palette.surface);
        expect(theme.dividerColor, palette.divider);
        expect(theme.primaryColor, palette.accent);
        expect(theme.applyElevationOverlayColor, isFalse);
        expect(theme.dividerTheme.color, palette.divider);
        expect(theme.textSelectionTheme.cursorColor, palette.accent);
        expect(theme.textSelectionTheme.selectionColor, palette.selection);

        // Contrast: body ink on page and elevated surfaces, muted ink on
        // cards/dialogs, accent fills with their surface-colored labels.
        _expectContrast(
          palette.ink,
          palette.background,
          7,
          'ink on background',
        );
        _expectContrast(palette.ink, palette.surface, 7, 'ink on surface');
        _expectContrast(
          palette.mutedInk,
          palette.surface,
          4.5,
          'muted ink on surface',
        );
        _expectContrast(
          palette.accent,
          palette.surface,
          4.5,
          'accent fill / on-accent',
        );
        _expectContrast(
          palette.accent,
          palette.background,
          3,
          'accent on background',
        );
        _expectContrast(scheme.error, palette.surface, 4.5, 'error on surface');
        _expectContrast(
          scheme.outline,
          palette.surface,
          3,
          'control outline on surface',
        );

        // Text roles and component surfaces stay on the palette in every
        // brightness, including modal surfaces.
        expect(theme.textTheme.bodyLarge!.color, palette.ink);
        expect(theme.textTheme.bodySmall!.color, palette.mutedInk);
        expect(theme.textTheme.labelMedium!.color, palette.mutedInk);
        expect(theme.textTheme.displayLarge!.color, palette.ink);
        expect(theme.appBarTheme.backgroundColor, palette.surface);
        expect(theme.appBarTheme.foregroundColor, palette.ink);
        expect(theme.bottomSheetTheme.backgroundColor, palette.surface);
        expect(theme.bottomSheetTheme.modalBackgroundColor, palette.surface);
        expect(theme.bottomSheetTheme.surfaceTintColor, Colors.transparent);
        expect(theme.dialogTheme.backgroundColor, palette.surface);
        expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
        expect(theme.dialogTheme.titleTextStyle!.color, palette.ink);
        expect(theme.dialogTheme.contentTextStyle!.color, palette.ink);
        expect(theme.cardTheme.color, palette.surface);
        expect(theme.inputDecorationTheme.fillColor, palette.surface);
        expect(theme.inputDecorationTheme.labelStyle!.color, palette.mutedInk);
        expect(theme.inputDecorationTheme.hintStyle!.color, palette.mutedInk);
        expect(
          theme.inputDecorationTheme.floatingLabelStyle!.color,
          palette.accent,
        );
        expect(theme.snackBarTheme.backgroundColor, palette.ink);
        expect(theme.snackBarTheme.contentTextStyle!.color, palette.background);
        _expectContrast(
          theme.snackBarTheme.contentTextStyle!.color!,
          theme.snackBarTheme.backgroundColor!,
          7,
          'snackbar content',
        );
        _expectContrast(
          theme.dialogTheme.contentTextStyle!.color!,
          theme.dialogTheme.backgroundColor!,
          7,
          'dialog content',
        );
        _expectContrast(
          theme.inputDecorationTheme.hintStyle!.color!,
          theme.inputDecorationTheme.fillColor!,
          4.5,
          'input hint',
        );
        expect(theme.tooltipTheme.textStyle!.color, palette.background);
        expect(theme.tooltipTheme.decoration is BoxDecoration, isTrue);
        expect(
          (theme.tooltipTheme.decoration! as BoxDecoration).color,
          palette.ink,
        );
      });

      test('${entry.key}: controls use 48dp targets and palette colors', () {
        final theme = ReaderTheme.forPalette(palette);
        expect(theme.useMaterial3, isTrue);
        expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
        expect(theme.visualDensity, VisualDensity.standard);
        expect(
          theme.textButtonTheme.style!.tapTargetSize,
          MaterialTapTargetSize.padded,
        );

        final textButton = theme.textButtonTheme.style!;
        final iconButton = theme.iconButtonTheme.style!;
        final outlinedButton = theme.outlinedButtonTheme.style!;
        final filledButton = theme.filledButtonTheme.style!;
        final segmentedButton = theme.segmentedButtonTheme.style!;

        for (final pair in <String, ButtonStyle>{
          'TextButton': textButton,
          'IconButton': iconButton,
          'OutlinedButton': outlinedButton,
          'FilledButton': filledButton,
          'SegmentedButton': segmentedButton,
        }.entries) {
          final size = pair.value.minimumSize!.resolve(<WidgetState>{})!;
          expect(
            size.width,
            greaterThanOrEqualTo(ReaderTheme.minimumTouchTarget),
            reason: '${pair.key} min width',
          );
          expect(
            size.height,
            greaterThanOrEqualTo(ReaderTheme.minimumTouchTarget),
            reason: '${pair.key} min height',
          );
        }

        expect(
          textButton.foregroundColor!.resolve(<WidgetState>{}),
          palette.ink,
        );
        expect(
          iconButton.foregroundColor!.resolve(<WidgetState>{}),
          palette.ink,
        );
        expect(
          outlinedButton.foregroundColor!.resolve(<WidgetState>{}),
          palette.ink,
        );
        expect(
          outlinedButton.side!.resolve(<WidgetState>{})!.color,
          palette.mutedInk,
        );
        expect(
          filledButton.backgroundColor!.resolve(<WidgetState>{}),
          palette.accent,
        );
        expect(
          filledButton.foregroundColor!.resolve(<WidgetState>{}),
          palette.surface,
        );
        expect(
          segmentedButton.backgroundColor!.resolve(<WidgetState>{}),
          palette.surface,
        );
        expect(
          segmentedButton.foregroundColor!.resolve(<WidgetState>{}),
          palette.ink,
        );
        expect(
          segmentedButton.backgroundColor!.resolve(<WidgetState>{
            WidgetState.selected,
          }),
          palette.accent,
        );
        expect(
          segmentedButton.foregroundColor!.resolve(<WidgetState>{
            WidgetState.selected,
          }),
          palette.surface,
        );

        final slider = theme.sliderTheme;
        expect(slider.activeTrackColor, palette.accent);
        expect(slider.inactiveTrackColor, palette.divider);
        expect(slider.thumbColor, palette.accent);
        expect(slider.trackHeight, 4);
        final overlay = slider.overlayShape! as RoundSliderOverlayShape;
        expect(overlay.overlayRadius, ReaderTheme.minimumTouchTarget / 2);
        final thumb = slider.thumbShape! as RoundSliderThumbShape;
        expect(thumb.enabledThumbRadius, 9);
        expect(slider.valueIndicatorColor, palette.accent);
        expect(slider.valueIndicatorTextStyle!.color, palette.surface);

        final input = theme.inputDecorationTheme;
        expect(input.constraints!.minHeight, ReaderTheme.minimumTouchTarget);
        final focused = input.focusedBorder! as OutlineInputBorder;
        expect(focused.borderSide.color, palette.accent);
        expect(focused.borderSide.width, 2);
        final enabled = input.enabledBorder! as OutlineInputBorder;
        expect(enabled.borderSide.color, palette.mutedInk);
      });
    }

    test('light stays the day theme for existing callers', () {
      final light = ReaderTheme.light;
      expect(light.brightness, Brightness.light);
      expect(light.colorScheme.surface, ReaderPalettes.day.background);
      expect(light.colorScheme.onSurface, ReaderPalettes.day.ink);
      expect(light.colorScheme.primary, ReaderPalettes.day.accent);
      expect(light.scaffoldBackgroundColor, ReaderPalettes.day.background);
      expect(
        light.textButtonTheme.style!.minimumSize!.resolve(<WidgetState>{}),
        const Size(48, 48),
      );
    });

    test('night never falls back to a light ThemeData', () {
      final night = ReaderTheme.forPalette(ReaderPalettes.night);
      final day = ReaderTheme.forPalette(ReaderPalettes.day);
      expect(night.brightness, Brightness.dark);
      expect(night.colorScheme.brightness, Brightness.dark);
      expect(day.brightness, Brightness.light);
      expect(day.colorScheme.brightness, Brightness.light);
      expect(night.colorScheme.surface, isNot(day.colorScheme.surface));
      expect(night.colorScheme.onSurface, isNot(day.colorScheme.onSurface));
      expect(
        night.textTheme.bodyLarge!.color,
        isNot(day.textTheme.bodyLarge!.color),
      );
      expect(
        night.dialogTheme.backgroundColor,
        isNot(day.dialogTheme.backgroundColor),
      );
      expect(night.iconTheme.color, ReaderPalettes.night.ink);
    });
  });

  group('ReaderFontPreset and UI typography', () {
    test('six storage-facing presets keep names, labels and families', () {
      expect(
        ReaderFontPreset.values.map((preset) => preset.name).toList(),
        <String>['systemDefault', 'song', 'hei', 'kai', 'fangSong', 'mono'],
      );
      expect(
        ReaderFontPreset.values.map((preset) => preset.label).toList(),
        <String>['默认', '宋体', '黑体', '楷体', '仿宋', '等宽'],
      );
      expect(
        ReaderFontPreset.values.map((preset) => preset.family).toList(),
        <String?>[null, 'serif', 'sans-serif', null, null, 'monospace'],
      );
      expect(ReaderFontPreset.systemDefault.fallback, kReaderSansFontFallback);
      expect(ReaderFontPreset.hei.fallback, kReaderSansFontFallback);
      expect(ReaderFontPreset.song.fallback, kReaderSerifFontFallback);
      expect(ReaderFontPreset.kai.fallback, kReaderKaiFontFallback);
      expect(ReaderFontPreset.fangSong.fallback, kReaderFangSongFontFallback);
      expect(ReaderFontPreset.mono.fallback, kReaderMonoFontFallback);
      expect(ReaderFontPreset.values.first, ReaderFontPreset.systemDefault);
    });

    test('fallback chains name installed CJK families before generics', () {
      expect(
        kReaderSansFontFallback,
        containsAllInOrder(<String>[
          'Noto Sans CJK SC',
          'Noto Sans SC',
          'Source Han Sans SC',
          'Source Han Sans CN',
          'Droid Sans Fallback',
          'sans-serif',
        ]),
      );
      expect(
        kReaderSerifFontFallback,
        containsAllInOrder(<String>[
          'Noto Serif CJK SC',
          'Noto Serif SC',
          'Source Han Serif SC',
          'Source Han Serif CN',
          'serif',
        ]),
      );
      expect(
        kReaderMonoFontFallback,
        containsAllInOrder(<String>[
          'Noto Sans Mono CJK SC',
          'Noto Sans CJK SC',
          'Source Han Sans SC',
          'Droid Sans Fallback',
          'monospace',
        ]),
      );
      for (final chain in <List<String>>[
        kReaderSansFontFallback,
        kReaderSerifFontFallback,
        kReaderMonoFontFallback,
      ]) {
        expect(chain, isNotEmpty);
        expect(chain.last, anyOf('sans-serif', 'serif', 'monospace'));
        expect(
          chain.toSet().length,
          chain.length,
          reason: 'no duplicate family',
        );
        expect(chain.every((family) => family.trim().isNotEmpty), isTrue);
      }
    });

    test(
      'Material text styles and button labels carry the UI fallback chain',
      () {
        expect(ReaderTheme.uiFontFallback, kReaderSansFontFallback);
        for (final choice in ReaderPaletteChoice.values) {
          final palette = ReaderPalettes.of(choice);
          final theme = ReaderTheme.forPalette(palette);
          final styles = <String, TextStyle?>{
            'displayLarge': theme.textTheme.displayLarge,
            'displayMedium': theme.textTheme.displayMedium,
            'displaySmall': theme.textTheme.displaySmall,
            'headlineLarge': theme.textTheme.headlineLarge,
            'headlineMedium': theme.textTheme.headlineMedium,
            'headlineSmall': theme.textTheme.headlineSmall,
            'titleLarge': theme.textTheme.titleLarge,
            'titleMedium': theme.textTheme.titleMedium,
            'titleSmall': theme.textTheme.titleSmall,
            'bodyLarge': theme.textTheme.bodyLarge,
            'bodyMedium': theme.textTheme.bodyMedium,
            'bodySmall': theme.textTheme.bodySmall,
            'labelLarge': theme.textTheme.labelLarge,
            'labelMedium': theme.textTheme.labelMedium,
            'labelSmall': theme.textTheme.labelSmall,
          };
          for (final entry in styles.entries) {
            expect(
              entry.value,
              isNotNull,
              reason: '${choice.name} ${entry.key}',
            );
            expect(
              entry.value!.fontFamilyFallback,
              ReaderTheme.uiFontFallback,
              reason: '${choice.name} ${entry.key}',
            );
            // material_ui 1.14 applies text geometry during localization;
            // MaterialApp merges it with these localized colors and fallbacks.
            expect(
              entry.value!.color,
              anyOf(palette.ink, palette.mutedInk),
              reason: '${choice.name} ${entry.key}',
            );
          }
          for (final style in <ButtonStyle>[
            theme.textButtonTheme.style!,
            theme.outlinedButtonTheme.style!,
            theme.filledButtonTheme.style!,
            theme.segmentedButtonTheme.style!,
          ]) {
            expect(
              style.textStyle!.resolve(<WidgetState>{})!.fontFamilyFallback,
              ReaderTheme.uiFontFallback,
            );
          }
        }
      },
    );

    test('limits, defaults and four slider ranges stay in range', () {
      expect(ReaderSettingsLimits.minFontSize, 12);
      expect(ReaderSettingsLimits.maxFontSize, 36);
      expect(ReaderSettingsLimits.minLineHeight, 1.2);
      expect(ReaderSettingsLimits.maxLineHeight, 2.4);
      expect(ReaderSettingsLimits.minParagraphSpacing, 0);
      expect(ReaderSettingsLimits.maxParagraphSpacing, 32);
      expect(ReaderSettingsLimits.minPageMargin, 8);
      expect(ReaderSettingsLimits.maxPageMargin, 48);

      const appearance = ReaderAppearance();
      expect(appearance.font, ReaderFontPreset.systemDefault);
      expect(appearance.fontSize, 18);
      expect(appearance.lineHeight, 1.7);
      expect(appearance.paragraphSpacing, 12);
      expect(appearance.pageMargin, 24);
      expect(appearance.palette, ReaderPaletteChoice.auto);
      expect(appearance.accent, ReaderAccentChoice.brand);
      expect(appearance.mode, ReaderViewMode.paged);
    });
  });

  group('Settings page follows the reader palette', () {
    for (final entry in _paletteChoices.entries) {
      testWidgets(
        '${entry.key}: background, text, container and Material theme',
        (tester) async {
          await _useLargeSurface(tester);
          final palette = ReaderPalettes.resolve(
            ReaderAppearance(palette: entry.value),
            platformBrightness: Brightness.light,
          );
          await _pumpSettings(
            tester,
            appearance: ReaderAppearance(palette: entry.value),
          );

          final scaffold = tester.widget<Scaffold>(find.byKey(_scaffoldKey));
          expect(scaffold.backgroundColor, palette.background);

          final theme = Theme.of(tester.element(find.byKey(_scaffoldKey)));
          expect(theme.brightness, palette.brightness);
          expect(theme.colorScheme.primary, palette.accent);
          expect(theme.colorScheme.onPrimary, palette.surface);
          expect(theme.colorScheme.surface, palette.background);
          expect(theme.colorScheme.onSurface, palette.ink);
          expect(theme.scaffoldBackgroundColor, palette.background);

          final title = tester.widget<Text>(
            find.byKey(const ValueKey('settings-title')),
          );
          expect(title.style!.color, palette.ink);
          final preview = tester.widget<Text>(find.byKey(_previewKey));
          expect(preview.style!.color, palette.ink);
          final note = tester.widget<Text>(
            find.byKey(const ValueKey('reader_settings_storage_note')),
          );
          expect(note.style!.color, palette.mutedInk);

          final typographySection = tester.widget<Container>(
            find.byKey(const ValueKey('settings_section_typography')),
          );
          final decoration = typographySection.decoration! as BoxDecoration;
          expect(decoration.color, palette.surface);
          expect(decoration.border!.top.color, palette.divider);

          final selectedKey = 'reader_settings_palette_${entry.key}';
          final selectedMaterial = tester.widget<Material>(
            find
                .descendant(
                  of: find.byKey(ValueKey(selectedKey)),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(selectedMaterial.color, palette.accent);

          final sliderContext = tester.element(
            find.byKey(const ValueKey('reader_settings_font_size')),
          );
          final sliderTheme = SliderTheme.of(sliderContext);
          expect(sliderTheme.thumbColor, palette.accent);
          expect(sliderTheme.activeTrackColor, palette.accent);
          expect(sliderTheme.inactiveTrackColor, palette.divider);
          expect(
            (sliderTheme.overlayShape! as RoundSliderOverlayShape)
                .overlayRadius,
            ReaderTheme.minimumTouchTarget / 2,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'switching day/night/eye-care updates the Material theme immediately',
      (tester) async {
        await _useLargeSurface(tester);
        await _pumpSettings(tester);

        ThemeData pageTheme() =>
            Theme.of(tester.element(find.byKey(_scaffoldKey)));
        expect(pageTheme().brightness, Brightness.light);
        expect(
          pageTheme().colorScheme.surface,
          ReaderPalettes.pureWhite.background,
        );

        await _tapKey(tester, 'reader_settings_palette_night');
        await _settle(tester);
        expect(pageTheme().brightness, Brightness.dark);
        expect(
          pageTheme().colorScheme.surface,
          ReaderPalettes.night.background,
        );
        expect(pageTheme().colorScheme.onSurface, ReaderPalettes.night.ink);
        expect(pageTheme().colorScheme.primary, ReaderPalettes.night.accent);
        expect(
          tester.widget<Text>(find.byKey(_previewKey)).style!.color,
          ReaderPalettes.night.ink,
        );
        expect(
          tester.widget<Scaffold>(find.byKey(_scaffoldKey)).backgroundColor,
          ReaderPalettes.night.background,
        );

        await _tapKey(tester, 'reader_settings_palette_eyeCare');
        await _settle(tester);
        expect(pageTheme().brightness, Brightness.light);
        expect(
          pageTheme().colorScheme.surface,
          ReaderPalettes.eyeCare.background,
        );
        expect(pageTheme().colorScheme.onSurface, ReaderPalettes.eyeCare.ink);
        expect(
          tester.widget<Text>(find.byKey(_previewKey)).style!.color,
          ReaderPalettes.eyeCare.ink,
        );
        expect(
          tester.widget<Scaffold>(find.byKey(_scaffoldKey)).backgroundColor,
          ReaderPalettes.eyeCare.background,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'four sliders, pills and back control keep limits and 48dp targets',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await _pumpSettings(
          tester,
          appearance: const ReaderAppearance(
            palette: ReaderPaletteChoice.night,
          ),
        );

        final ranges = <String, (double, double)>{
          'reader_settings_font_size': (12, 36),
          'reader_settings_line_height': (1.2, 2.4),
          'reader_settings_paragraph_spacing': (0, 32),
          'reader_settings_page_margin': (8, 48),
        };
        for (final entry in ranges.entries) {
          final sliderFinder = find.byKey(ValueKey(entry.key));
          final slider = tester.widget<Slider>(sliderFinder);
          expect(slider.min, entry.value.$1, reason: entry.key);
          expect(slider.max, entry.value.$2, reason: entry.key);
          expect(slider.divisions, isNotNull, reason: entry.key);
          expect(slider.onChanged, isNotNull, reason: entry.key);
          final sliderTheme = SliderTheme.of(tester.element(sliderFinder));
          expect(sliderTheme.thumbColor, ReaderPalettes.night.accent);
          expect(sliderTheme.trackHeight, 3, reason: 'compact settings slider');
        }

        for (final key in <String>[
          'settings-back',
          'reader_settings_font_systemDefault',
          'reader_settings_font_song',
          'reader_settings_font_hei',
          'reader_settings_font_mono',
          'reader_settings_paragraph_spacing',
          'reader_settings_page_margin',
        ]) {
          final size = tester.getSize(find.byKey(ValueKey(key)));
          expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
          expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('320dp screen with 1.3x system text scale has no overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await _pumpSettings(tester, textScale: 1.3);
      expect(tester.takeException(), isNull);
      for (final key in <String>[
        'reader_settings_font_systemDefault',
        'reader_settings_font_song',
        'reader_settings_font_hei',
        'reader_settings_font_mono',
        'reader_settings_palette_night',
        'reader_settings_mode_paged',
      ]) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.height, greaterThanOrEqualTo(48), reason: '$key height');
        expect(size.width, greaterThanOrEqualTo(48), reason: '$key width');
      }
      final license = find.byKey(const ValueKey('reader_settings_licenses'));
      await tester.ensureVisible(license);
      await tester.pump();
      expect(tester.getSize(license).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    });

    testWidgets('about note states both books/ copies and reader.sqlite', (
      tester,
    ) async {
      await _useLargeSurface(tester);
      await _pumpSettings(tester);
      final note = tester
          .widget<Text>(
            find.byKey(const ValueKey('reader_settings_storage_note')),
          )
          .data!;
      expect(note, contains('books/'));
      expect(note, contains('reader.sqlite'));
      expect(note, contains('本机'));
      expect(note, contains('导入'));
      expect(note, contains('元数据'));
      expect(note, contains('书签'));
      expect(note, contains('高亮'));
      // The old claim that everything lives in reader.sqlite alone is gone.
      expect(note, isNot(contains('只保存在')));

      final licenseButton = tester.widget<TextButton>(
        find.byKey(const ValueKey('reader_settings_licenses')),
      );
      expect(licenseButton.onPressed, isNotNull);
      expect(find.text('开源许可'), findsOneWidget);
    });

    testWidgets('license route inherits the night theme and names the app', (
      tester,
    ) async {
      await _useLargeSurface(tester);
      await _pumpSettings(
        tester,
        appearance: const ReaderAppearance(palette: ReaderPaletteChoice.night),
      );

      final license = find.byKey(const ValueKey('reader_settings_licenses'));
      await tester.ensureVisible(license);
      await tester.pump();
      expect(tester.getSize(license).height, greaterThanOrEqualTo(48));
      await tester.tap(license);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      final licenseFinder = find.byType(LicensePage);
      expect(licenseFinder, findsOneWidget);
      final page = tester.widget<LicensePage>(licenseFinder);
      expect(page.applicationName, '纸页阅读');
      expect(page.applicationVersion, kReaderAppVersion);

      final routeTheme = Theme.of(tester.element(licenseFinder));
      expect(routeTheme.brightness, Brightness.dark);
      expect(routeTheme.colorScheme.surface, ReaderPalettes.night.background);
      expect(routeTheme.colorScheme.onSurface, ReaderPalettes.night.ink);
      expect(
        routeTheme.scaffoldBackgroundColor,
        ReaderPalettes.night.background,
      );

      await _settle(tester, rounds: 8);
      expect(tester.takeException(), isNull);
    });
  });
}

void _expectContrast(
  Color foreground,
  Color background,
  double minimum,
  String reason,
) {
  final double a = foreground.computeLuminance();
  final double b = background.computeLuminance();
  final double lighter = a > b ? a : b;
  final double darker = a > b ? b : a;
  final double ratio = (lighter + 0.05) / (darker + 0.05);
  expect(
    ratio,
    greaterThanOrEqualTo(minimum),
    reason:
        '$reason contrast ${ratio.toStringAsFixed(2)}:1 (minimum $minimum:1)',
  );
}

Future<void> _useLargeSurface(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 1500);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpSettings(
  WidgetTester tester, {
  ReaderAppearance appearance = const ReaderAppearance(),
  double textScale = 1.0,
}) async {
  await tester.runAsync(() => store.saveAppearance(appearance));
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) {
        if (textScale == 1.0) return child!;
        return MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        );
      },
      home: SettingsPage(database: db),
    ),
  );
  await tester.pump();
  await _settle(tester);
}

/// Advances real async work (drift) alongside widget frames.
Future<void> _settle(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
}

Future<void> _tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}
