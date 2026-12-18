import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip_log_page.dart';
import 'package:speleoloc/services/cave_trip_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_log_method.dart';
import 'package:speleoloc/services/trip_log_update.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The trip log page: it opens on the trip's log, saves what was typed, and
/// regenerates the log in another method only after asking.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late bool readsFail;

  setUp(() {
    readsFail = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveTripRepositoryProvider.overrideWith(
          (ref) => _UnstableTrips(
            () => readsFail,
            ref.watch(appDatabaseProvider),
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

  /// An ended trip that visited one place, so its log has entries.
  Future<Uuid> endedTrip(WidgetTester tester) => run(tester, () async {
    final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
    final service = container.read(caveTripServiceProvider);
    final trip = await service.startTrip(cave, 'Invented Trip');
    await service.addPointAt(
      tripUuid: trip,
      cavePlaceUuid: place,
      at: DateTime.now(),
      logUpdate: TripLogUpdate.regenerate,
    );
    await service.stopTrip();
    return trip;
  });

  Future<String?> storedLog(WidgetTester tester, Uuid trip) => run(
    tester,
    () async =>
        (await container.read(caveTripRepositoryProvider).findById(trip))?.log,
  );

  /// Opens the page over a host page, so leaving it can be seen.
  Future<void> open(WidgetTester tester, Uuid trip) async {
    await pumpScreenWithToasts(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => CaveTripLogPage(tripUuid: trip),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
      routes: {
        tripLogSettingsRoute: (_) =>
            const Scaffold(body: Text('log settings opened')),
      },
    );
    await tester.tap(find.text('open'));
    await settleWithRealTime(tester);
  }

  String editorText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('opens on the trip\'s log, with the setting in view', (
    tester,
  ) async {
    final trip = await endedTrip(tester);
    final log = (await storedLog(tester, trip))!;
    expect(log, isNotEmpty);

    await open(tester, trip);

    expect(editorText(tester), log);
    expect(find.text(LocServ.inst.t('trip_log_mode_keeps')), findsOneWidget);
  });

  testWidgets('the setting link opens the trip log settings', (tester) async {
    final trip = await endedTrip(tester);
    await open(tester, trip);

    await tester.tap(find.byTooltip(LocServ.inst.t('trip_log_settings_link')));
    await settleWithRealTime(tester);

    expect(find.text('log settings opened'), findsOneWidget);
  });

  testWidgets('saving stores the text, says so and closes the page', (
    tester,
  ) async {
    final trip = await endedTrip(tester);
    await open(tester, trip);

    await tester.enterText(find.byType(TextField), 'Met the rescue team.');
    await tester.tap(find.byTooltip(LocServ.inst.t('save')));
    await settleWithRealTime(tester);
    await tester.pumpAndSettle();

    expect(find.byType(CaveTripLogPage), findsNothing);
    expect(find.text(LocServ.inst.t('trip_log_saved')), findsOneWidget);
    expect(await storedLog(tester, trip), 'Met the rescue team.');
    await drainToasts(tester);
  });

  group('changing the method', () {
    Future<void> choose(WidgetTester tester, TripLogMethod method) async {
      await tester.tap(
        find.byTooltip(LocServ.inst.t('trip_log_method_picker_tooltip')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(LocServ.inst.t(method.i18nKey)));
      await tester.pumpAndSettle();
    }

    Future<TripLogMethod> activeMethod(WidgetTester tester) => run(
      tester,
      () => container.read(currentUserServiceProvider).getTripLogMethod(),
    );

    testWidgets('asks first, and cancelling leaves the text and the method', (
      tester,
    ) async {
      final trip = await endedTrip(tester);
      final before = await activeMethod(tester);
      await open(tester, trip);
      await tester.enterText(find.byType(TextField), 'Typed by hand.');

      await choose(tester, TripLogMethod.values.firstWhere((m) => m != before));
      expect(
        find.text(LocServ.inst.t('trip_log_method_change_confirm_title')),
        findsOneWidget,
      );
      await tester.tap(find.text(LocServ.inst.t('cancel')));
      await tester.pumpAndSettle();

      expect(editorText(tester), 'Typed by hand.');
      expect(await activeMethod(tester), before);
    });

    testWidgets('choosing the active method asks nothing', (tester) async {
      final trip = await endedTrip(tester);
      final active = await activeMethod(tester);
      await open(tester, trip);

      await choose(tester, active);

      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('confirming regenerates the log in the new method', (
      tester,
    ) async {
      final trip = await endedTrip(tester);
      final before = await activeMethod(tester);
      final target = TripLogMethod.values.firstWhere((m) => m != before);
      final oldLog = (await storedLog(tester, trip))!;
      await open(tester, trip);
      await tester.enterText(find.byType(TextField), 'Typed by hand.');

      await choose(tester, target);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(
            LocServ.inst.t('trip_log_method_change_confirm_ok'),
          ),
        ),
      );
      await settleWithRealTime(tester, rounds: 12);

      final newLog = (await storedLog(tester, trip))!;
      expect(await activeMethod(tester), target);
      expect(newLog, isNot(oldLog), reason: 'each method words the log anew');
      expect(editorText(tester), newLog);
      expect(find.text('Typed by hand.'), findsNothing);
    });
  });

  group('points logged while the page is open', () {
    /// A trip being recorded that has reached one place; returns the trip
    /// and a second place of the same cave, not visited yet.
    Future<(Uuid, Uuid)> liveTrip(WidgetTester tester) => run(tester, () async {
      final (cave, hall) = await seedPlace(container, 'Invented Cave', 'Hall');
      final gallery = await seedPlaceIn(container, cave, 'Gallery');
      final service = container.read(caveTripServiceProvider);
      final trip = await service.startTrip(cave, 'Invented Trip');
      await service.recordPoint(hall);
      return (trip, gallery);
    });

    Future<void> logPoint(WidgetTester tester, Uuid place) async {
      await run(
        tester,
        () => container.read(caveTripServiceProvider).recordPoint(place),
      );
      await settleWithRealTime(tester);
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.byTooltip(LocServ.inst.t('save')));
      await settleWithRealTime(tester);
      await tester.pumpAndSettle();
    }

    testWidgets('saving keeps the line of a point logged after the page '
        'opened', (tester) async {
      final (trip, gallery) = await liveTrip(tester);
      await open(tester, trip);
      final loaded = editorText(tester);
      await tester.enterText(find.byType(TextField), '$loaded\nMet the team.');

      await logPoint(tester, gallery);
      expect(
        find.text(LocServ.inst.t('trip_log_changed_appended')),
        findsOneWidget,
      );
      await save(tester);

      final log = (await storedLog(tester, trip))!;
      expect(log, contains('Hall'));
      expect(log, contains('Met the team.'));
      expect(log, contains('Gallery'), reason: 'the point logged meanwhile');
      expect(find.text(LocServ.inst.t('trip_log_saved')), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('an editor left untouched follows the log', (tester) async {
      final (trip, gallery) = await liveTrip(tester);
      await open(tester, trip);

      await logPoint(tester, gallery);

      expect(editorText(tester), await storedLog(tester, trip));
      expect(editorText(tester), contains('Gallery'));
      expect(
        find.text(LocServ.inst.t('trip_log_changed_appended')),
        findsNothing,
      );
    });

    testWidgets('a log rewritten meanwhile keeps the caver\'s text and is '
        'marked out of date', (tester) async {
      final (trip, _) = await liveTrip(tester);
      await open(tester, trip);
      await tester.enterText(find.byType(TextField), 'Typed by hand.');

      await run(
        tester,
        () => container
            .read(caveTripRepositoryProvider)
            .updateTripLog(trip, 'Rewritten elsewhere.'),
      );
      await settleWithRealTime(tester);
      expect(
        find.text(LocServ.inst.t('trip_log_changed_rewritten')),
        findsOneWidget,
      );
      await save(tester);

      expect(await storedLog(tester, trip), 'Typed by hand.');
      final row = await run(
        tester,
        () => container.read(caveTripRepositoryProvider).findById(trip),
      );
      expect(row!.logStaleSince, isNotNull);
      expect(
        find.text(LocServ.inst.t('trip_log_saved_behind')),
        findsOneWidget,
      );
      await drainToasts(tester);
    });
  });

  testWidgets('a read that fails says so and retries', (tester) async {
    final trip = await endedTrip(tester);
    final log = (await storedLog(tester, trip))!;
    readsFail = true;

    await open(tester, trip);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.save))
          .onPressed,
      isNull,
      reason: 'saving now would store an empty log over the real one',
    );

    readsFail = false;
    await tester.tap(find.text(LocServ.inst.t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(editorText(tester), log);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.save))
          .onPressed,
      isNotNull,
    );
  });
}

/// Reading a trip fails as it would on a locked database while [_failing].
class _UnstableTrips extends CaveTripRepository {
  _UnstableTrips(this._failing, super.db, super.logger);

  final bool Function() _failing;

  @override
  Future<CaveTrip?> findById(Uuid id) async {
    if (_failing()) throw StateError('invented failure');
    return super.findById(id);
  }
}
