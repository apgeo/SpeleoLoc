import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/beacon_tags_page.dart';
import 'package:speleoloc/screens/cave_beacons_page.dart';
import 'package:speleoloc/screens/cave_trip_list_page.dart';
import 'package:speleoloc/screens/map_viewer_page.dart';
import 'package:speleoloc/screens/settings/settings_place_codes_page.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/cave_trip_repository.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// A page that loads its data once on start-up says so when the read throws
/// and offers a retry, instead of spinning for ever or showing an empty list.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late bool failing;
  late ProviderContainer container;

  setUp(() {
    failing = true;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        beaconRepositoryProvider.overrideWith(
          (ref) => _FlakyBeacons(
            () => failing,
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
        caveTripRepositoryProvider.overrideWith(
          (ref) => _FlakyTrips(
            () => failing,
            ref.watch(appDatabaseProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => _FlakyPlaces(
            () => failing,
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
        configurationRepositoryProvider.overrideWith(
          (ref) => _FlakyConfig(() => failing, ref.watch(appDatabaseProvider)),
        ),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  // Opens [page] while the read fails, checks the error view replaces the
  // spinner, then lets the read succeed and retries.
  Future<void> failsThenRecovers(
    WidgetTester tester,
    Widget page,
    Finder content,
  ) async {
    await pumpScreen(tester, container, page);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text(LocServ.inst.t('load_failed_message')), findsOneWidget);
    expect(content, findsNothing);

    failing = false;
    await tester.tap(find.text(LocServ.inst.t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(content, findsOneWidget);
  }

  testWidgets('tag management', (tester) async {
    await failsThenRecovers(
      tester,
      const BeaconTagsPage(),
      find.text(LocServ.inst.t('tag_management_empty')),
    );
  });

  testWidgets('cave beacons', (tester) async {
    await failsThenRecovers(
      tester,
      CaveBeaconsPage(caveUuid: Uuid.v7()),
      find.text(LocServ.inst.t('cave_beacons_empty')),
    );
  });

  testWidgets('trip history', (tester) async {
    await failsThenRecovers(
      tester,
      CaveTripListPage(caveUuid: Uuid.v7()),
      find.text(LocServ.inst.t('trip_no_history')),
    );
  });

  testWidgets('place code settings', (tester) async {
    await failsThenRecovers(
      tester,
      const SettingsPlaceCodesPage(),
      find.byType(TabBar),
    );
  });

  testWidgets('map viewer', (tester) async {
    await failsThenRecovers(
      tester,
      MapViewerPage(cavePlaceUuid: Uuid.v7()),
      find.text(LocServ.inst.t('no_raster_maps_for_cave')),
    );
  });
}

class _FlakyBeacons extends BeaconRepository {
  _FlakyBeacons(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<List<BeaconWithPlace>> getAllBeacons() async {
    if (_failing()) throw StateError('invented failure');
    return super.getAllBeacons();
  }

  @override
  Future<List<BeaconWithPlace>> getBeaconsForCave(Uuid caveUuid) async {
    if (_failing()) throw StateError('invented failure');
    return super.getBeaconsForCave(caveUuid);
  }
}

class _FlakyTrips extends CaveTripRepository {
  _FlakyTrips(this._failing, super.db, super.logger);

  final bool Function() _failing;

  @override
  Future<List<CaveTrip>> getCaveTrips(Uuid caveUuid) async {
    if (_failing()) throw StateError('invented failure');
    return super.getCaveTrips(caveUuid);
  }
}

class _FlakyPlaces extends CavePlaceRepository {
  _FlakyPlaces(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<CavePlace?> findById(Uuid id) async {
    if (_failing()) throw StateError('invented failure');
    return super.findById(id);
  }
}

class _FlakyConfig extends ConfigurationRepository {
  _FlakyConfig(this._failing, super.db);

  final bool Function() _failing;

  @override
  Future<String?> readString(String key) async {
    // Other settings are read while the app is built, so only the key this
    // page reads first fails.
    if (key == ConfigKey.placeCodeStrategy && _failing())
      throw StateError('invented failure');
    return super.readString(key);
  }
}
