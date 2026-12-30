import 'dart:convert';

import '../data/app_database.dart';
import '../models/reader_appearance.dart';

/// Bounds shared by the settings sliders and by stored-value validation.
abstract final class ReaderSettingsLimits {
  static const double minFontSize = 12;
  static const double maxFontSize = 36;
  static const double minLineHeight = 1.2;
  static const double maxLineHeight = 2.4;
  static const double minParagraphSpacing = 0;
  static const double maxParagraphSpacing = 32;
  static const double minPageMargin = 8;
  static const double maxPageMargin = 48;
}

/// Persists [ReaderAppearance] in the `setting` table under
/// [appearanceKey]. The payload is self-describing JSON; corrupt, missing or
/// out-of-range fields never throw and fall back to the default appearance.
class ReaderSettingsStore {
  ReaderSettingsStore(this._db);

  static const String appearanceKey = 'reader.appearance';
  static const String onboardingKey = 'reader.onboarding.completed';
  static const int _schemaVersion = 1;

  final AppDatabase _db;

  /// Returns the saved appearance, or the default appearance when the key is
  /// absent or its stored JSON cannot be used.
  Future<ReaderAppearance> loadAppearance() async {
    final row = await (_db.select(
      _db.settings,
    )..where((table) => table.key.equals(appearanceKey))).getSingleOrNull();
    if (row == null) return const ReaderAppearance();
    return decodeAppearance(row.valueJson);
  }

  /// Upserts the single [appearanceKey] row. Values outside the supported
  /// bounds (including non-finite numbers) are replaced by their defaults
  /// before writing, so the stored JSON is always loadable.
  Future<void> saveAppearance(ReaderAppearance appearance) async {
    final normalized = _normalize(appearance);
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(
            key: appearanceKey,
            valueJson: jsonEncode(_encode(normalized)),
          ),
        );
  }

  /// Whether the one-time welcome/typography tour has been confirmed.
  Future<bool> onboardingCompleted() async {
    final row = await (_db.select(
      _db.settings,
    )..where((table) => table.key.equals(onboardingKey))).getSingleOrNull();
    return row?.valueJson == 'true';
  }

  Future<void> markOnboardingCompleted() async {
    await _db
        .into(_db.settings)
        .insertOnConflictUpdate(
          SettingsCompanion.insert(key: onboardingKey, valueJson: 'true'),
        );
  }

  /// Tolerant JSON decoding: every field is validated independently.
  static ReaderAppearance decodeAppearance(String valueJson) {
    final Object? decoded;
    try {
      decoded = jsonDecode(valueJson);
    } on FormatException {
      return const ReaderAppearance();
    }
    if (decoded is! Map) return const ReaderAppearance();

    const defaults = ReaderAppearance();
    return ReaderAppearance(
      font: _enumByName(
        decoded['font'],
        ReaderFontPreset.values,
        defaults.font,
      ),
      fontSize: _readDouble(
        decoded['fontSize'],
        ReaderSettingsLimits.minFontSize,
        ReaderSettingsLimits.maxFontSize,
        defaults.fontSize,
      ),
      lineHeight: _readDouble(
        decoded['lineHeight'],
        ReaderSettingsLimits.minLineHeight,
        ReaderSettingsLimits.maxLineHeight,
        defaults.lineHeight,
      ),
      paragraphSpacing: _readDouble(
        decoded['paragraphSpacing'],
        ReaderSettingsLimits.minParagraphSpacing,
        ReaderSettingsLimits.maxParagraphSpacing,
        defaults.paragraphSpacing,
      ),
      pageMargin: _readDouble(
        decoded['pageMargin'],
        ReaderSettingsLimits.minPageMargin,
        ReaderSettingsLimits.maxPageMargin,
        defaults.pageMargin,
      ),
      palette: _enumByName(
        decoded['palette'],
        ReaderPaletteChoice.values,
        defaults.palette,
      ),
      mode: _enumByName(decoded['mode'], ReaderViewMode.values, defaults.mode),
      accent: _enumByName(
        decoded['accent'],
        ReaderAccentChoice.values,
        defaults.accent,
      ),
      customFontFamily: _readNonEmptyString(decoded['customFontFamily']),
      customFontLabel: _readNonEmptyString(decoded['customFontLabel']),
    );
  }

  static Map<String, Object?> _encode(ReaderAppearance appearance) {
    return <String, Object?>{
      'version': _schemaVersion,
      'font': appearance.font.name,
      'fontSize': appearance.fontSize,
      'lineHeight': appearance.lineHeight,
      'paragraphSpacing': appearance.paragraphSpacing,
      'pageMargin': appearance.pageMargin,
      'palette': appearance.palette.name,
      'mode': appearance.mode.name,
      'accent': appearance.accent.name,
      'customFontFamily': appearance.customFontFamily,
      'customFontLabel': appearance.customFontLabel,
    };
  }

  static ReaderAppearance _normalize(ReaderAppearance appearance) {
    const defaults = ReaderAppearance();
    return ReaderAppearance(
      font: appearance.font,
      fontSize:
          _inRange(
            appearance.fontSize,
            ReaderSettingsLimits.minFontSize,
            ReaderSettingsLimits.maxFontSize,
          )
          ? appearance.fontSize
          : defaults.fontSize,
      lineHeight:
          _inRange(
            appearance.lineHeight,
            ReaderSettingsLimits.minLineHeight,
            ReaderSettingsLimits.maxLineHeight,
          )
          ? appearance.lineHeight
          : defaults.lineHeight,
      paragraphSpacing:
          _inRange(
            appearance.paragraphSpacing,
            ReaderSettingsLimits.minParagraphSpacing,
            ReaderSettingsLimits.maxParagraphSpacing,
          )
          ? appearance.paragraphSpacing
          : defaults.paragraphSpacing,
      pageMargin:
          _inRange(
            appearance.pageMargin,
            ReaderSettingsLimits.minPageMargin,
            ReaderSettingsLimits.maxPageMargin,
          )
          ? appearance.pageMargin
          : defaults.pageMargin,
      palette: appearance.palette,
      mode: appearance.mode,
      accent: appearance.accent,
      customFontFamily: appearance.customFontFamily,
      customFontLabel: appearance.customFontLabel,
    );
  }

  static bool _inRange(double value, double min, double max) {
    return value.isFinite && value >= min && value <= max;
  }

  static double _readDouble(
    Object? raw,
    double min,
    double max,
    double fallback,
  ) {
    if (raw is! num) return fallback;
    final value = raw.toDouble();
    if (!_inRange(value, min, max)) return fallback;
    return value;
  }

  static String? _readNonEmptyString(Object? raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty || trimmed.length > 256 ? null : trimmed;
  }

  static T _enumByName<T extends Enum>(
    Object? raw,
    List<T> values,
    T fallback,
  ) {
    if (raw is! String) return fallback;
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return fallback;
  }
}
