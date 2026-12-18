import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_places_list_page.dart';
import 'package:speleoloc/screens/settings/settings_general_page.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/state/theme_mode_notifier.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// Reference images of screens in the app's own themes, dark beside light.
///
/// The places list carries the colours the dark theme had to take over from
/// hard-coded shades: the entrance-row highlight, the group headers, the
/// secondary text and the status chips. Its light image is the regression
/// check for those — it must not change when the dark theme does. The
/// contrast checks hold the dark screens to the same text contrast the UI
/// sweep asks of every screen. Regenerate deliberately with
/// `flutter test --update-goldens test/widgets/dark_theme_golden_test.dart`.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  final profile = goldenProfiles.first;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  // Lets the page's database reads land between frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  // Lets drift's stream-close timers run before the pending-timer check.
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> openPlacesList(
    WidgetTester tester,
    Brightness brightness,
  ) async {
    late Uuid caveUuid;
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      // Sorted by title, so the list shows its group headers.
      await SettingsHelper.saveJsonConfig(
        'filterable_sort_cave_places_list_sort',
        {'primaryFieldId': 'title', 'primaryAscending': true},
      );
      caveUuid = await container
          .read(caveRepositoryProvider)
          .addCave('Pestera Exemplu');
      final places = container.read(cavePlaceRepositoryProvider);
      await places.addCavePlace(
        caveUuid,
        'Intrarea Mare',
        isEntrance: true,
        isMainEntrance: true,
      );
      await places.addCavePlace(caveUuid, 'Intrarea de Sus', isEntrance: true);
      await places.addCavePlace(caveUuid, 'Galeria Nord');
      await places.addCavePlace(caveUuid, 'Sala Lacului');
    });
    final error = await LayoutHarness.renderAndCatch(
      tester,
      profile,
      () => UncontrolledProviderScope(
        container: container,
        child: CavePlacesListPage(caveUuid: caveUuid),
      ),
      theme: LayoutHarness.appTheme(brightness),
    );
    expect(error, isNull);
    await settle(tester);
  }

  Future<void> openGeneralSettings(WidgetTester tester) async {
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      await container.read(themeModeProvider.notifier).set(ThemeMode.dark);
    });
    final error = await LayoutHarness.renderAndCatch(
      tester,
      profile,
      () => UncontrolledProviderScope(
        container: container,
        child: const SettingsGeneralPage(),
      ),
      theme: LayoutHarness.appTheme(Brightness.dark),
    );
    expect(error, isNull);
    await settle(tester);
  }

  for (final brightness in Brightness.values) {
    testWidgets('the places list matches its ${brightness.name} golden', (
      tester,
    ) async {
      await openPlacesList(tester, brightness);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/cave_places_list_${brightness.name}_${profile.name}.png',
        ),
      );
      await unmount(tester);
    });
  }

  testWidgets('the general settings match their dark golden', (tester) async {
    await openGeneralSettings(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/settings_general_dark_${profile.name}.png'),
    );
    await unmount(tester);
  });

  testWidgets('the places list keeps its text readable in the dark theme', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await openPlacesList(tester, Brightness.dark);
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await unmount(tester);
    handle.dispose();
  });

  testWidgets('the general settings keep their text readable in the dark '
      'theme', (tester) async {
    final handle = tester.ensureSemantics();
    await openGeneralSettings(tester);
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    await unmount(tester);
    handle.dispose();
  });
}
