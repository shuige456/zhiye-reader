import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/app.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/reading/reader_settings_store.dart';
import 'package:reader_app/routes/app_routes.dart';
import 'package:reader_app/services/import_service.dart';
import 'package:reader_app/services/system_platform_service.dart';
import 'package:reader_app/theme/reader_palette.dart';

void main() {
  late AppDatabase db;
  late Directory tempDir;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
  });

  tearDownAll(() async {
    await db.close();
  });

  setUp(() async {
    await db.delete(db.books).go();
    await db.delete(db.settings).go();
    tempDir = Directory.systemTemp.createTempSync('reader_onboarding_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  testWidgets(
    'first launch previews the sample, saves choices only on confirm, then shelf',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ReaderApp(
          database: db,
          initialRoute: AppRoutes.onboarding,
          importService: ImportService(
            database: db,
            documentsDirectory: () async => tempDir,
            pickBooks: () async => [],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('onboarding-page')), findsOneWidget);
      expect(find.byKey(const ValueKey('shelf-page')), findsNothing);
      expect(find.text('开始阅读'), findsOneWidget);
      final preview = tester.widget<Text>(
        find.byKey(const ValueKey('onboarding_preview_body')),
      );
      expect((preview.data ?? '').contains('奥雷里亚诺'), isTrue);

      // Until the reader confirms, nothing is persisted and the completion
      // marker stays unset.
      final store = ReaderSettingsStore(db);
      expect(await store.onboardingCompleted(), isFalse);

      await tester.ensureVisible(
        find.byKey(const ValueKey('onboarding_font_song')),
      );
      await tester.tap(find.byKey(const ValueKey('onboarding_font_song')));
      await tester.pump();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('onboarding_preview_body')))
            .style!
            .fontFamily,
        'serif',
      );

      await tester.ensureVisible(
        find.byKey(const ValueKey('onboarding_palette_eyeCare')),
      );
      await tester.tap(
        find.byKey(const ValueKey('onboarding_palette_eyeCare')),
      );
      await tester.pump();
      expect(
        tester
            .widget<Scaffold>(find.byKey(const ValueKey('onboarding-page')))
            .backgroundColor,
        ReaderPalettes.eyeCare.background,
      );
      expect(await store.onboardingCompleted(), isFalse);

      await tester.tap(find.byKey(const ValueKey('onboarding-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('shelf-page')), findsOneWidget);
      expect(await store.onboardingCompleted(), isTrue);
      final saved = await store.loadAppearance();
      expect(saved.font, ReaderFontPreset.song);
      expect(saved.palette, ReaderPaletteChoice.eyeCare);
      expect(tester.takeException(), isNull);
      // Drift's broadcast stream schedules a zero-duration close marker when
      // the shelf's watch subscription unmounts at the end of the test.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    },
  );

  test('external browser helper only accepts clean HTTPS URLs', () {
    expect(SystemPlatformService.zLibraryUrl, 'https://zh.declaude.ru/');
    expect(
      SystemPlatformService.isAllowedExternalUrl(
        SystemPlatformService.zLibraryUrl,
      ),
      isTrue,
    );
    expect(
      SystemPlatformService.isAllowedExternalUrl('https://z-library.sk/'),
      isTrue,
    );
    expect(
      SystemPlatformService.isAllowedExternalUrl('http://example.com'),
      isFalse,
    );
    expect(
      SystemPlatformService.isAllowedExternalUrl('javascript:alert(1)'),
      isFalse,
    );
    expect(
      SystemPlatformService.isAllowedExternalUrl(
        'https://user:pass@example.com',
      ),
      isFalse,
    );
    expect(SystemPlatformService.isAllowedExternalUrl(''), isFalse);
  });
}
