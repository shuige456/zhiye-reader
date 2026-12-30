import 'package:material_ui/material_ui.dart';

import '../models/reader_appearance.dart';
import '../theme/reader_palette.dart';

/// Lets any route (shelf, onboarding, reader, settings) update the app-level
/// appearance without adding a state-management dependency. Pages may still
/// be pumped standalone in tests; [maybeOf] then returns null.
class ReaderAppearanceScope extends InheritedWidget {
  const ReaderAppearanceScope({
    super.key,
    required this.appearance,
    required this.systemAccentColor,
    required this.onChanged,
    required super.child,
  });

  final ReaderAppearance appearance;
  final Color? systemAccentColor;
  final ValueChanged<ReaderAppearance> onChanged;

  static ReaderAppearanceScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ReaderAppearanceScope>();
  }

  /// Palette used by pages that mostly paint their own surfaces. Standalone
  /// tests fall back to the phone's current brightness and the brand accent.
  ReaderPalette resolvePalette(
    ReaderAppearance appearance,
    Brightness platformBrightness,
  ) {
    return ReaderPalettes.resolve(
      appearance,
      platformBrightness: platformBrightness,
      systemAccentColor: systemAccentColor,
    );
  }

  @override
  bool updateShouldNotify(ReaderAppearanceScope oldWidget) {
    return appearance != oldWidget.appearance ||
        systemAccentColor != oldWidget.systemAccentColor;
  }
}
