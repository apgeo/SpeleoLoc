import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/scanner_page.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/log_points_scanner.dart';

import '../support/scan_flow_harness.dart';

typedef H = ScanFlowHarness;

/// "Log points" records label after label without leaving the scanner, and
/// never records a point the caver was not told about.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(H.setUpChannels);

  final h = ScanFlowHarness()..homeActions['log'] = openLogPointsScanner;
  setUp(h.open);
  tearDown(h.close);

  Future<int> pointCount(WidgetTester tester, Uuid trip) async =>
      (await tester.runAsync(
        () => h.container.read(caveTripRepositoryProvider).getTripPoints(trip),
      ))!.length;

  testWidgets('records label after label without leaving the scanner, '
      'naming the place and its point number', (tester) async {
    await h.seed(tester);
    final trip = (await tester.runAsync(
      () => h.trips.startTrip(h.cave, 'Trip'),
    ))!;
    await h.host(tester);

    await H.tap(tester, find.text('log'));
    expect(find.text(LocServ.inst.t('log_points')), findsOneWidget);

    await H.read(tester, 'c1');
    expect(find.text('Chamber 1 · point 1'), findsOneWidget);

    await H.read(tester, 'c2');
    expect(find.text('Chamber 2 · point 2'), findsOneWidget);
    expect(find.byType(ScannerPage), findsOneWidget);
    expect(await pointCount(tester, trip), 2);

    H.back(tester);
    await H.settle(tester);
    expect(find.text('home'), findsOneWidget);
    await H.drain(tester);
  });

  testWidgets('while paused says so inside the scanner and offers Resume', (
    tester,
  ) async {
    await h.seed(tester);
    final trip = (await tester.runAsync(() async {
      final id = await h.trips.startTrip(h.cave, 'Trip');
      await h.trips.pauseTrip();
      return id;
    }))!;
    await h.host(tester);

    await H.tap(tester, find.text('log'));
    await H.read(tester, 'c1');
    expect(
      find.text(LocServ.inst.t('trip_point_not_recorded_paused')),
      findsOneWidget,
    );
    expect(await pointCount(tester, trip), 0);

    await H.tap(tester, find.text(LocServ.inst.t('trip_resume')));
    expect(h.trips.isPausedNotifier.value, isFalse);

    await H.read(tester, 'c1');
    expect(find.text('Chamber 1 · point 1'), findsOneWidget);
    expect(await pointCount(tester, trip), 1);
    await H.drain(tester);
  });

  testWidgets('a label from another cave is not logged', (tester) async {
    await h.seed(tester);
    final trip = (await tester.runAsync(() async {
      final other = await h.container
          .read(caveRepositoryProvider)
          .addCave('Other Cave');
      await h.db
          .into(h.db.cavePlaces)
          .insert(
            CavePlacesCompanion.insert(
              uuid: Uuid.v7(),
              title: 'Elsewhere',
              caveUuid: other,
              qrCodeResourceIdentifier: const Value('o1'),
            ),
          );
      return h.trips.startTrip(h.cave, 'Trip');
    }))!;
    await h.host(tester);

    await H.tap(tester, find.text('log'));
    await H.read(tester, 'o1');

    expect(find.text(LocServ.inst.t('retry')), findsOneWidget);
    expect(await pointCount(tester, trip), 0);
    await H.drain(tester);
  });

  testWidgets('an unknown multi-kilobyte label is echoed cut and without '
      'bidi overrides or control characters', (tester) async {
    await h.seed(tester);
    await tester.runAsync(() => h.trips.startTrip(h.cave, 'Trip'));
    await h.host(tester);

    await H.tap(tester, find.text('log'));
    await H.read(tester, 'zz\u202E\u0007${'x' * 4000}');

    final shown = tester
        .widget<Text>(
          find.textContaining(LocServ.inst.t('cave_place_not_found')),
        )
        .data!;
    expect(shown.length, lessThan(200));
    expect(shown, contains('…'));
    expect(shown, contains('zz��xxx'));
    expect(shown, isNot(contains('\u202E')));
    expect(shown, isNot(contains('\u0007')));
    await H.drain(tester);
  });

  testWidgets('ending the trip at the entrance closes the scanner', (
    tester,
  ) async {
    await h.seed(tester);
    await tester.runAsync(() => h.trips.startTrip(h.cave, 'Trip'));
    await h.host(tester);

    await H.tap(tester, find.text('log'));
    await H.read(tester, 'en');
    await H.tap(tester, find.text(LocServ.inst.t('trip_end_dialog_end')));

    expect(h.trips.activeTripIdNotifier.value, isNull);
    expect(find.byType(ScannerPage), findsNothing);
    expect(find.text('home'), findsOneWidget);
    await H.drain(tester);
  });

  testWidgets('with no trip recording, says so and opens no scanner', (
    tester,
  ) async {
    await h.seed(tester);
    await h.host(tester);

    await H.tap(tester, find.text('log'));

    expect(find.byType(ScannerPage), findsNothing);
    expect(find.text(LocServ.inst.t('log_points_no_trip')), findsOneWidget);
    await H.drain(tester);
  });
}
