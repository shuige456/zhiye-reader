import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../models/reader_appearance.dart';
import 'reader_palette.dart';

/// T0.4 纸感暖中性日间配色；夜间与护眼留待 T4.2。
abstract final class ReaderColors {
  static const Color paper = Color(0xFFF6F1E8);
  static const Color surface = Color(0xFFFFFDF8);
  static const Color ink = Color(0xFF24211C);
  static const Color mutedInk = Color(0xFF6E665B);
  static const Color accent = Color(0xFF7A4E2D);
  static const Color divider = Color(0xFFDDD3C4);
}

abstract final class ReaderType {
  static const TextStyle title = TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w600,
    height: 1.25,
    color: ReaderColors.ink,
  );
  static const TextStyle placeholder = TextStyle(
    fontSize: 14,
    color: ReaderColors.mutedInk,
    letterSpacing: 0.2,
  );
}

abstract final class ReaderTheme {
  /// Smallest interactive extent used by buttons and fields. Icons sliders
  /// and bottom-sheet actions keep at least this much touch area on phones.
  static const double minimumTouchTarget = 48;

  /// System font families tried for Material/UI text when the primary face
  /// lacks a glyph. Nothing is bundled or downloaded.
  static const List<String> uiFontFallback = kReaderSansFontFallback;

  /// Day palette theme kept for existing callers and the shelf route. Settings
  /// and reading surfaces pass their own palette to [forPalette] instead.
  static ThemeData get light => forPalette(ReaderPalettes.day);

  /// Builds the complete Material theme for [palette].
  ///
  /// [ColorScheme.surface] is the reader page background and
  /// [ColorScheme.onSurface] is body ink. Elevated Material surfaces (cards,
  /// dialogs, sheets, menus) use `palette.surface` through the
  /// `surfaceContainer*` roles, muted copy uses [ColorScheme.onSurfaceVariant],
  /// and controls use the accent with a high-contrast on-accent color. The
  /// night palette yields [Brightness.dark]; day and eye-care stay light.
  static ThemeData forPalette(ReaderPalette palette) {
    final bool isDark = palette.brightness == Brightness.dark;
    final ColorScheme colorScheme = _colorScheme(palette, isDark);
    final TextTheme textTheme = _textTheme(palette, colorScheme);
    final Color onAccent = palette.surface;
    final Color disabledInk = palette.mutedInk.withValues(alpha: 0.55);
    final RoundedRectangleBorder controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final TextStyle buttonTextStyle = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w500,
      fontFamilyFallback: uiFontFallback,
    );
    const Size touchTarget = Size(minimumTouchTarget, minimumTouchTarget);

