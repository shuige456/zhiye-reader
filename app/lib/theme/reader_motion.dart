import 'package:material_ui/material_ui.dart';

/// Shared, deliberately quiet motion for the reader chrome.
///
/// Reading itself has no idle animation. These timings are only used when the
/// reader turns a page or when the single bottom toolbar enters/leaves.
abstract final class ReaderMotion {
  static const Duration pageTurn = Duration(milliseconds: 240);
  static const Duration toolbarIn = Duration(milliseconds: 220);
  static const Duration toolbarOut = Duration(milliseconds: 180);

  static const Curve pageCurve = Curves.easeOutCubic;
  static const Curve toolbarInCurve = Curves.easeOutCubic;
  static const Curve toolbarOutCurve = Curves.easeInCubic;

  /// Honor both the platform "remove animations" switch and TalkBack's reduce
  /// motion preference. Under either one transitions become instant.
  static bool reduce(BuildContext context) {
    final media = MediaQuery.maybeOf(context);
    return media != null &&
        (media.disableAnimations || media.accessibleNavigation);
  }
}
