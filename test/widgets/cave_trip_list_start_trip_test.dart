import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/trip_readiness_providers.dart';
import 'package:speleoloc/screens/cave_trip_list_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness_service.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

class _NothingReady implements TripReadinessService {
  @override
  Future<TripReadiness> read() async => const TripReadiness(
    username: null,
    camera: CameraReadiness.askable,
    detection: DetectionReadiness.off,
    hasReportTemplate: false,
    lastSync: null,
    ftpConfigured: false,
  );

  @override
  Future<void> allowCamera() async {}

  @override
  Future<void> turnOnDetection() async {}
}

/// Starting a trip from a cave's trip list goes through the readiness card,
/// and nothing the card finds missing keeps the trip from starting.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Uuid caveUuid;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        tripReadinessServiceProvider.overrideWithValue(_NothingReady()),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('Start trip shows the card and starts with everything missing', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
    });
    // The scope sits above the app, as in the app itself, so the dialog's
    // route reads the same providers as the page.
    LayoutHarness.applyProfile(tester, deviceProfiles[1]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: CaveTripListPage(caveUuid: caveUuid)),
      ),
    );
    await settle(tester);

    await tester.tap(find.text(LocServ.inst.t('trip_start')).first);
    await settle(tester);

    expect(find.text('Start trip in Cave'), findsOneWidget);
    expect(
      find.text(LocServ.inst.t('trip_ready_camera_missing')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('start_trip_start')));
    await settle(tester);

    final trips = await tester.runAsync(
      () => container.read(caveTripRepositoryProvider).getCaveTrips(caveUuid),
    );
    expect(trips, hasLength(1));
    expect(trips!.single.tripEndedAt, isNull);
    expect(
      container.read(caveTripServiceProvider).activeTripIdNotifier.value,
      trips.single.uuid,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });
}
