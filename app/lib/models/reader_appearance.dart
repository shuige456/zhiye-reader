/// Best-effort Chinese fallback chain for sans-serif text on Android.
///
/// The reader ships no font assets and downloads nothing: every entry is
/// resolved from fonts already installed on the device. Unknown family names
/// are skipped by the platform font resolver, and the generic `sans-serif`
/// entry at the end keeps Latin text on the system default.
const List<String> kReaderSansFontFallback = <String>[
  'Noto Sans CJK SC',
  'Noto Sans SC',
  'Source Han Sans SC',
  'Source Han Sans CN',
  'HarmonyOS Sans SC',
  'MiSans',
  'OPPOSans',
  'vivo Sans',
  'PingFang SC',
  'Droid Sans Fallback',
  'sans-serif',
];

/// Best-effort Chinese serif fallback chain. Many Android builds do not ship
/// a serif CJK face; in that case the resolver moves on to the next installed
/// family instead of drawing missing-glyph boxes.
const List<String> kReaderSerifFontFallback = <String>[
  'Noto Serif CJK SC',
  'Noto Serif SC',
  'Source Han Serif SC',
  'Source Han Serif CN',
  'Songti SC',
  'STSong',
  'serif',
];

/// Best-effort CJK fallback for monospaced text: Latin stays in the platform
/// `monospace` face while Chinese uses whichever installed CJK face covers it.
const List<String> kReaderMonoFontFallback = <String>[
  'Noto Sans Mono CJK SC',
  'Noto Sans CJK SC',
  'Noto Sans SC',
  'Source Han Sans SC',
  'Source Han Sans CN',
  'Droid Sans Fallback',
  'sans-serif',
  'monospace',
];

/// 楷体、仿宋等书写感更强的中文系统字体链。Android AOSP 通常只保证
/// Noto Sans/Serif；缺失的族会被解析器跳过，最终回退到宋体风格，不会缺字。
const List<String> kReaderKaiFontFallback = <String>[
  'KaiTi',
  'KaiTi_GB2312',
  'STKaiti',
  'Kaiti SC',
  'AR PL UKai CN',
  'Noto Serif CJK SC',
  'Source Han Serif SC',
  'serif',
];

const List<String> kReaderFangSongFontFallback = <String>[
  'FangSong',
  'FangSong_GB2312',
  'STFangsong',
  'Noto Serif CJK SC',
  'Source Han Serif SC',
  'serif',
];

/// Built-in text faces. The default leaves the Latin platform choice to
/// Flutter while supplying a Chinese fallback chain; the other entries pair a
/// platform generic family with installed CJK faces. No font download or
/// bundled asset is required, so results vary with the fonts an OEM ROM ships.
enum ReaderFontPreset {
  systemDefault('默认', null, kReaderSansFontFallback),
  song('宋体', 'serif', kReaderSerifFontFallback),
  hei('黑体', 'sans-serif', kReaderSansFontFallback),
  kai('楷体', null, kReaderKaiFontFallback),
  fangSong('仿宋', null, kReaderFangSongFontFallback),
  mono('等宽', 'monospace', kReaderMonoFontFallback);

  const ReaderFontPreset(this.label, this.family, this.fallback);

  final String label;
  final String? family;
  final List<String>? fallback;
}

/// Page presentation modes share the same anchor and chapter cache.
enum ReaderViewMode { paged, scroll }

/// [auto] follows the phone's light/dark mode (pure white by day, night after
/// sunset). [pureWhite], [day], [eyeCare] and [night] are explicit overrides.
/// Existing stored values keep their original names.
enum ReaderPaletteChoice { auto, pureWhite, day, eyeCare, night }

/// Low-saturation accent families. [brand] uses the app's warm base accent;
/// [system] optionally follows the Android wallpaper accent and is toned down
/// before use so it never becomes a loud spot colour.
enum ReaderAccentChoice { brand, mist, moss, clay, system }

/// The reader-owned typography values. Every dimension uses logical pixels;
/// [lineHeight] is a multiplier, matching Flutter's TextStyle.height.
class ReaderAppearance {
  const ReaderAppearance({
    this.font = ReaderFontPreset.systemDefault,
    this.fontSize = 18,
    this.lineHeight = 1.7,
    this.paragraphSpacing = 12,
    this.pageMargin = 24,
    this.palette = ReaderPaletteChoice.auto,
    this.mode = ReaderViewMode.paged,
    this.accent = ReaderAccentChoice.brand,
    this.customFontFamily,
    this.customFontLabel,
  });

  final ReaderFontPreset font;
  final double fontSize;
  final double lineHeight;
  final double paragraphSpacing;
  final double pageMargin;
  final ReaderPaletteChoice palette;
  final ReaderViewMode mode;
  final ReaderAccentChoice accent;

  /// Runtime family registered by `FontLoader` for an imported local font.
  /// When present it takes precedence over [font]. Missing font files should
  /// be dropped by the settings loader so the UI never paints missing glyphs.
  final String? customFontFamily;
  final String? customFontLabel;

  String get effectiveFontLabel =>
      customFontFamily != null ? (customFontLabel ?? '本地字体') : font.label;

  String? get effectiveFontFamily => customFontFamily ?? font.family;
  List<String>? get effectiveFontFallback =>
      customFontFamily != null ? kReaderSansFontFallback : font.fallback;

  ReaderAppearance copyWith({
    ReaderFontPreset? font,
    double? fontSize,
    double? lineHeight,
    double? paragraphSpacing,
    double? pageMargin,
    ReaderPaletteChoice? palette,
    ReaderViewMode? mode,
    ReaderAccentChoice? accent,
    String? customFontFamily,
    String? customFontLabel,
    bool clearCustomFont = false,
  }) {
    return ReaderAppearance(
      font: font ?? this.font,
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      paragraphSpacing: paragraphSpacing ?? this.paragraphSpacing,
      pageMargin: pageMargin ?? this.pageMargin,
      palette: palette ?? this.palette,
      mode: mode ?? this.mode,
      accent: accent ?? this.accent,
      customFontFamily: clearCustomFont
          ? null
          : (customFontFamily ?? this.customFontFamily),
      customFontLabel: clearCustomFont
          ? null
          : (customFontLabel ?? this.customFontLabel),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ReaderAppearance &&
        other.font == font &&
        other.fontSize == fontSize &&
        other.lineHeight == lineHeight &&
        other.paragraphSpacing == paragraphSpacing &&
        other.pageMargin == pageMargin &&
        other.palette == palette &&
        other.mode == mode &&
        other.accent == accent &&
        other.customFontFamily == customFontFamily &&
        other.customFontLabel == customFontLabel;
  }

  @override
  int get hashCode => Object.hash(
    font,
    fontSize,
    lineHeight,
    paragraphSpacing,
    pageMargin,
    palette,
    mode,
    accent,
    customFontFamily,
    customFontLabel,
  );
}
