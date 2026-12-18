import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip/trip_point_row.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../support/device_profiles.dart';
import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';

/// Points logged from outside the trip page — the status strip, a beacon, a
/// deep link — show on it while it is open.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late CaveTripService service;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    service = container.read(caveTripServiceProvider);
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

  testWidgets('a point recorded elsewhere appears in the open trip\'s list', (
    tester,
  ) async {
    final (trip, gallery) = await run(tester, () async {
      await setAutoToursDisabled(true);
      final (cave, hall) = await seedPlace(container, 'Invented Cave', 'Hall');
      final gallery = await seedPlaceIn(container, cave, 'Gallery');
      final trip = await service.startTrip(cave, 'Invented Trip');
      await service.recordPoint(hall);
      return (trip, gallery);
    });

    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: CaveTripPage(tripUuid: trip),
      ),
    );
    expect(error, isNull);
    await settle(tester);
    expect(find.byType(TripPointRow), findsOneWidget);

    await run(tester, () => service.recordPoint(gallery));
    await settle(tester);

    expect(find.byType(TripPointRow), findsNWidgets(2));
    expect(find.text('Gallery'), findsOneWidget);
  });

  testWidgets('deleting the trip from its page goes back one page only', (
    tester,
  ) async {
    final trip = await run(tester, () async {
      await setAutoToursDisabled(true);
      final cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented Cave');
      final trip = await service.startTrip(cave, 'Invented Trip');
      await service.stopTrip();
      return trip;
    });

    LayoutHarness.applyProfile(tester, deviceProfiles[1]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => CaveTripPage(tripUuid: trip),
                  ),
                ),
                child: const Text('host'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('host'));
    await settle(tester);

    await tester.tap(find.byIcon(Icons.more_vert));
    await settle(tester);
    await tester.tap(find.text(LocServ.inst.t('trip_delete')));
    await settle(tester);
    await tester.tap(find.text(LocServ.inst.t('yes')));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(CaveTripPage), findsNothing);
    expect(find.text('host'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
