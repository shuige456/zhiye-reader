import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import '../models/reader_appearance.dart';

/// Colors consumed by the text reading surface. The three palettes are kept
/// in one place so appearance changes repaint body, toolbar and sheets with
/// the same values when those surfaces are added.
class ReaderPalette {
  const ReaderPalette({
    required this.background,
    required this.surface,
    required this.ink,
    required this.mutedInk,
    required this.accent,
    required this.divider,
    required this.selection,
    this.brightness = Brightness.light,
  });

  final Color background;
  final Color surface;
  final Color ink;
  final Color mutedInk;
  final Color accent;
  final Color divider;
  final Color selection;

  /// Drives the Material [Brightness] of the theme built for this palette.
  /// Defaults to light for source compatibility; the night palette opts in.
  final Brightness brightness;

  ReaderPalette copyWith({Color? accent, Color? selection}) {
    return ReaderPalette(
      background: background,
      surface: surface,
      ink: ink,
      mutedInk: mutedInk,
      accent: accent ?? this.accent,
      divider: divider,
      selection: selection ?? this.selection,
      brightness: brightness,
    );
  }
}

abstract final class ReaderPalettes {
  static const ReaderPalette day = ReaderPalette(
    background: Color(0xFFF6F1E8),
    surface: Color(0xFFFFFDF8),
    ink: Color(0xFF24211C),
    mutedInk: Color(0xFF6E665B),
    accent: Color(0xFF7A4E2D),
    divider: Color(0xFFDDD3C4),
    selection: Color(0x557A4E2D),
  );

  static const ReaderPalette night = ReaderPalette(
    background: Color(0xFF171512),
    surface: Color(0xFF23201B),
    ink: Color(0xFFD8D0C2),
    mutedInk: Color(0xFF978E80),
    accent: Color(0xFFC39365),
    divider: Color(0xFF3B352D),
    selection: Color(0x66C39365),
    brightness: Brightness.dark,
  );

  static const ReaderPalette eyeCare = ReaderPalette(
    background: Color(0xFFDDE8D4),
    surface: Color(0xFFEEF5E8),
    ink: Color(0xFF203024),
    mutedInk: Color(0xFF5F6F61),
    accent: Color(0xFF426346),
    divider: Color(0xFFBDCEB4),
    selection: Color(0x55426346),
  );

  static const ReaderPalette pureWhite = ReaderPalette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF8F8F6),
    ink: Color(0xFF1D1C1A),
    mutedInk: Color(0xFF66635E),
    accent: Color(0xFF756251),
    divider: Color(0xFFE7E3DC),
    selection: Color(0x40756251),
  );

  static ReaderPalette of(ReaderPaletteChoice choice) {
    return _resolveChoice(
      choice,
      PlatformDispatcher.instance.platformBrightness,
    );
  }

  static ReaderPalette _resolveChoice(
    ReaderPaletteChoice choice,
    Brightness platformBrightness,
  ) {
    return switch (choice) {
      ReaderPaletteChoice.auto =>
        platformBrightness == Brightness.dark ? night : pureWhite,
      ReaderPaletteChoice.pureWhite => pureWhite,
      ReaderPaletteChoice.day => day,
      ReaderPaletteChoice.night => night,
      ReaderPaletteChoice.eyeCare => eyeCare,
    };
  }

  /// Resolves the effective reading/UI palette: follows Android's light/dark
  /// mode for [ReaderPaletteChoice.auto], then applies the chosen low-saturation
  /// accent family. With [ReaderAccentChoice.system] and a platform accent, the
  /// seed is clamped to a gentle saturation instead of copying Material You's
  /// vivid chroma into reading surfaces.
  static ReaderPalette resolve(
    ReaderAppearance appearance, {
    required Brightness platformBrightness,
    Color? systemAccentColor,
  }) {
    final base = _resolveChoice(appearance.palette, platformBrightness);
    final accent = _accentFor(
      appearance.accent,
      base.brightness,
      systemAccentColor,
    );
    if (accent == base.accent) return base;
    final isDark = base.brightness == Brightness.dark;
    return base.copyWith(
      accent: accent,
      selection: accent.withValues(alpha: isDark ? 0.38 : 0.26),
    );
  }

  static Color _accentFor(
    ReaderAccentChoice choice,
    Brightness brightness,
    Color? systemAccent,
  ) {
    final isDark = brightness == Brightness.dark;
    Color tone(Color seed) {
      final hsl = HSLColor.fromColor(seed);
      // Low-saturation brand tone; keep a usable lightness on both polarities.
      return hsl
          .withSaturation(hsl.saturation.clamp(0.18, 0.34))
          .withLightness(isDark ? 0.68 : 0.38)
          .toColor();
    }

    const Color brandDark = Color(0xFFC39365);
    const Color brandLight = Color(0xFF7A4E2D);
    switch (choice) {
      case ReaderAccentChoice.brand:
        return isDark ? brandDark : brandLight;
      case ReaderAccentChoice.mist:
        return tone(const Color(0xFF6A8090));
      case ReaderAccentChoice.moss:
        return tone(const Color(0xFF70876F));
      case ReaderAccentChoice.clay:
        return tone(const Color(0xFF9C7765));
      case ReaderAccentChoice.system:
        if (systemAccent == null) {
          return isDark ? brandDark : brandLight;
        }
        return tone(systemAccent);
    }
  }
}
