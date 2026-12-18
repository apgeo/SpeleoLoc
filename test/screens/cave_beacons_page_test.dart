import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_beacons_page.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The maintenance list of one cave's tags: what each row says about its
/// tag, which tags it leaves out, and what unassigning does.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late bool unregisterFails;

  setUp(() {
    unregisterFails = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        beaconRepositoryProvider.overrideWith(
          (ref) => _UnstableBeacons(
            () => unregisterFails,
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

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> open(WidgetTester tester, Uuid cave) => pumpScreenWithToasts(
    tester,
    container,
    CaveBeaconsPage(caveUuid: cave),
    routes: {cavePlaceRoute: (_) => const Scaffold(body: Text('place opened'))},
  );

  Future<List<BeaconWithPlace>> listed(WidgetTester tester, Uuid cave) => run(
    tester,
    () => container.read(beaconRepositoryProvider).getBeaconsForCave(cave),
  );

  testWidgets('a cave without tags says so', (tester) async {
    final (cave, _) = await run(
      tester,
      () => seedPlace(container, 'Invented Cave', 'Gallery'),
    );

    await open(tester, cave);

    expect(find.text(LocServ.inst.t('cave_beacons_empty')), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('lists this cave\'s tags by place title, and no other cave\'s', (
    tester,
  ) async {
    final cave = await run(tester, () async {
      final (cave, zeta) = await seedPlace(container, 'Invented Cave', 'Zeta');
      final alpha = await seedPlaceIn(container, cave, 'Alpha');
      await seedIBeacon(container, cave: cave, place: zeta, major: 7);
      await seedIBeacon(container, cave: cave, place: alpha, major: 8);
      final (otherCave, otherPlace) = await seedPlace(
        container,
        'Other Cave',
        'Elsewhere',
      );
      await seedIBeacon(
        container,
        cave: otherCave,
        place: otherPlace,
        major: 9,
      );
      return cave;
    });

    await open(tester, cave);

    final titles = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(ListTile),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Text &&
                  (w.data == 'Alpha' ||
                      w.data == 'Zeta' ||
                      w.data == 'Elsewhere'),
            ),
          ),
        )
        .map((t) => t.data)
        .toList();
    expect(titles, ['Alpha', 'Zeta']);
    expect(find.textContaining('major 8 / minor 1'), findsOneWidget);
    expect(find.textContaining('major 7 / minor 1'), findsOneWidget);
    expect(find.textContaining('major 9'), findsNothing);
    expect(
      find.textContaining('${LocServ.inst.t('beacon_last_seen')}: '),
      findsNWidgets(2),
    );
    expect(
      find.textContaining(LocServ.inst.t('beacon_never_seen')),
      findsWidgets,
    );
  });

  testWidgets('a Ruuvi row shows its readings, and a low battery is flagged '
      'only on a Ruuvi tag', (tester) async {
    final cave = await run(tester, () async {
      final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
      final low = await seedRuuvi(
        container,
        cave: cave,
        place: place,
        mac: 'AA:BB:CC:00:00:01',
        model: 'Invented Ruuvi',
      );
      await container
          .read(beaconRepositoryProvider)
          .updateHealth(
            low,
            batteryMv: 2400,
            temperatureC: 7.25,
            humidityPct: 98.5,
            pressureHpa: 950.0,
            firmwareVersion: '3.1',
          );
      final sump = await seedPlaceIn(container, cave, 'Sump');
      final fine = await seedRuuvi(
        container,
        cave: cave,
        place: sump,
        mac: 'AA:BB:CC:00:00:02',
      );
      await container
          .read(beaconRepositoryProvider)
          .updateHealth(fine, batteryMv: 2900);
      return cave;
    });

    await open(tester, cave);

    expect(
      find.textContaining('Invented Ruuvi · AA:BB:CC:00:00:01'),
      findsOneWidget,
    );
    expect(find.textContaining('fw 3.1'), findsOneWidget);
    expect(find.textContaining('2400 mV'), findsOneWidget);
    expect(find.textContaining('7.3 °C'), findsOneWidget);
    expect(find.textContaining('98.5 %'), findsOneWidget);
    expect(find.textContaining('950.0 hPa'), findsOneWidget);
    expect(find.byTooltip(LocServ.inst.t('ruuvi_low_battery')), findsOneWidget);
    expect(find.byIcon(Icons.battery_alert), findsOneWidget);
    expect(
      find.byTooltip(LocServ.inst.t('ruuvi_live_title')),
      findsNWidgets(2),
      reason: 'each Ruuvi tag opens its live readings',
    );
  });

  testWidgets('an iBeacon row offers no live readings', (tester) async {
    final cave = await run(tester, () async {
      final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
      await seedIBeacon(container, cave: cave, place: place);
      return cave;
    });

    await open(tester, cave);

    expect(find.byTooltip(LocServ.inst.t('ruuvi_live_title')), findsNothing);
    expect(find.byTooltip(LocServ.inst.t('beacon_unassign')), findsOneWidget);
    expect(find.byIcon(Icons.battery_alert), findsNothing);
  });

  testWidgets('tapping a row opens its cave place', (tester) async {
    final cave = await run(tester, () async {
      final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
      await seedIBeacon(container, cave: cave, place: place);
      return cave;
    });
    await open(tester, cave);

    await tester.tap(find.text('Hall'));
    await tester.pumpAndSettle();

    expect(find.text('place opened'), findsOneWidget);
  });

  group('unassigning', () {
    late Uuid cave;

    setUp(() => cave = Uuid.v7());

    Future<void> openWithOneTag(WidgetTester tester) async {
      cave = await run(tester, () async {
        final (cave, place) = await seedPlace(
          container,
          'Invented Cave',
          'Hall',
        );
        await seedIBeacon(container, cave: cave, place: place, major: 12);
        return cave;
      });
      await open(tester, cave);
      await tester.tap(find.byTooltip(LocServ.inst.t('beacon_unassign')));
      await tester.pumpAndSettle();
    }

    testWidgets('asks first, naming the tag, and cancelling keeps it', (
      tester,
    ) async {
      await openWithOneTag(tester);

      expect(
        find.text(
          LocServ.inst.t('beacon_unassign_confirm', {'identity': '12/1'}),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text(LocServ.inst.t('cancel')));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Hall'), findsOneWidget);
      expect(await listed(tester, cave), hasLength(1));
    });

    testWidgets('confirming removes the row and says so', (tester) async {
      await openWithOneTag(tester);

      await tester.tap(find.text(LocServ.inst.t('yes')));
      await settleWithRealTime(tester);

      expect(find.text(LocServ.inst.t('beacon_unregistered')), findsOneWidget);
      expect(find.text('Hall'), findsNothing);
      expect(find.text(LocServ.inst.t('cave_beacons_empty')), findsOneWidget);
      expect(await listed(tester, cave), isEmpty);
      await drainToasts(tester);
    });

    testWidgets('a failure says so and keeps the row', (tester) async {
      unregisterFails = true;
      await openWithOneTag(tester);

      await tester.tap(find.text(LocServ.inst.t('yes')));
      await settleWithRealTime(tester);

      expect(
        find.text(LocServ.inst.t('beacon_unregister_failed')),
        findsOneWidget,
      );
      expect(find.text('Hall'), findsOneWidget);
      expect(await listed(tester, cave), hasLength(1));
      await drainToasts(tester);
    });
  });
}

/// Unassigning fails as it would on a locked database while [_failing].
class _UnstableBeacons extends BeaconRepository {
  _UnstableBeacons(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<void> unregisterBeacon(Uuid beaconUuid) async {
    if (_failing()) throw StateError('invented failure');
    return super.unregisterBeacon(beaconUuid);
  }
}