    return ThemeData(
      useMaterial3: true,
      brightness: palette.brightness,
      colorScheme: colorScheme,
      // Keep palette surfaces flat and exact in dark mode instead of letting
      // Material blend white elevation overlays over them.
      applyElevationOverlayColor: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      scaffoldBackgroundColor: palette.background,
      canvasColor: palette.background,
      cardColor: palette.surface,
      dividerColor: palette.divider,
      hintColor: palette.mutedInk,
      disabledColor: palette.mutedInk.withValues(alpha: 0.5),
      primaryColor: palette.accent,
      secondaryHeaderColor: palette.surface,
      focusColor: palette.accent.withValues(alpha: 0.12),
      hoverColor: palette.accent.withValues(alpha: 0.06),
      highlightColor: palette.accent.withValues(alpha: 0.12),
      splashColor: palette.accent.withValues(alpha: 0.12),
      shadowColor: Colors.black,
      fontFamilyFallback: uiFontFallback,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      iconTheme: IconThemeData(color: palette.ink, size: 24),
      primaryIconTheme: IconThemeData(color: palette.ink, size: 24),
      dividerTheme: DividerThemeData(color: palette.divider, thickness: 1),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: palette.accent,
        selectionColor: palette.selection,
        selectionHandleColor: palette.accent,
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.ink,
          disabledForegroundColor: disabledInk,
          minimumSize: touchTarget,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: buttonTextStyle,
          shape: controlShape,
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: palette.ink,
          disabledForegroundColor: disabledInk,
          overlayColor: palette.accent.withValues(alpha: 0.12),
          minimumSize: touchTarget,
          padding: const EdgeInsets.all(12),
          shape: controlShape,
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: palette.ink,
          disabledForegroundColor: disabledInk,
          minimumSize: touchTarget,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: buttonTextStyle.copyWith(fontWeight: FontWeight.w600),
          // A muted-ink outline stays above 3:1 on every palette surface,
          // unlike the decorative divider color.
          side: BorderSide(color: palette.mutedInk, width: 1),
          shape: controlShape,
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          foregroundColor: onAccent,
          backgroundColor: palette.accent,
          disabledForegroundColor: disabledInk,
          disabledBackgroundColor: palette.divider,
          iconColor: onAccent,
          minimumSize: touchTarget,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: buttonTextStyle.copyWith(fontWeight: FontWeight.w600),
          shape: controlShape,
          elevation: 0,
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          foregroundColor: palette.ink,
          backgroundColor: palette.surface,
          selectedForegroundColor: onAccent,
          selectedBackgroundColor: palette.accent,
          disabledForegroundColor: disabledInk,
          minimumSize: touchTarget,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          textStyle: buttonTextStyle.copyWith(fontSize: 14),
          side: BorderSide(color: palette.mutedInk, width: 1),
          shape: controlShape,
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: palette.accent,
        inactiveTrackColor: palette.divider,
        secondaryActiveTrackColor: palette.accent,
        disabledActiveTrackColor: palette.mutedInk.withValues(alpha: 0.45),
        disabledInactiveTrackColor: palette.divider.withValues(alpha: 0.5),
        activeTickMarkColor: onAccent,
        inactiveTickMarkColor: palette.mutedInk,
        disabledActiveTickMarkColor: palette.mutedInk,
        disabledInactiveTickMarkColor: palette.divider,
        thumbColor: palette.accent,
        disabledThumbColor: palette.mutedInk.withValues(alpha: 0.5),
        overlayColor: palette.accent.withValues(alpha: 0.12),
        // A 48dp overlay keeps the small visual thumb comfortable to drag.
        overlayShape: const RoundSliderOverlayShape(
          overlayRadius: minimumTouchTarget / 2,
        ),
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 9,
          disabledThumbRadius: 8,
        ),
        valueIndicatorColor: palette.accent,
        valueIndicatorTextStyle: TextStyle(
          color: onAccent,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: uiFontFallback,
        ),
        showValueIndicator: ShowValueIndicator.onlyForDiscrete,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: palette.surface,
        modalBackgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        shadowColor: Colors.transparent,
        modalBarrierColor: Colors.black.withValues(alpha: 0.5),
        dragHandleColor: palette.mutedInk.withValues(alpha: 0.6),
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        iconColor: palette.accent,
        barrierColor: Colors.black.withValues(alpha: 0.5),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        titleTextStyle: TextStyle(
          color: palette.ink,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: uiFontFallback,
        ),
        contentTextStyle: TextStyle(
          color: palette.ink,
          fontSize: 14,
          height: 1.5,
          fontFamilyFallback: uiFontFallback,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: palette.divider),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.ink,
        actionTextColor: palette.surface,
        disabledActionTextColor: palette.surface.withValues(alpha: 0.5),
        closeIconColor: palette.background,
        contentTextStyle: TextStyle(
          color: palette.background,
          fontSize: 14,
          height: 1.4,
          fontFamilyFallback: uiFontFallback,
        ),
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        // Filled on the elevated surface so muted hint/helper copy keeps
        // >= 4.5:1 contrast on every palette (including eye-care).
        fillColor: palette.surface,
        isDense: false,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        constraints: const BoxConstraints(minHeight: minimumTouchTarget),
        labelStyle: TextStyle(
          color: palette.mutedInk,
          fontSize: 14,
          fontFamilyFallback: uiFontFallback,
        ),
        floatingLabelStyle: TextStyle(
          color: palette.accent,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          fontFamilyFallback: uiFontFallback,
        ),
        hintStyle: TextStyle(
          color: palette.mutedInk,
          fontSize: 14,
          fontFamilyFallback: uiFontFallback,
        ),
        helperStyle: TextStyle(
          color: palette.mutedInk,
          fontSize: 12,
          fontFamilyFallback: uiFontFallback,
        ),
        errorStyle: TextStyle(
          color: colorScheme.error,
          fontSize: 12,
          fontFamilyFallback: uiFontFallback,
        ),
        iconColor: palette.mutedInk,
        prefixIconColor: palette.mutedInk,
        suffixIconColor: palette.mutedInk,
        prefixStyle: TextStyle(
          color: palette.ink,
          fontSize: 15,
          fontFamilyFallback: uiFontFallback,
        ),
        suffixStyle: TextStyle(
          color: palette.mutedInk,
          fontSize: 14,
          fontFamilyFallback: uiFontFallback,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: palette.mutedInk),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: palette.mutedInk),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: palette.accent, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colorScheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: colorScheme.error, width: 2),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: palette.divider),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: palette.accent,
        linearTrackColor: palette.divider,
        circularTrackColor: palette.divider,
        linearMinHeight: 4,
      ),
      appBarTheme: AppBarThemeData(
        backgroundColor: palette.surface,
        foregroundColor: palette.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        systemOverlayStyle: isDark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        iconTheme: IconThemeData(color: palette.ink, size: 24),
        actionsIconTheme: IconThemeData(color: palette.ink, size: 24),
        titleTextStyle: TextStyle(
          color: palette.ink,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          fontFamilyFallback: uiFontFallback,
        ),
        toolbarTextStyle: TextStyle(
          color: palette.ink,
          fontSize: 15,
          fontFamilyFallback: uiFontFallback,
        ),
      ),
      listTileTheme: ListTileThemeData(
        textColor: palette.ink,
        iconColor: palette.mutedInk,
        selectedColor: palette.accent,
        minTileHeight: minimumTouchTarget,
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shadowColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: palette.divider),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: palette.ink,
          borderRadius: BorderRadius.circular(12),
        ),
        textStyle: TextStyle(
          color: palette.background,
          fontSize: 12,
          height: 1.3,
          fontFamilyFallback: uiFontFallback,
        ),
      ),
    );
  }

  static ColorScheme _colorScheme(ReaderPalette palette, bool isDark) {
    // Material's baseline error roles, picked so error copy stays legible in
    // both light and dark themes instead of using the light default in night.
    final Color error = isDark
        ? const Color(0xFFF2B8B5)
        : const Color(0xFFB3261E);
    final Color onError = isDark
        ? const Color(0xFF601410)
        : const Color(0xFFFFFFFF);
    final Color errorContainer = isDark
        ? const Color(0xFF8C1D18)
        : const Color(0xFFF9DEDC);
    final Color onErrorContainer = isDark
        ? const Color(0xFFF9DEDC)
        : const Color(0xFF410E0B);

    return ColorScheme(
      brightness: palette.brightness,
      primary: palette.accent,
      onPrimary: palette.surface,
      primaryContainer: palette.accent,
      onPrimaryContainer: palette.surface,
      secondary: palette.accent,
      onSecondary: palette.surface,
      secondaryContainer: palette.accent,
      onSecondaryContainer: palette.surface,
      tertiary: palette.accent,
      onTertiary: palette.surface,
      tertiaryContainer: palette.accent,
      onTertiaryContainer: palette.surface,
      error: error,
      onError: onError,
      errorContainer: errorContainer,
      onErrorContainer: onErrorContainer,
      // `surface` is the reading canvas; the deprecated `background` getter
      // therefore resolves to the same value. Cards, dialogs, sheets and menus
      // read their elevated fill from the surfaceContainer* roles below.
      surface: palette.background,
      onSurface: palette.ink,
      surfaceDim: palette.background,
      surfaceBright: palette.surface,
      surfaceContainerLowest: palette.background,
      surfaceContainerLow: palette.surface,
      surfaceContainer: palette.surface,
      surfaceContainerHigh: palette.surface,
      surfaceContainerHighest: palette.surface,
      onSurfaceVariant: palette.mutedInk,
      // Outline marks interactive boundaries and keeps >= 3:1 on all three
      // palettes; the quieter divider token maps to outlineVariant.
      outline: palette.mutedInk,
      outlineVariant: palette.divider,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: palette.ink,
      onInverseSurface: palette.background,
      inversePrimary: palette.accent,
      // Token colors are already tuned per palette; no M3 tint overlay.
      surfaceTint: Colors.transparent,
    );
  }

  static TextTheme _textTheme(ReaderPalette palette, ColorScheme colorScheme) {
    final Typography typography = Typography.material2021(
      platform: TargetPlatform.android,
      colorScheme: colorScheme,
    );
    // material_ui 1.14 keeps colors and font families on the text theme;
    // MaterialApp merges the type geometry when it localizes the theme.
    final TextTheme themed = typography.black.apply(
      bodyColor: palette.ink,
      displayColor: palette.ink,
      fontFamilyFallback: uiFontFallback,
    );
    // Secondary copy uses muted ink where the M3 type scale is used for
    // captions/hints; primary content stays on full ink for contrast.
    return themed.copyWith(
      bodySmall: themed.bodySmall?.copyWith(color: palette.mutedInk),
      labelMedium: themed.labelMedium?.copyWith(color: palette.mutedInk),
      labelSmall: themed.labelSmall?.copyWith(color: palette.mutedInk),
    );
  }
}
