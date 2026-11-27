import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/raster_map_place_selector.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

import '../support/device_profiles.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// The map selector lists maps in the order the caver saved for every map
/// list, and what the caver picks in its sort dialog is saved for them.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory documents;
  late Uuid caveUuid;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    documents = Directory.systemTemp.createTempSync('speleoloc_selector_');
    mockPathProvider(documents: documents);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    documents.deleteSync(recursive: true);
  });

  Future<T> run<T>(WidgetTester tester, Future<T> Function() body) async =>
      (await tester.runAsync(body)) as T;

  /// Three invented maps whose stored order is the reverse of their titles.
  Future<List<RasterMap>> seed(WidgetTester tester) => run(tester, () async {
    await setAutoToursDisabled(true);
    caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
    final png = img.encodePng(img.Image(width: 40, height: 40));
    for (final (i, title) in ['Charlie', 'Bravo', 'Alpha'].indexed) {
      File('${documents.path}/invented_$i.png').writeAsBytesSync(png);
      await container
          .read(rasterMapRepositoryProvider)
          .addRasterMap(
            RasterMapsCompanion.insert(
              uuid: Uuid.v7(),
              title: title,
              mapType: 'plane view',
              fileName: 'invented_$i.png',
              caveUuid: caveUuid,
              orderIndex: Value(i),
            ),
          );
    }
    return container.read(rasterMapRepositoryProvider).getRasterMaps(caveUuid);
  });

  Future<void> openSelector(WidgetTester tester, RasterMap map) async {
    final error = await LayoutHarness.renderAndCatch(
      tester,
      deviceProfiles[1],
      () => UncontrolledProviderScope(
        container: container,
        child: RasterMapPlaceSelectorPage(
          rasterMap: map,
          cavePlaceUuid: Uuid.v7(),
          cavePlacesWithDefinitions: const [],
          isReadonly: true,
        ),
      ),
    );
    expect(error, isNull);
    await settleWithRealTime(tester);
  }

  RasterMapNavBar navBar(WidgetTester tester) =>
      tester.widget<RasterMapNavBar>(find.byType(RasterMapNavBar));

  List<String> shownTitles(WidgetTester tester) => [
    for (final m in navBar(tester).rasterMaps) m.title,
  ];

  testWidgets('the saved map sort orders the selector on opening', (
    tester,
  ) async {
    final maps = await seed(tester);
    await run(
      tester,
      () => const RasterMapSortOption(field: RasterMapSortField.title).save(),
    );

    await openSelector(tester, maps.first);

    expect(shownTitles(tester), ['Alpha', 'Bravo', 'Charlie']);
  });

  testWidgets('the sort picked in the selector is saved for every map list', (
    tester,
  ) async {
    final maps = await seed(tester);
    await openSelector(tester, maps.first);
    expect(shownTitles(tester), ['Charlie', 'Bravo', 'Alpha']);

    tester
        .widget<RasterMapPlacePointEditor>(
          find.byType(RasterMapPlacePointEditor),
        )
        .onSortRasterMapsRequested!();
    await tester.pumpAndSettle();
    await tester.tap(find.text(LocServ.inst.t('sort_field_title')));
    await tester.tap(find.text(LocServ.inst.t('sort_asc')));
    await tester.pump();
    await tester.tap(find.text(LocServ.inst.t('apply')));
    await settleWithRealTime(tester);

    expect(shownTitles(tester), ['Alpha', 'Bravo', 'Charlie']);
    final saved = await run(tester, RasterMapSortOption.load);
    expect(saved.field, RasterMapSortField.title);
    expect(saved.ascending, isTrue);
  });
}
