import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'data/app_database.dart';
import 'reading/reader_settings_store.dart';
import 'routes/app_routes.dart';
import 'services/app_error_handler.dart';
import 'services/local_font_repository.dart';

Future<void> main() async {
  await runZonedGuarded<Future<void>>(
    () async {
      // Binding and app live in the same guarded zone so uncaught asynchronous
      // errors reach the local-only handler instead of tearing down the app.
      WidgetsFlutterBinding.ensureInitialized();
      AppErrorHandler.install();
      try {
        await AppDatabase.instance.ensureReady();
      } on Object catch (error, stackTrace) {
        // A broken database must not crash the launcher: keep the failure in
        // the local log and still start, where the shelf shows its readable
        // error state.
        await AppErrorHandler.recordError(
          error,
          stackTrace,
          source: 'startup',
          context: 'AppDatabase.ensureReady',
        );
      }
      var initialRoute = AppRoutes.shelf;
      try {
        final database = AppDatabase.instance;
        await LocalFontRepository(database).restoreAll();
        if (!await ReaderSettingsStore(database).onboardingCompleted()) {
          initialRoute = AppRoutes.onboarding;
        }
      } on Object catch (error, stackTrace) {
        // Fonts or the welcome preference being unavailable must not prevent
        // opening the library; onboarding will still be available on request.
        await AppErrorHandler.recordError(
          error,
          stackTrace,
          source: 'startup',
          context: 'onboarding/fonts',
        );
      }
      runApp(ReaderApp(initialRoute: initialRoute));
    },
    (Object error, StackTrace stackTrace) {
      unawaited(AppErrorHandler.recordError(error, stackTrace, source: 'zone'));
    },
  );
}
