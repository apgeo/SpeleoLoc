import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/beacon_tag_edit_page.dart';
import 'package:speleoloc/screens/beacon_tags_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// Tag management: every tag of every cave in one list, sorted by cave and
/// place, named by its title when it has one, and refreshed after the
/// editor changes a tag.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('beacon_tags_page_test');
    mockPathProvider(documents: root);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<void> open(WidgetTester tester) =>
      pumpScreen(tester, container, const BeaconTagsPage());

  testWidgets('says so when no tag is registered', (tester) async {
    await open(tester);

    expect(find.text(LocServ.inst.t('tag_management_empty')), findsOneWidget);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('lists tags by cave, then place, whichever the order of '
      'registration', (tester) async {
    await run(tester, () async {
      final (zCave, zPlace) = await seedPlace(
        container,
        'Zebra Cave',
        'Atrium',
      );
      final (aCave, bPlace) = await seedPlace(
        container,
        'Aardvark Cave',
        'Brink',
      );
      final aPlace = await seedPlaceIn(container, aCave, 'Apse');
      await seedIBeacon(container, cave: zCave, place: zPlace, major: 1);
      await seedIBeacon(container, cave: aCave, place: bPlace, major: 2);
      await seedIBeacon(container, cave: aCave, place: aPlace, major: 3);
    });

    await open(tester);

    final subtitles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .map((t) => ((t.subtitle! as Text).data!).split('\n').first)
        .toList();
    expect(subtitles, [
      'Aardvark Cave · Apse',
      'Aardvark Cave · Brink',
      'Zebra Cave · Atrium',
    ]);
  });

  testWidgets('a tag is named by its title, else its model, else its '
      'identity', (tester) async {
    await run(tester, () async {
      final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
      final titled = await seedIBeacon(
        container,
        cave: cave,
        place: place,
        major: 1,
        model: 'Invented Model',
      );
      await container
          .read(beaconRepositoryProvider)
          .updateTagInfo(titled, title: 'Left of the door', notes: null);
      await seedIBeacon(
        container,
        cave: cave,
        place: await seedPlaceIn(container, cave, 'Sump'),
        major: 2,
        model: 'Invented Model',
      );
      await seedIBeacon(
        container,
        cave: cave,
        place: await seedPlaceIn(container, cave, 'Tube'),
        major: 3,
      );
      await seedRuuvi(
        container,
        cave: cave,
        place: await seedPlaceIn(container, cave, 'Wall'),
        mac: 'AA:BB:CC:00:00:09',
      );
    });

    await open(tester);

    expect(find.text('Left of the door'), findsOneWidget);
    expect(find.text('Invented Model'), findsOneWidget);
    expect(find.text('major 3 / minor 1'), findsOneWidget);
    expect(find.text('AA:BB:CC:00:00:09'), findsOneWidget);
    expect(find.textContaining('AA:BB:CC:00:00:09 · '), findsOneWidget);
    expect(
      find.textContaining(LocServ.inst.t('beacon_never_seen')),
      findsNWidgets(4),
    );
  });

  testWidgets('a title saved in the editor shows when the list returns', (
    tester,
  ) async {
    await run(tester, () async {
      final (cave, place) = await seedPlace(container, 'Invented Cave', 'Hall');
      await seedIBeacon(container, cave: cave, place: place, model: 'Plain');
    });
    await open(tester);

    await tester.tap(find.text('Plain'));
    await settleWithRealTime(tester);
    expect(find.byType(BeaconTagEditPage), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'Renamed tag');
    await tester.tap(find.byTooltip(LocServ.inst.t('save')));
    await settleWithRealTime(tester, rounds: 12);

    expect(find.byType(BeaconTagEditPage), findsNothing);
    expect(find.text('Renamed tag'), findsOneWidget);
    expect(find.text('Plain'), findsNothing);
  });
}
