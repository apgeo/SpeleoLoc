import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip_list_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// A cave's trip list offers Stop only for a trip that belongs to that cave.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;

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

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester, Uuid cave) async {
    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: CaveTripListPage(key: ValueKey(cave), caveUuid: cave),
      ),
    );
    expect(error, isNull);
    await settle(tester);
  }

  testWidgets('a trip running in another cave does not show Stop here', (
    tester,
  ) async {
    late Uuid recorded;
    late Uuid other;
    await run(tester, () async {
      await setAutoToursDisabled(true);
      final caves = container.read(caveRepositoryProvider);
      recorded = await caves.addCave('Recorded Cave');
      other = await caves.addCave('Other Cave');
      await container
          .read(caveTripServiceProvider)
          .startTrip(recorded, 'Running');
    });

    await open(tester, other);
    expect(find.text(LocServ.inst.t('trip_start')), findsOneWidget);
    expect(find.text(LocServ.inst.t('trip_stop')), findsNothing);

    await open(tester, recorded);
    expect(find.text(LocServ.inst.t('trip_stop')), findsOneWidget);
    expect(find.text(LocServ.inst.t('trip_start')), findsNothing);
  });
}
