import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reader_app/data/app_database.dart';
import 'package:reader_app/data/library_repository.dart';
import 'package:reader_app/models/reader_appearance.dart';
import 'package:reader_app/pages/reader_page.dart';
import 'package:reader_app/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late LibraryRepository repository;

  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.ensureReady();
    repository = LibraryRepository(db);
  });

  tearDownAll(() async {
    await db.close();
  });

  Future<void> pumpEmptyReader(
    WidgetTester tester, {
    bool reduceMotion = false,
    ReaderAppearance appearance = const ReaderAppearance(),
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ReaderTheme.light,
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: ReaderPage(
            key: ValueKey(
              'reader-empty-${appearance.palette.name}-$reduceMotion',
            ),
            repository: repository,
            appearance: appearance,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  FadeTransition toolbarFade(WidgetTester tester) {
    return tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-toolbar-bottom')),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
  }

  SlideTransition toolbarSlide(WidgetTester tester) {
    return tester.widget<SlideTransition>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-toolbar-bottom')),
            matching: find.byType(SlideTransition),
          )
          .first,
    );
  }

  testWidgets('单底栏淡入上滑、淡出下滑，文字区始终不重建', (tester) async {
    await pumpEmptyReader(tester);
    const bottomKey = ValueKey('reader-toolbar-bottom');
    final area = find.byKey(const ValueKey('reader-reading-area'));
    final center = tester.getCenter(area);
    expect(find.byKey(bottomKey), findsNothing);

    await tester.tapAt(center);
    await tester.pump();
    expect(find.byKey(bottomKey), findsOneWidget);
    expect(toolbarFade(tester).opacity.value, closeTo(0, 0.01));
    expect(toolbarSlide(tester).position.value.dy, greaterThan(0));

    await tester.pump(const Duration(milliseconds: 100));
    expect(toolbarFade(tester).opacity.value, greaterThan(0));
    expect(toolbarFade(tester).opacity.value, lessThan(1));
    expect(toolbarSlide(tester).position.value.dy, greaterThan(0));
    expect(toolbarSlide(tester).position.value.dy, lessThan(0.22));

    await tester.pumpAndSettle();
    expect(toolbarFade(tester).opacity.value, 1);
    expect(toolbarSlide(tester).position.value.dy, 0);

    await tester.tapAt(center);
    await tester.pump();
    // Still mounted while it animates away; it no longer needs to be visible.
    expect(find.byKey(bottomKey), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 90));
    expect(toolbarFade(tester).opacity.value, lessThan(1));
    expect(toolbarFade(tester).opacity.value, greaterThan(0));
    expect(toolbarSlide(tester).position.value.dy, greaterThan(0));

    await tester.pumpAndSettle();
    expect(find.byKey(bottomKey), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('系统关闭动效时底栏同帧出现/收起', (tester) async {
    await pumpEmptyReader(tester, reduceMotion: true);
    const bottomKey = ValueKey('reader-toolbar-bottom');
    final center = tester.getCenter(
      find.byKey(const ValueKey('reader-reading-area')),
    );

    await tester.tapAt(center);
    await tester.pump();
    expect(find.byKey(bottomKey), findsOneWidget);
    expect(toolbarFade(tester).opacity.value, 1);
    expect(toolbarSlide(tester).position.value.dy, 0);

    await tester.tapAt(center);
    await tester.pump();
    expect(find.byKey(bottomKey), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  testWidgets('夜间 / 护眼主题同步系统状态栏图标明暗', (tester) async {
    await pumpEmptyReader(
      tester,
      appearance: const ReaderAppearance(palette: ReaderPaletteChoice.night),
    );
    final nightStyle = tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        )
        .value;
    expect(nightStyle.statusBarIconBrightness, Brightness.light);
    expect(nightStyle.systemNavigationBarIconBrightness, Brightness.light);

    await pumpEmptyReader(
      tester,
      appearance: const ReaderAppearance(palette: ReaderPaletteChoice.eyeCare),
    );
    final eyeCareStyle = tester
        .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        )
        .value;
    expect(eyeCareStyle.statusBarIconBrightness, Brightness.dark);
    expect(eyeCareStyle.systemNavigationBarIconBrightness, Brightness.dark);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });
}
