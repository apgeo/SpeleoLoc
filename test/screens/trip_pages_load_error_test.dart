import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip/trip_details_page.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/services/cave_trip_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// The trip page and the trip details page say so when the trip cannot be
/// read, offer a retry, and keep the details' save off until it was read:
/// saving the empty fields would replace the stored participants and notes.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyTrips trips;
  late Uuid trip;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        caveTripRepositoryProvider.overrideWith(
          (ref) => trips = _FlakyTrips(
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

  String t(String key) => LocServ.inst.t(key);

  Future<void> seed(WidgetTester tester) async {
    await tester.runAsync(() async {
      final cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      final service = container.read(caveTripServiceProvider);
      trip = await service.startTrip(cave, 'Invented trip');
      await service.stopTrip();
      trips = container.read(caveTripRepositoryProvider) as _FlakyTrips;
      await trips.updateTripDetails(
        trip,
        participants: 'Invented caver',
        details: 'Invented notes',
      );
    });
  }

  testWidgets('trip page: error view, retry, trip', (tester) async {
    await seed(tester);
    trips.failing = true;
    await pumpScreen(tester, container, CaveTripPage(tripUuid: trip));

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Invented trip'), findsNothing);

    trips.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text('Invented trip'), findsWidgets);
  });

  testWidgets('trip details: error view, save off, retry, fields', (
    tester,
  ) async {
    await seed(tester);
    trips.failing = true;
    await pumpScreen(tester, container, TripDetailsPage(tripUuid: trip));

    expect(find.byType(LoadErrorView), findsOneWidget);
    final save = find.widgetWithIcon(IconButton, Icons.save);
    expect(tester.widget<IconButton>(save).onPressed, isNull);

    trips.failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text('Invented notes'), findsOneWidget);
    expect(tester.widget<IconButton>(save).onPressed, isNotNull);
  });
}

class _FlakyTrips extends CaveTripRepository {
  _FlakyTrips(super.db, super.logger);

  bool failing = false;

  @override
  Future<CaveTrip?> findById(Uuid uuid) async {
    if (failing) throw StateError('invented failure');
    return super.findById(uuid);
  }
}
