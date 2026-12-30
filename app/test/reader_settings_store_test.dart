import 'dart:convert';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/reading/reader_settings_store.dart';

void main() {
  late AppDatabase db;
  late ReaderSettingsStore store;

  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = ReaderSettingsStore(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> writeRaw(String valueJson) {
    return db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: ReaderSettingsStore.appearanceKey,
            valueJson: valueJson,
          ),
        );
  }

  test('returns the default appearance when nothing was saved', () async {
    final loaded = await store.loadAppearance();

    expect(loaded, const ReaderAppearance());
    expect(await db.select(db.settings).get(), isEmpty);
  });

  test(
    'round-trips every appearance field through the setting table',
    () async {
      const appearance = ReaderAppearance(
        font: ReaderFontPreset.song,
        fontSize: 23,
        lineHeight: 2.0,
        paragraphSpacing: 20,
        pageMargin: 34,
        palette: ReaderPaletteChoice.night,
        mode: ReaderViewMode.scroll,
      );

      await store.saveAppearance(appearance);

      // A new store instance must read what the previous one wrote.
      final reloaded = await ReaderSettingsStore(db).loadAppearance();
      expect(reloaded, appearance);

      final rows = await db.select(db.settings).get();
      expect(rows, hasLength(1));
      expect(rows.single.key, 'reader.appearance');
      expect(rows.single.key, ReaderSettingsStore.appearanceKey);
      final decoded = jsonDecode(rows.single.valueJson);
      expect(decoded, isA<Map<String, dynamic>>());
      expect(decoded, containsPair('font', 'song'));
      expect(decoded, containsPair('palette', 'night'));
      expect(decoded, containsPair('mode', 'scroll'));
    },
  );

  test('second save overwrites the single keyed row', () async {
    await store.saveAppearance(
      const ReaderAppearance(font: ReaderFontPreset.song, fontSize: 24),
    );
    const updated = ReaderAppearance(
      font: ReaderFontPreset.mono,
      fontSize: 15,
      palette: ReaderPaletteChoice.eyeCare,
      mode: ReaderViewMode.scroll,
    );
    await store.saveAppearance(updated);

    final rows = await db.select(db.settings).get();
    expect(rows, hasLength(1));
    expect(await store.loadAppearance(), updated);
  });

  test('persists each built-in font preset', () async {
    for (final font in ReaderFontPreset.values) {
      await store.saveAppearance(ReaderAppearance(font: font));
      expect((await store.loadAppearance()).font, font);
    }
  });

  test('persists each palette and paging mode', () async {
    for (final palette in ReaderPaletteChoice.values) {
      await store.saveAppearance(ReaderAppearance(palette: palette));
      expect((await store.loadAppearance()).palette, palette);
    }
    for (final mode in ReaderViewMode.values) {
      await store.saveAppearance(ReaderAppearance(mode: mode));
      expect((await store.loadAppearance()).mode, mode);
    }
  });

  test('corrupt JSON falls back to defaults without throwing', () async {
    for (final raw in [
      'not json',
      '{',
      '[1, 2, 3]',
      '"text"',
      '42',
      'null',
      'true',
      '   ',
    ]) {
      await writeRaw(raw);
      expect(
        await store.loadAppearance(),
        const ReaderAppearance(),
        reason: 'payload: $raw',
      );
    }
    // The setting table rejects empty values, but the decoder itself is
    // tolerant of them too.
    expect(ReaderSettingsStore.decodeAppearance(''), const ReaderAppearance());
  });

  test('unknown or mistyped fields fall back independently', () async {
    await writeRaw(
      jsonEncode({
        'font': 'comic-sans',
        'fontSize': 'large',
        'lineHeight': 2.0,
        'paragraphSpacing': null,
        'pageMargin': 30,
        'palette': 'sepia',
        'mode': 'flip',
        // Legacy or future keys must be ignored, never fail the load.
        'theme': 'paper',
        'futureOption': true,
      }),
    );

    expect(
      await store.loadAppearance(),
      const ReaderAppearance(lineHeight: 2.0, pageMargin: 30),
    );
  });

  test('out-of-range stored numbers fall back to defaults', () async {
    await writeRaw(
      jsonEncode({
        'fontSize': 400,
        'lineHeight': 0.1,
        'paragraphSpacing': -4,
        'pageMargin': 500,
        'font': 'hei',
      }),
    );

    expect(
      await store.loadAppearance(),
      const ReaderAppearance(font: ReaderFontPreset.hei),
    );
  });

  test('save normalizes out-of-range values before writing', () async {
    await store.saveAppearance(
      const ReaderAppearance(
        fontSize: 900,
        lineHeight: -1,
        paragraphSpacing: double.nan,
        pageMargin: double.infinity,
        palette: ReaderPaletteChoice.eyeCare,
      ),
    );

    expect(
      await store.loadAppearance(),
      const ReaderAppearance(palette: ReaderPaletteChoice.eyeCare),
    );
    final rows = await db.select(db.settings).get();
    expect(rows.single.valueJson, isNot(contains('NaN')));
    expect(rows.single.valueJson, isNot(contains('Infinity')));
  });

  test('ignores unrelated setting rows', () async {
    await db
        .into(db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: 'other.key',
            valueJson: '{"fontSize": 30}',
          ),
        );

    expect(await store.loadAppearance(), const ReaderAppearance());
    final rows = await db.select(db.settings).get();
    expect(rows.single.key, 'other.key');
  });

  test('decodeAppearance accepts integral JSON numbers', () {
    const raw =
        '{"fontSize": 22, "lineHeight": 2, "paragraphSpacing": 10, '
        '"pageMargin": 16, "font": "kai"}';

    expect(
      ReaderSettingsStore.decodeAppearance(raw),
      const ReaderAppearance(
        font: ReaderFontPreset.kai,
        fontSize: 22,
        lineHeight: 2,
        paragraphSpacing: 10,
        pageMargin: 16,
      ),
    );
  });

  test('boundary values are preserved', () async {
    const edges = ReaderAppearance(
      font: ReaderFontPreset.hei,
      fontSize: ReaderSettingsLimits.maxFontSize,
      lineHeight: ReaderSettingsLimits.minLineHeight,
      paragraphSpacing: ReaderSettingsLimits.maxParagraphSpacing,
      pageMargin: ReaderSettingsLimits.minPageMargin,
      palette: ReaderPaletteChoice.eyeCare,
      mode: ReaderViewMode.scroll,
    );
    await store.saveAppearance(edges);
    expect(await store.loadAppearance(), edges);
  });
}
