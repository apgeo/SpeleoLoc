import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_trip/trip_media_entrance_dialog.dart';
import 'package:speleoloc/services/trip_media/trip_media_entrance_plan.dart';
import 'package:speleoloc/utils/localization.dart';

import '../../support/layout_harness.dart';

/// What the question about entrance photos answers with: it can delete points
/// the caver recorded and move the trip's times, so nothing of that may happen
/// unless it was ticked. All points and times are invented.
void main() {
  useLayoutHarness();

  final place = Uuid.v7();
  final trip = Uuid.v7();
  final start = DateTime(2026, 10, 13, 9);
  final end = DateTime(2026, 10, 13, 17);
  final newStart = DateTime(2026, 10, 13, 8, 40);
  final newEnd = DateTime(2026, 10, 13, 17, 25);

  CaveTripPoint point(DateTime at, {Uuid? placeUuid}) => CaveTripPoint(
    uuid: Uuid.v7(),
    caveTripUuid: trip,
    cavePlaceUuid: placeUuid ?? place,
    scannedAt: at.millisecondsSinceEpoch,
  );

  TripMediaEntranceDecision? decision;
  var answered = false;

  setUp(() {
    decision = null;
    answered = false;
  });

  tearDown(() => LocServ.inst.setLocale('en'));

  String t(String key) => LocServ.inst.t(key);

  Future<void> show(
    WidgetTester tester,
    TripMediaEntrancePlan plan, {
    DateTime? tripEnd,
    Map<Uuid, String>? titles,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                decision = await TripMediaEntranceDialog.show(
                  context,
                  plan: plan,
                  tripStart: start,
                  tripEnd: tripEnd,
                  placeTitles: titles ?? {place: 'Invented mouth'},
                );
                answered = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  TripMediaEntrancePlan full(List<CaveTripPoint> points) =>
      TripMediaEntrancePlan(
        supersededPoints: points,
        proposedTripStart: newStart,
        proposedTripEnd: newEnd,
      );

  testWidgets('OK without touching anything deletes no point and moves no '
      'time', (tester) async {
    await show(tester, full([point(start), point(end)]), tripEnd: end);
    await tap(tester, find.text(t('ok')));

    expect(answered, isTrue);
    expect(decision!.deletePointUuids, isEmpty);
    expect(decision!.newTripStart, isNull);
    expect(decision!.newTripEnd, isNull);
  });

  testWidgets('cancel answers with nothing, whatever was ticked', (
    tester,
  ) async {
    await show(tester, full([point(start)]), tripEnd: end);
    await tap(tester, find.byType(CheckboxListTile));
    await tap(tester, find.text(t('trip_media_entrance_move_start')));
    await tap(tester, find.text(t('cancel')));

    expect(answered, isTrue);
    expect(decision, isNull);
  });

  testWidgets('only the ticked points are given up, and a tick taken back '
      'keeps its point', (tester) async {
    final first = point(start);
    final second = point(DateTime(2026, 10, 13, 12));
    final third = point(end);
    await show(tester, full([first, second, third]), tripEnd: end);
    final boxes = find.byType(CheckboxListTile);
    await tap(tester, boxes.at(0));
    await tap(tester, boxes.at(2));
    await tap(tester, boxes.at(0));
    await tap(tester, find.text(t('ok')));

    expect(decision!.deletePointUuids, [third.uuid]);
    expect(decision!.newTripStart, isNull);
    expect(decision!.newTripEnd, isNull);
  });

  testWidgets('each time moves only with its own switch', (tester) async {
    await show(tester, full(const []), tripEnd: end);
    expect(find.text('2026/10/13 09:00 → 2026/10/13 08:40'), findsOneWidget);
    expect(find.text('2026/10/13 17:00 → 2026/10/13 17:25'), findsOneWidget);
    await tap(tester, find.text(t('trip_media_entrance_move_end')));
    await tap(tester, find.text(t('ok')));

    expect(decision!.newTripStart, isNull);
    expect(decision!.newTripEnd, newEnd);
  });

  testWidgets('a trip still running has no end to move', (tester) async {
    await show(tester, full(const []));
    expect(find.text(t('trip_media_entrance_move_end')), findsNothing);
    await tap(tester, find.text(t('trip_media_entrance_move_start')));
    await tap(tester, find.text(t('ok')));

    expect(decision!.newTripStart, newStart);
    expect(decision!.newTripEnd, isNull);
  });

  testWidgets('a long list of points scrolls to the last one, which can be '
      'ticked', (tester) async {
    final points = [
      for (var i = 0; i < 40; i++) point(start.add(Duration(minutes: i))),
    ];
    await show(tester, full(points), tripEnd: end);
    expect(find.byType(CheckboxListTile), findsNWidgets(40));
    await tap(tester, find.byType(CheckboxListTile).last);
    await tap(tester, find.text(t('ok')));

    expect(decision!.deletePointUuids, [points.last.uuid]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('speaks Romanian, also for a point whose place is gone', (
    tester,
  ) async {
    await tester.runAsync(() => LocServ.inst.setLocale('ro'));
    await show(
      tester,
      full([point(start, placeUuid: Uuid.v7())]),
      tripEnd: end,
    );

    expect(find.text('Poze la intrare'), findsOneWidget);
    expect(find.text('Niciun punct ales'), findsOneWidget);
    expect(find.text('Mută începutul turei'), findsOneWidget);
  });
}
