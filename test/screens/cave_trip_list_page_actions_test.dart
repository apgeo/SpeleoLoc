import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip_list_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// A cave's trip list: the history, the active trip's card, and the toolbar
/// that starts, pauses, resumes, stops and opens the trip.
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

  /// Opens the list; a trip opened from it shows its id.
  Future<void> open(WidgetTester tester, Uuid cave) => pumpScreenWithToasts(
    tester,
    container,
    CaveTripListPage(caveUuid: cave),
    routes: {
      caveTripRoute: (context) => Scaffold(
        body: Text('trip ${ModalRoute.of(context)!.settings.arguments}'),
      ),
    },
  );

  Future<Uuid> seedCave(WidgetTester tester) =>
      run(tester, () => container.read(caveRepositoryProvider).addCave('Cave'));

  /// An ended trip in [cave] with [points] points.
  Future<Uuid> endedTrip(
    WidgetTester tester,
    Uuid cave,
    String title, {
    int points = 0,
  }) => run(tester, () async {
    final service = container.read(caveTripServiceProvider);
    final trip = await service.startTrip(cave, title);
    for (var i = 0; i < points; i++) {
      final place = await seedPlaceIn(container, cave, '$title place $i');
      await service.addPointAt(
        tripUuid: trip,
        cavePlaceUuid: place,
        at: DateTime(2026, 11, 1, 10, i),
      );
    }
    await service.stopTrip();
    return trip;
  });

  Future<Uuid> activeTrip(WidgetTester tester, Uuid cave) => run(
    tester,
    () => container.read(caveTripServiceProvider).startTrip(cave, 'Running'),
  );

  Finder button(String key) => find.text(LocServ.inst.t(key));

  testWidgets('a cave without trips says so and offers to start one', (
    tester,
  ) async {
    final cave = await seedCave(tester);

    await open(tester, cave);

    expect(button('trip_no_history'), findsOneWidget);
    expect(button('trip_start'), findsOneWidget);
    expect(button('trip_stop'), findsNothing);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('lists the ended trips with their point counts', (tester) async {
    final cave = await seedCave(tester);
    await endedTrip(tester, cave, 'First visit', points: 2);
    await endedTrip(tester, cave, 'Second visit');

    await open(tester, cave);

    expect(find.text('First visit'), findsOneWidget);
    expect(find.text('Second visit'), findsOneWidget);
    expect(
      find.text(LocServ.inst.plural('trip_points_short', 2, {'count': '2'})),
      findsOneWidget,
    );
    expect(
      find.text(LocServ.inst.plural('trip_points_short', 0, {'count': '0'})),
      findsOneWidget,
    );
    expect(button('trip_no_history'), findsNothing);
  });

  testWidgets('another cave\'s trips are not listed', (tester) async {
    final cave = await seedCave(tester);
    final other = await run(
      tester,
      () => container.read(caveRepositoryProvider).addCave('Other Cave'),
    );
    await endedTrip(tester, other, 'Elsewhere');

    await open(tester, cave);

    expect(find.text('Elsewhere'), findsNothing);
    expect(button('trip_no_history'), findsOneWidget);
  });

  testWidgets('tapping a trip opens it', (tester) async {
    final cave = await seedCave(tester);
    final trip = await endedTrip(tester, cave, 'First visit');
    await open(tester, cave);

    await tester.tap(find.text('First visit'));
    await tester.pumpAndSettle();

    expect(find.text('trip $trip'), findsOneWidget);
  });

  group('with a trip recording', () {
    late Uuid cave;
    late Uuid trip;

    setUp(() => cave = Uuid.v7());

    Future<void> openRecording(WidgetTester tester) async {
      cave = await seedCave(tester);
      trip = await activeTrip(tester, cave);
      await open(tester, cave);
    }

    testWidgets('the card names the trip and the toolbar offers Pause, '
        'Stop and View', (tester) async {
      await openRecording(tester);

      expect(find.text('Running'), findsOneWidget);
      expect(
        find.text(
          '${LocServ.inst.t('trip_active')} · 0 ${LocServ.inst.t('trip_points')}',
        ),
        findsOneWidget,
      );
      expect(button('trip_pause'), findsOneWidget);
      expect(button('trip_stop'), findsOneWidget);
      expect(button('trip_view'), findsOneWidget);
      expect(button('trip_start'), findsNothing);
      expect(
        button('trip_no_history'),
        findsNothing,
        reason: 'the card stands in for the empty history',
      );
    });

    testWidgets('Pause swaps to Resume, and Resume back', (tester) async {
      await openRecording(tester);
      final service = container.read(caveTripServiceProvider);

      await tester.tap(button('trip_pause'));
      await settleWithRealTime(tester);

      expect(service.isPausedNotifier.value, isTrue);
      expect(button('trip_resume'), findsOneWidget);
      expect(button('trip_pause'), findsNothing);
      expect(button('trip_paused'), findsOneWidget);

      await tester.tap(button('trip_resume'));
      await settleWithRealTime(tester);

      expect(service.isPausedNotifier.value, isFalse);
      expect(button('trip_pause'), findsOneWidget);
      expect(button('trip_resume'), findsNothing);
    });

    testWidgets('View and the card open the trip', (tester) async {
      await openRecording(tester);

      await tester.tap(button('trip_view'));
      await tester.pumpAndSettle();
      expect(find.text('trip $trip'), findsOneWidget);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await settleWithRealTime(tester);
      await tester.tap(find.text('Running'));
      await tester.pumpAndSettle();
      expect(find.text('trip $trip'), findsOneWidget);
    });

    testWidgets('Stop asks first, and declining keeps recording', (
      tester,
    ) async {
      await openRecording(tester);

      await tester.tap(button('trip_stop'));
      await tester.pumpAndSettle();
      expect(button('trip_stop_confirm'), findsOneWidget);
      await tester.tap(button('cancel'));
      await tester.pumpAndSettle();

      expect(
        container.read(caveTripServiceProvider).activeTripIdNotifier.value,
        trip,
      );
      expect(button('trip_stop'), findsOneWidget);
    });

    testWidgets('confirming Stop ends the trip, says so and lists it', (
      tester,
    ) async {
      await openRecording(tester);

      await tester.tap(button('trip_stop'));
      await tester.pumpAndSettle();
      await tester.tap(button('yes'));
      await settleWithRealTime(tester, rounds: 12);

      expect(
        container.read(caveTripServiceProvider).activeTripIdNotifier.value,
        isNull,
      );
      expect(button('trip_stopped'), findsOneWidget);
      expect(button('trip_start'), findsOneWidget);
      expect(button('trip_stop'), findsNothing);
      expect(find.text('Running'), findsOneWidget);
      expect(
        find.text(LocServ.inst.plural('trip_points_short', 0, {'count': '0'})),
        findsOneWidget,
        reason: 'the stopped trip is in the history now',
      );
      await drainToasts(tester);
    });
  });
}
