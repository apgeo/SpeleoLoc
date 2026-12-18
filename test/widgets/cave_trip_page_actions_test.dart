import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/cave_trip_store.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_state_repository.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// The trip page's actions reach the trip on screen, never the one this
/// device happens to be recording, and restarting an ended trip asks first.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late CaveTripService service;
  late Uuid caveUuid;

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

  // The screen's product tour would otherwise cover the toolbar.
  Future<void> seedCave(WidgetTester tester) => run(tester, () async {
    await setAutoToursDisabled(true);
    caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
  });

  Future<CaveTrip> row(WidgetTester tester, Uuid uuid) => run(
    tester,
    () async =>
        (await container.read(caveTripRepositoryProvider).findById(uuid))!,
  );

  /// Another phone's recording, received still open through an installation.
  /// Received rows are stored with no device of their own, as the SilexGIS
  /// download stores them.
  Future<Uuid> openElsewhere(WidgetTester tester) => run(tester, () async {
    final uuid = await CaveTripStore(db).insertCaveTrip(
      caveUuid: caveUuid,
      title: 'Other phone',
      startedAt: DateTime(2026, 10, 1, 9).millisecondsSinceEpoch,
      authorUuid: await container
          .read(currentUserServiceProvider)
          .currentOrSystem(),
    );
    await SilexgisTripStateRepository(db).recordDownloaded(
      'invented-profile',
      SilexgisTripState(entityUuid: uuid, recordingUuid: uuid, received: true),
    );
    return uuid;
  });

  Future<void> moveWindow(
    Uuid trip, {
    DateTime? startedAt,
    DateTime? endedAt,
  }) async => CaveTripStore(db).updateCaveTripWindow(
    trip,
    startedAt: startedAt?.millisecondsSinceEpoch,
    endedAt: endedAt?.millisecondsSinceEpoch,
    authorUuid: await container
        .read(currentUserServiceProvider)
        .currentOrSystem(),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester, Uuid uuid) async {
    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: CaveTripPage(tripUuid: uuid),
      ),
    );
    expect(error, isNull);
    await settle(tester);
  }

  testWidgets('another phone\'s open recording offers no Stop or Pause', (
    tester,
  ) async {
    await seedCave(tester);
    await run(tester, () => service.startTrip(caveUuid, 'Mine'));
    final other = await openElsewhere(tester);

    await open(tester, other);

    expect(find.text(LocServ.inst.t('trip_stop')), findsNothing);
    expect(find.text(LocServ.inst.t('trip_pause')), findsNothing);
    expect(find.text(LocServ.inst.t('trip_restart')), findsNothing);
    expect(find.text(LocServ.inst.t('trip_open_not_here')), findsOneWidget);
  });

  testWidgets('an open trip another phone is named as recording offers no '
      'Stop', (tester) async {
    await seedCave(tester);
    await run(tester, () => service.startTrip(caveUuid, 'Mine'));
    final other = await run(
      tester,
      () async => CaveTripStore(db).insertCaveTrip(
        caveUuid: caveUuid,
        title: 'Other device',
        startedAt: DateTime(2026, 10, 1, 9).millisecondsSinceEpoch,
        authorUuid: await container
            .read(currentUserServiceProvider)
            .currentOrSystem(),
        deviceUuid: Uuid.v7(),
      ),
    );

    await open(tester, other);

    expect(find.text(LocServ.inst.t('trip_stop')), findsNothing);
    expect(find.text(LocServ.inst.t('trip_open_not_here')), findsOneWidget);
  });

  testWidgets('an open trip with no recording device offers Stop, which ends '
      'that trip only', (tester) async {
    await seedCave(tester);
    final mine = await run(tester, () => service.startTrip(caveUuid, 'Mine'));
    final unknown = await run(
      tester,
      () async => CaveTripStore(db).insertCaveTrip(
        caveUuid: caveUuid,
        title: 'No device',
        startedAt: DateTime(2026, 10, 1, 9).millisecondsSinceEpoch,
        authorUuid: await container
            .read(currentUserServiceProvider)
            .currentOrSystem(),
      ),
    );

    await open(tester, unknown);

    expect(find.text(LocServ.inst.t('trip_stop')), findsOneWidget);
    expect(find.text(LocServ.inst.t('trip_pause')), findsNothing);
    expect(find.text(LocServ.inst.t('trip_restart')), findsNothing);

    await tester.tap(find.text(LocServ.inst.t('trip_stop')));
    await settle(tester);
    expect(
      find.text(LocServ.inst.t('trip_end_dialog_title', {'cave': 'Cave'})),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('end_trip_confirm')));
    await settle(tester);

    expect((await row(tester, unknown)).tripEndedAt, isNotNull);
    expect((await row(tester, mine)).tripEndedAt, isNull);
    expect(service.activeTripIdNotifier.value, mine);
  });

  testWidgets('the recording trip offers Stop and Pause', (tester) async {
    await seedCave(tester);
    final mine = await run(tester, () => service.startTrip(caveUuid, 'Mine'));

    await open(tester, mine);

    expect(find.text(LocServ.inst.t('trip_stop')), findsOneWidget);
    expect(find.text(LocServ.inst.t('trip_pause')), findsOneWidget);
  });

  testWidgets('Stop asks, names the cave, and keeping leaves the trip '
      'recording', (tester) async {
    await seedCave(tester);
    final mine = await run(tester, () => service.startTrip(caveUuid, 'Mine'));
    await open(tester, mine);

    await tester.tap(find.text(LocServ.inst.t('trip_stop')));
    await settle(tester);
    expect(
      find.text(LocServ.inst.t('trip_end_dialog_title', {'cave': 'Cave'})),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('end_trip_keep')));
    await settle(tester);

    expect((await row(tester, mine)).tripEndedAt, isNull);
    expect(service.activeTripIdNotifier.value, mine);

    await tester.tap(find.text(LocServ.inst.t('trip_stop')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('end_trip_confirm')));
    await settle(tester);

    expect((await row(tester, mine)).tripEndedAt, isNotNull);
    expect(service.activeTripIdNotifier.value, isNull);
  });

  testWidgets('Delete on another phone\'s trip leaves the recording one '
      'running', (tester) async {
    await seedCave(tester);
    final mine = await run(tester, () => service.startTrip(caveUuid, 'Mine'));
    final other = await openElsewhere(tester);
    await open(tester, other);

    await tester.tap(find.byIcon(Icons.more_vert));
    await settle(tester);
    await tester.tap(find.text(LocServ.inst.t('trip_delete')));
    await settle(tester);
    await tester.tap(find.text(LocServ.inst.t('yes')));
    await settle(tester);

    expect(
      await run(
        tester,
        () => container.read(caveTripRepositoryProvider).findById(other),
      ),
      isNull,
    );
    expect(service.activeTripIdNotifier.value, mine);
    expect((await row(tester, mine)).tripEndedAt, isNull);
  });

  testWidgets('Restart asks before replacing the times', (tester) async {
    await seedCave(tester);
    final ended = await run(tester, () async {
      final uuid = await service.startTrip(caveUuid, 'Old');
      await service.stopTrip();
      return uuid;
    });
    final before = await row(tester, ended);
    await open(tester, ended);

    await tester.tap(find.text(LocServ.inst.t('trip_restart')));
    await settle(tester);
    expect(
      find.text(LocServ.inst.t('trip_restart_confirm_title')),
      findsOneWidget,
    );
    await tester.tap(find.text(LocServ.inst.t('cancel')));
    await settle(tester);

    final after = await row(tester, ended);
    expect(after.tripStartedAt, before.tripStartedAt);
    expect(after.tripEndedAt, before.tripEndedAt);
    expect(service.activeTripIdNotifier.value, isNull);

    await tester.tap(find.text(LocServ.inst.t('trip_restart')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('trip_restart_confirm')));
    await settle(tester);

    expect((await row(tester, ended)).tripEndedAt, isNull);
    expect(service.activeTripIdNotifier.value, ended);
  });

  testWidgets('Restart is refused while another trip records', (tester) async {
    await seedCave(tester);
    final ended = await run(tester, () async {
      final uuid = await service.startTrip(caveUuid, 'Old');
      await service.stopTrip();
      return uuid;
    });
    final running = await run(tester, () => service.startTrip(caveUuid, 'Now'));
    await open(tester, ended);

    await tester.tap(find.text(LocServ.inst.t('trip_restart')));
    await settle(tester);

    expect(
      find.text(LocServ.inst.t('trip_restart_confirm_title')),
      findsNothing,
    );
    expect(service.activeTripIdNotifier.value, running);
    expect((await row(tester, ended)).tripEndedAt, isNotNull);
  });

  testWidgets('the trip recording here offers Log points', (tester) async {
    await seedCave(tester);
    final mine = await run(tester, () => service.startTrip(caveUuid, 'Mine'));

    await open(tester, mine);

    expect(find.text(LocServ.inst.t('log_points')), findsOneWidget);
  });

  testWidgets('another phone\'s open recording offers no Log points', (
    tester,
  ) async {
    await seedCave(tester);
    await run(tester, () => service.startTrip(caveUuid, 'Mine'));
    final other = await openElsewhere(tester);

    await open(tester, other);

    expect(find.text(LocServ.inst.t('log_points')), findsNothing);
  });

  testWidgets('Rename stores the new name and closes its dialog cleanly', (
    tester,
  ) async {
    await seedCave(tester);
    final mine = await run(tester, () => service.startTrip(caveUuid, 'Mine'));
    await open(tester, mine);

    await tester.tap(find.byIcon(Icons.more_vert));
    await settle(tester);
    await tester.tap(find.text(LocServ.inst.t('trip_rename')));
    await settle(tester);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      ' Renamed ',
    );
    await tester.tap(find.text(LocServ.inst.t('ok')));
    await settle(tester);

    expect(tester.takeException(), isNull);
    expect((await row(tester, mine)).title, 'Renamed');
  });

  group('editing the times when the trip changed under the dialog', () {
    final started = DateTime(2026, 10, 1, 9, 0, 30);
    final ended = DateTime(2026, 10, 1, 10, 30, 30);

    // An ended trip whose times are not on a whole minute, so that taking
    // the pickers' values as they are changes them.
    Future<Uuid> endedTrip(WidgetTester tester) => run(tester, () async {
      final uuid = await service.startTrip(caveUuid, 'Old');
      await service.stopTrip();
      await moveWindow(uuid, startedAt: started, endedAt: ended);
      return uuid;
    });

    Future<void> openWithToasts(WidgetTester tester, Uuid uuid) async {
      final error = await LayoutHarness.renderAndCatch(
        tester,
        deviceProfiles[1],
        () => Stack(
          children: [
            Positioned.fill(
              child: UncontrolledProviderScope(
                container: container,
                child: CaveTripPage(tripUuid: uuid),
              ),
            ),
            const AppToastHost(),
          ],
        ),
      );
      expect(error, isNull);
      await settle(tester);
    }

    Future<void> openTimesDialog(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_vert));
      await settle(tester);
      await tester.tap(find.text(LocServ.inst.t('trip_window_title')));
      await settle(tester);
    }

    /// Takes the date and time a row offers, which drops the seconds.
    Future<void> pickAsOffered(WidgetTester tester, String label) async {
      await tester.tap(find.text(label));
      await settle(tester);
      for (final picker in [DatePickerDialog, TimePickerDialog]) {
        await tester.tap(
          find.descendant(of: find.byType(picker), matching: find.text('OK')),
        );
        await settle(tester);
      }
    }

    // A toast removes itself after its duration; the test must not end first.
    Future<void> letToastsExpire(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('an end set on a trip restarted meanwhile says so', (
      tester,
    ) async {
      await seedCave(tester);
      final uuid = await endedTrip(tester);
      await openWithToasts(tester, uuid);
      await openTimesDialog(tester);
      await pickAsOffered(tester, LocServ.inst.t('trip_ended'));

      await run(tester, () => service.restartTrip(uuid));
      await tester.tap(find.widgetWithText(TextButton, LocServ.inst.t('ok')));
      await settle(tester);

      expect(
        find.text(LocServ.inst.t('trip_window_end_while_live')),
        findsOneWidget,
      );
      expect(find.text(LocServ.inst.t('error_unexpected')), findsNothing);
      expect((await row(tester, uuid)).tripEndedAt, isNull);
      await letToastsExpire(tester);
    });

    testWidgets('a start past an end that moved meanwhile says so', (
      tester,
    ) async {
      await seedCave(tester);
      final uuid = await endedTrip(tester);
      await openWithToasts(tester, uuid);
      await openTimesDialog(tester);
      await pickAsOffered(tester, LocServ.inst.t('trip_started'));

      await run(
        tester,
        () => moveWindow(uuid, endedAt: DateTime(2026, 10, 1, 8)),
      );
      await tester.tap(find.widgetWithText(TextButton, LocServ.inst.t('ok')));
      await settle(tester);

      expect(find.text(LocServ.inst.t('trip_window_inverted')), findsOneWidget);
      expect(find.text(LocServ.inst.t('error_unexpected')), findsNothing);
      await letToastsExpire(tester);
    });

    testWidgets('restarting while another trip started recording says which', (
      tester,
    ) async {
      await seedCave(tester);
      final uuid = await endedTrip(tester);
      await openWithToasts(tester, uuid);

      await tester.tap(find.text(LocServ.inst.t('trip_restart')));
      await settle(tester);
      final running = await run(
        tester,
        () => service.startTrip(caveUuid, 'Now'),
      );
      await tester.tap(find.byKey(const ValueKey('trip_restart_confirm')));
      await settle(tester);

      expect(service.activeTripIdNotifier.value, running);
      expect(
        find.text(
          LocServ.inst.t('trip_restart_other_running', {'trip': 'Now'}),
        ),
        findsOneWidget,
      );
      expect(find.text(LocServ.inst.t('error_unexpected')), findsNothing);
      await letToastsExpire(tester);
    });
  });
}
