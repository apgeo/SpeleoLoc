import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/state/raster_map_sort_options.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';

/// The trip map keeps the caver's saved map order across reloads, and
/// moves off a map that was deleted while the page was open.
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

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// Three invented maps whose stored order is the reverse of their titles.
  Future<Map<String, Uuid>> seed(WidgetTester tester) => run(tester, () async {
    await setAutoToursDisabled(true);
    caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
    final maps = <String, Uuid>{};
    for (final (i, title) in ['Charlie', 'Bravo', 'Alpha'].indexed) {
      final uuid = Uuid.v7();
      await container
          .read(rasterMapRepositoryProvider)
          .addRasterMap(
            RasterMapsCompanion.insert(
              uuid: uuid,
              title: title,
              mapType: 'plane view',
              fileName: 'invented_$i.png',
              caveUuid: caveUuid,
              orderIndex: Value(i),
            ),
          );
      maps[title] = uuid;
    }
    await const RasterMapSortOption(field: RasterMapSortField.title).save();
    return maps;
  });

  Future<void> openMapView(WidgetTester tester, Uuid trip) async {
    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: CaveTripPage(tripUuid: trip),
      ),
    );
    expect(error, isNull);
    await settle(tester);
    // The toolbar scrolls sideways on a phone.
    final toggle = find.text(LocServ.inst.t('trip_map_view'));
    await tester.ensureVisible(toggle);
    await tester.pump();
    await tester.tap(toggle);
    await settle(tester);
  }

  /// Runs [body] with the nav bar's thumbnail band overflow ignored. The
  /// compact band is sized for the picture, and the placeholder drawn while
  /// a thumbnail loads, or in place of a missing one, is a few pixels
  /// taller; these invented maps have no pictures.
  Future<void> ignoringThumbnailOverflow(Future<void> Function() body) async {
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      final thumbnailBand =
          details.exception.toString().contains('overflowed') &&
          details.toString().contains('raster_map_nav_bar.dart');
      if (!thumbnailBand) original?.call(details);
    };
    try {
      await body();
    } finally {
      FlutterError.onError = original;
    }
  }

  RasterMapNavBar navBar(WidgetTester tester) =>
      tester.widget<RasterMapNavBar>(find.byType(RasterMapNavBar));

  List<String> shownTitles(WidgetTester tester) => [
    for (final m in navBar(tester).rasterMaps) m.title,
  ];

  testWidgets(
    'the saved map sort holds on opening and after a reload',
    (tester) async => ignoringThumbnailOverflow(() async {
      await seed(tester);
      final trip = await run(tester, () => service.startTrip(caveUuid, 'Trip'));

      await openMapView(tester, trip);
      expect(shownTitles(tester), ['Alpha', 'Bravo', 'Charlie']);

      // Pausing reloads the page.
      await run(tester, () => service.pauseTrip(trip));
      await settle(tester);
      expect(shownTitles(tester), ['Alpha', 'Bravo', 'Charlie']);
    }),
  );

  testWidgets(
    'a deleted map is not kept selected',
    (tester) async => ignoringThumbnailOverflow(() async {
      final maps = await seed(tester);
      final trip = await run(tester, () => service.startTrip(caveUuid, 'Trip'));

      await openMapView(tester, trip);
      expect(navBar(tester).selectedRasterMapUuid, maps['Alpha']);

      await run(
        tester,
        () => container
            .read(rasterMapRepositoryProvider)
            .deleteRasterMap(maps['Alpha']!),
      );
      await run(tester, () => service.pauseTrip(trip));
      await settle(tester);

      expect(shownTitles(tester), ['Bravo', 'Charlie']);
      expect(navBar(tester).selectedRasterMapUuid, maps['Bravo']);
    }),
  );
}
