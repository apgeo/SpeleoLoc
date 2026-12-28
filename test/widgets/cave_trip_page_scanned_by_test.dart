import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/cave_trip_store.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/model/sync_people.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_origin_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_state_repository.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// Another phone's recording on the trip screen: a scan says who made it
/// only when that caver is not the recording's own and the installation's
/// directory lists them.
void main() {
  useLayoutHarness();

  const profile = 'p-1';
  late AppDatabase db;
  late ProviderContainer container;
  late SilexgisTripStateRepository trips;
  late SilexgisPeopleRepository people;
  late SilexgisProfileRepository profiles;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    trips = SilexgisTripStateRepository(db);
    people = SilexgisPeopleRepository(db);
    profiles = SilexgisProfileRepository(
      ConfigurationRepository(db),
      InMemoryRefreshTokenStore(),
      SilexgisLocalStateRepository(db),
    );
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        silexgisTripOriginServiceProvider.overrideWithValue(
          SilexgisTripOriginService(
            profiles: profiles,
            trips: trips,
            people: people,
          ),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  /// A received recording by caver-1 with one scan each by caver-1, by
  /// caver-2 (listed) and by caver-gone (not listed).
  Future<Uuid> seed(WidgetTester tester) => run(tester, () async {
    await setAutoToursDisabled(true);
    await profiles.save(
      const SilexgisProfile(
        profileUuid: profile,
        displayName: 'Club server',
        baseUrl: 'https://club.example.org',
        accountEmail: 'caver@example.org',
      ),
    );
    final cave = await container.read(caveRepositoryProvider).addCave('Cave');
    final recording = await CaveTripStore(db).insertCaveTrip(
      caveUuid: cave,
      title: 'Other phone',
      startedAt: DateTime(2026, 10, 1, 9).millisecondsSinceEpoch,
      authorUuid: await container
          .read(currentUserServiceProvider)
          .currentOrSystem(),
    );
    await trips.recordDownloaded(
      profile,
      SilexgisTripState(
        entityUuid: recording,
        recordingUuid: recording,
        received: true,
        authorCaverId: 'caver-1',
      ),
    );
    var minute = 0;
    for (final caver in <String>['caver-1', 'caver-2', 'caver-gone']) {
      final scan = Uuid.v7();
      await db
          .into(db.caveTripPoints)
          .insert(
            CaveTripPointsCompanion.insert(
              uuid: scan,
              caveTripUuid: recording,
              scannedAt: DateTime(
                2026,
                10,
                1,
                9,
                ++minute,
              ).millisecondsSinceEpoch,
            ),
          );
      await trips.recordDownloaded(
        profile,
        SilexgisTripState(
          entityUuid: scan,
          recordingUuid: recording,
          isScan: true,
          received: true,
          authorCaverId: caver,
        ),
      );
    }
    await people.replaceDirectory(profile, const <SyncPerson>[
      SyncPerson(id: 'caver-1', fullName: 'Invented Caver'),
      SyncPerson(id: 'caver-2', fullName: 'Second Invented'),
    ]);
    return recording;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('names only the scan another listed caver made', (tester) async {
    final recording = await seed(tester);

    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: CaveTripPage(tripUuid: recording),
      ),
    );
    expect(error, isNull);
    await settle(tester);

    expect(find.textContaining('scanned by Second Invented'), findsOneWidget);
    expect(find.textContaining('scanned by Invented Caver'), findsNothing);
    expect(find.textContaining('scanned by'), findsOneWidget);
  });
}
