import 'dart:async';

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'data/app_database.dart';
import 'models/reader_appearance.dart';
import 'pages/onboarding_page.dart';
import 'pages/reader_page.dart';
import 'pages/settings_page.dart';
import 'pages/shelf_page.dart';
import 'reading/reader_appearance_scope.dart';
import 'reading/reader_settings_store.dart';
import 'routes/app_routes.dart';
import 'services/import_service.dart';
import 'services/system_platform_service.dart';
import 'theme/app_theme.dart';
import 'theme/reader_page_transitions.dart';
import 'theme/reader_palette.dart';

/// Root of the app. Holds the one appearance used by every route, follows the
/// phone's light/dark mode, and paints system bars with a matching polarity.
class ReaderApp extends StatefulWidget {
  const ReaderApp({
    super.key,
    this.database,
    this.importService,
    this.initialRoute = AppRoutes.shelf,
  });

  final AppDatabase? database;
  final ImportService? importService;
  final String initialRoute;

  @override
  State<ReaderApp> createState() => _ReaderAppState();
}

class _ReaderAppState extends State<ReaderApp> {
  late AppDatabase _database;
  late ReaderSettingsStore _store;
  ReaderAppearance _appearance = const ReaderAppearance();
  Color? _systemAccent;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _database = widget.database ?? AppDatabase.instance;
    _store = ReaderSettingsStore(_database);
    _loadAppearance();
    _refreshSystemAccent();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _loadAppearance();
        _refreshSystemAccent();
      },
    );
  }

  Future<void> _loadAppearance() async {
    try {
      final loaded = await _store.loadAppearance();
      if (mounted) setState(() => _appearance = loaded);
    } on Object {
      // Keep the built-in appearance; a settings read must never block startup.
    }
  }

  Future<void> _refreshSystemAccent() async {
    final accent = await SystemPlatformService.systemAccentColor();
    if (mounted && accent != _systemAccent) {
      setState(() => _systemAccent = accent);
    }
  }

  void _onAppearanceChanged(ReaderAppearance next) {
    setState(() => _appearance = next);
    unawaited(_store.saveAppearance(next).catchError((Object _) {}));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final platformBrightness =
        MediaQuery.maybePlatformBrightnessOf(context) ??
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    final palette = ReaderPalettes.resolve(
      _appearance,
      platformBrightness: platformBrightness,
      systemAccentColor: _systemAccent,
    );
    final theme = ReaderTheme.forPalette(palette)
        .copyWith(pageTransitionsTheme: readerPageTransitionsTheme);
    final overlay = palette.brightness == Brightness.dark
        ? SystemUiOverlayStyle.light.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: Brightness.light,
            systemNavigationBarContrastEnforced: false,
          )
        : SystemUiOverlayStyle.dark.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          );

    return ReaderAppearanceScope(
      appearance: _appearance,
      systemAccentColor: _systemAccent,
      onChanged: _onAppearanceChanged,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlay,
        child: MaterialApp(
          title: '纸页阅读',
          debugShowCheckedModeBanner: false,
          theme: theme,
          initialRoute: widget.initialRoute,
          routes: <String, WidgetBuilder>{
            AppRoutes.onboarding: (_) => OnboardingPage(database: _database),
            AppRoutes.shelf: (_) => ShelfPage(
              database: _database,
              importService: widget.importService,
            ),
            AppRoutes.reader: (_) => const ReaderPage(),
            AppRoutes.settings: (_) => SettingsPage(database: _database),
          },
        ),
      ),
    );
  }
}
