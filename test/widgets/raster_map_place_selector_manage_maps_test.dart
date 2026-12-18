import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/raster_map_place_selector.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// Opening "Manage raster maps" with a point tapped but not yet saved: the
/// maps page can delete the map that point was tapped on.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory documents;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    documents = Directory.systemTemp.createTempSync('speleoloc_manage_maps_');
    mockPathProvider(documents: documents);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    documents.deleteSync(recursive: true);
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  Future<List<CavePlaceToRasterMapDefinition>> definitionsOn(
    WidgetTester tester,
    Uuid map,
  ) => run(
    tester,
    () => container
        .read(definitionRepositoryProvider)
        .getDefinitionsForRasterMaps([map]),
  );

  testWidgets('a point tapped on a map deleted from the maps page is not '
      'saved on the map shown next', (tester) async {
    final (mapA, mapB, hall) = await run(tester, () async {
      await setAutoToursDisabled(true);
      final caves = container.read(caveRepositoryProvider);
      final cave = await caves.addCave('Invented cave');
      final places = container.read(cavePlaceRepositoryProvider);
      await places.addCavePlace(cave, 'Invented hall');
      await places.addCavePlace(cave, 'Invented shaft');
      final png = img.encodePng(img.Image(width: 100, height: 100));
      final maps = container.read(rasterMapRepositoryProvider);
      for (final (i, title) in ['Invented A', 'Invented B'].indexed) {
        File('${documents.path}/invented_$i.png').writeAsBytesSync(png);
        await maps.addRasterMap(
          RasterMapsCompanion.insert(
            uuid: Uuid.v7(),
            title: title,
            mapType: 'plane view',
            fileName: 'invented_$i.png',
            caveUuid: cave,
            orderIndex: Value(i),
          ),
        );
      }
      final shown = await maps.getRasterMaps(cave);
      final hall = (await places.getCavePlaces(
        cave,
      )).firstWhere((p) => p.title == 'Invented hall');
      return (shown[0], shown[1], hall);
    });
    // The confirmation asked once per session is out of the way, so the
    // only thing deciding where the point lands is the editor.
    container.read(sessionPrefsProvider).autoSaveConfirmed = true;

    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: RasterMapPlaceSelectorPage(
          rasterMap: mapA,
          cavePlaceUuid: hall.uuid,
          cavePlacesWithDefinitions: const [],
        ),
      ),
    );
    expect(error, isNull);
    await settleWithRealTime(tester);
    expect(find.byType(PhotoView), findsOneWidget);

    final view = tester.getRect(find.byType(PhotoView));
    await tester.tapAt(view.topLeft + Offset(view.width / 4, view.width / 4));
    await tester.pump(const Duration(milliseconds: 400));

    tester
        .widget<RasterMapPlacePointEditor>(
          find.byType(RasterMapPlacePointEditor),
        )
        .onManageRasterMapsRequested!();
    await settleWithRealTime(tester);

    // The maps page is open; the tapped point is already stored, on the map
    // it was tapped on.
    expect(await definitionsOn(tester, mapA.uuid), hasLength(1));

    // Deleted as the maps page deletes a map with pins on it.
    await run(tester, () async {
      await container
          .read(definitionRepositoryProvider)
          .deleteAllDefinitionsForRasterMap(mapA.uuid);
      await container
          .read(rasterMapRepositoryProvider)
          .deleteRasterMap(mapA.uuid);
    });
    tester.state<NavigatorState>(find.byType(Navigator).first).pop(true);
    await settleWithRealTime(tester);

    final navBar = tester.widget<RasterMapNavBar>(find.byType(RasterMapNavBar));
    expect(navBar.rasterMaps.map((m) => m.uuid), [mapB.uuid]);
    navBar.onCavePlaceSelected(
      navBar.cavePlacesWithDefinitions.firstWhere(
        (c) => c.cavePlace.title == 'Invented shaft',
      ),
    );
    await settleWithRealTime(tester);
    await tester.pumpWidget(const SizedBox());
    await settleWithRealTime(tester);

    expect(await definitionsOn(tester, mapB.uuid), isEmpty);
  });
}
