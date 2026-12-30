import 'package:material_ui/material_ui.dart';

/// A quiet fade-through/slide used for shelf -> reader -> settings routes.
///
/// The page rises a few logical pixels instead of zooming or flashing, which
/// keeps the transition consistent with the paper-colored reading chrome.
class ReaderPageTransitionsBuilder extends PageTransitionsBuilder {
  const ReaderPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final media = MediaQuery.maybeOf(context);
    if (media != null &&
        (media.disableAnimations || media.accessibleNavigation)) {
      return child;
    }
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.025),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// Applied to the root Material theme so every route shares the same motion.
final PageTransitionsTheme readerPageTransitionsTheme = PageTransitionsTheme(
  builders: <TargetPlatform, PageTransitionsBuilder>{
    TargetPlatform.android: const ReaderPageTransitionsBuilder(),
    TargetPlatform.iOS: const ReaderPageTransitionsBuilder(),
    TargetPlatform.macOS: const ReaderPageTransitionsBuilder(),
    TargetPlatform.windows: const ReaderPageTransitionsBuilder(),
    TargetPlatform.linux: const ReaderPageTransitionsBuilder(),
    TargetPlatform.fuchsia: const ReaderPageTransitionsBuilder(),
  },
);
