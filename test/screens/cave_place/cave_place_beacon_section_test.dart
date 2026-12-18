import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_place/cave_place_beacon_section.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/invented_beacons.dart';
import '../../support/layout_harness.dart';
import '../../support/pump_app.dart';
import '../../support/toast_host.dart';

/// The beacon list of a cave place: what is registered shows, removing a
/// registration asks first, and a failed read says so instead of showing a
/// place with no beacons.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyBeacons beacons;
  late Uuid cave;
  late Uuid place;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        beaconRepositoryProvider.overrideWith(
          (ref) => beacons = _FlakyBeacons(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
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

  String t(String key, [Map<String, String>? args]) =>
      LocServ.inst.t(key, args);

  /// Creates the cave and place the section belongs to.
  Future<void> seed(WidgetTester tester) async {
    (cave, place) = (await tester.runAsync(
      () => seedPlace(container, 'Invented cave', 'Hall'),
    ))!;
  }

  Future<void> open(WidgetTester tester) => pumpScreenWithToasts(
    tester,
    container,
    Scaffold(
      body: SingleChildScrollView(
        child: CavePlaceBeaconSection(cavePlaceUuid: place, caveUuid: cave),
      ),
    ),
  );

  Future<List<CavePlaceBeacon>> stored(WidgetTester tester) async =>
      (await tester.runAsync(
        () =>
            container.read(beaconRepositoryProvider).getBeaconsForPlace(place),
      ))!;

  testWidgets('lists an iBeacon and a Ruuvi tag, each with its identity', (
    tester,
  ) async {
    await seed(tester);
    await tester.runAsync(() async {
      await seedIBeacon(
        container,
        cave: cave,
        place: place,
        major: 7,
        minor: 9,
      );
      await seedRuuvi(container, cave: cave, place: place, model: 'RuuviTag');
    });
    await open(tester);

    expect(find.text('major 7 / minor 9'), findsOneWidget);
    expect(find.text('RuuviTag'), findsOneWidget);
    expect(find.textContaining('AA:BB:CC:00:00:01'), findsOneWidget);
    expect(find.byTooltip(t('beacon_unassign')), findsNWidgets(2));
  });

  testWidgets('a place with no beacons shows the header and the assign '
      'button only', (tester) async {
    await seed(tester);
    await open(tester);
    expect(find.text(t('beacons_section_title')), findsOneWidget);
    expect(find.text(t('beacon_assign')), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
    expect(find.text(t('load_failed_message')), findsNothing);
  });

  testWidgets('cancelling the confirmation keeps the registration', (
    tester,
  ) async {
    await seed(tester);
    await tester.runAsync(
      () => seedIBeacon(container, cave: cave, place: place, major: 7),
    );
    await open(tester);

    await tester.tap(find.byTooltip(t('beacon_unassign')));
    await tester.pumpAndSettle();
    expect(
      find.text(t('beacon_unassign_confirm', {'identity': '7/1'})),
      findsOneWidget,
    );
    await tester.tap(find.text(t('cancel')));
    await settleWithRealTime(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('major 7 / minor 1'), findsOneWidget);
    expect(await stored(tester), hasLength(1));
  });

  testWidgets('confirming removes it from the list and from the '
      'database', (tester) async {
    await seed(tester);
    await tester.runAsync(
      () => seedIBeacon(container, cave: cave, place: place, major: 7),
    );
    await open(tester);

    await tester.tap(find.byTooltip(t('beacon_unassign')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('yes')));
    await settleWithRealTime(tester);

    expect(find.text('major 7 / minor 1'), findsNothing);
    expect(find.text(t('beacon_unregistered')), findsOneWidget);
    expect(await stored(tester), isEmpty);
    await drainToasts(tester);
  });

  testWidgets('a failed removal says so and keeps the row', (tester) async {
    await seed(tester);
    await tester.runAsync(
      () => seedIBeacon(container, cave: cave, place: place, major: 7),
    );
    await open(tester);

    beacons.failUnregister = true;
    await tester.tap(find.byTooltip(t('beacon_unassign')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('yes')));
    await settleWithRealTime(tester);

    expect(find.text(t('beacon_unregister_failed')), findsOneWidget);
    expect(find.text('major 7 / minor 1'), findsOneWidget);
    await drainToasts(tester);
  });

  testWidgets('a failed read says so and offers a retry, instead of '
      'showing a place with no beacons', (tester) async {
    await seed(tester);
    await tester.runAsync(
      () => seedIBeacon(container, cave: cave, place: place, major: 7),
    );
    beacons.failReads = true;
    await open(tester);

    expect(find.text('major 7 / minor 1'), findsNothing);
    expect(find.text(t('load_failed_message')), findsOneWidget);

    beacons.failReads = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.text(t('load_failed_message')), findsNothing);
    expect(find.text('major 7 / minor 1'), findsOneWidget);
  });
}

class _FlakyBeacons extends BeaconRepository {
  _FlakyBeacons(super.db, super.user, super.logger);

  bool failReads = false;
  bool failUnregister = false;

  @override
  Future<List<CavePlaceBeacon>> getBeaconsForPlace(Uuid cavePlaceUuid) async {
    if (failReads) throw StateError('invented failure');
    return super.getBeaconsForPlace(cavePlaceUuid);
  }

  @override
  Future<void> unregisterBeacon(Uuid beaconUuid) async {
    if (failUnregister) throw StateError('invented failure');
    return super.unregisterBeacon(beaconUuid);
  }
}
