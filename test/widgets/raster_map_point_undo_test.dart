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
import 'package:speleoloc/screens/cave_place/cave_place_map_tab.dart';
import 'package:speleoloc/screens/raster_map_place_selector.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// Points on a survey image are stored and removed without a question; a
/// message names the place and takes the change back.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory documents;
  late RasterMap map;
  late CavePlace hall;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    documents = Directory.systemTemp.createTempSync('speleoloc_point_undo_');
    mockPathProvider(documents: documents);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    documents.deleteSync(recursive: true);
  });

  final t = LocServ.inst.t;
  String said(String key) => t(key, {'place': 'Invented hall'});
  final undo = find.widgetWithText(TextButton, 'Undo');

  Future<(int?, int?)?> stored(WidgetTester tester) async {
    final d = await tester.runAsync(
      () => container
          .read(definitionRepositoryProvider)
          .findDefinition(hall.uuid, map.uuid),
    );
    return d == null ? null : (d.xCoordinate, d.yCoordinate);
  }

  Future<void> settle(WidgetTester tester) => settleWithRealTime(tester);

  /// Stores the invented cave, its map and the hall, with the hall's point at
  /// [point] when given.
  Future<void> seed(WidgetTester tester, {(double, double)? point}) async {
    tester.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await setAutoToursDisabled(true);
      final cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      final places = container.read(cavePlaceRepositoryProvider);
      await places.addCavePlace(cave, 'Invented hall');
      await places.addCavePlace(cave, 'Invented shaft');
      File(
        '${documents.path}/invented.png',
      ).writeAsBytesSync(img.encodePng(img.Image(width: 100, height: 100)));
      final maps = container.read(rasterMapRepositoryProvider);
      await maps.addRasterMap(
        RasterMapsCompanion.insert(
          uuid: Uuid.v7(),
          title: 'Invented plan',
          mapType: 'plane view',
          fileName: 'invented.png',
          caveUuid: cave,
          orderIndex: const Value(0),
        ),
      );
      map = (await maps.getRasterMaps(cave)).single;
      hall = (await places.findCavePlaceByTitle(cave, 'Invented hall'))!;
      if (point case (final x, final y)) {
        await container
            .read(definitionRepositoryProvider)
            .saveDefinition(hall.uuid, map.uuid, x, y);
      }
    });
  }

  /// Opens the editor over another page, on the hall.
  Future<void> open(WidgetTester tester, {(double, double)? point}) async {
    await seed(tester, point: point);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) => RasterMapPlaceSelectorPage(
                      rasterMap: map,
                      cavePlaceUuid: hall.uuid,
                      cavePlacesWithDefinitions: const [],
                    ),
                  ),
                ),
                child: const Text('Open the editor'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open the editor'));
    await settle(tester);
    await settle(tester);
    expect(find.byType(PhotoView), findsOneWidget);
  }

  Future<void> tapThePicture(WidgetTester tester) async {
    await tester.tapAt(tester.getCenter(find.byType(PhotoView)));
    await tester.pump(const Duration(milliseconds: 400));
  }

  RasterMapNavBar navBar(WidgetTester tester) =>
      tester.widget<RasterMapNavBar>(find.byType(RasterMapNavBar));

  Future<void> switchToTheShaft(WidgetTester tester) async {
    final bar = navBar(tester);
    bar.onCavePlaceSelected(
      bar.cavePlacesWithDefinitions.firstWhere(
        (c) => c.cavePlace.title == 'Invented shaft',
      ),
    );
    await settle(tester);
  }

  /// The hall's point as the editor shows it.
  (int?, int?)? shown(WidgetTester tester) {
    final d = navBar(tester).cavePlacesWithDefinitions
        .firstWhere((c) => c.cavePlace.uuid == hall.uuid)
        .definition;
    return d == null ? null : (d.xCoordinate, d.yCoordinate);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 9));
  }

  testWidgets('a first point stored by switching place is taken off again', (
    tester,
  ) async {
    await open(tester);
    await tapThePicture(tester);
    await switchToTheShaft(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(await stored(tester), isNotNull);
    expect(find.text(said('map_point_placed')), findsOneWidget);

    await tester.tap(undo);
    await settle(tester);

    expect(await stored(tester), isNull);
    expect(shown(tester), isNull);
    expect(find.text(said('map_point_undone')), findsOneWidget);
    await close(tester);
  });

  testWidgets('a point moved by a stray tap goes back', (tester) async {
    await open(tester, point: (10, 20));
    await tapThePicture(tester);
    await switchToTheShaft(tester);

    expect(await stored(tester), isNot((10, 20)));
    expect(find.text(said('map_point_moved')), findsOneWidget);

    await tester.tap(undo);
    await settle(tester);

    expect(await stored(tester), (10, 20));
    expect(shown(tester), (10, 20));
    await close(tester);
  });

  testWidgets('a removed point goes at once and comes back', (tester) async {
    await open(tester, point: (10, 20));
    await tester.tap(find.byTooltip(t('remove_definition')));
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(await stored(tester), isNull);
    expect(shown(tester), isNull);
    expect(find.text(said('map_point_removed')), findsOneWidget);

    await tester.tap(undo);
    await settle(tester);

    expect(await stored(tester), (10, 20));
    expect(shown(tester), (10, 20));
    await close(tester);
  });

  testWidgets('a point stored by leaving is undone after the page is gone', (
    tester,
  ) async {
    await open(tester, point: (10, 20));
    await tapThePicture(tester);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
    await settle(tester);

    expect(find.byType(RasterMapPlaceSelectorPage), findsNothing);
    expect(await stored(tester), isNot((10, 20)));

    await tester.tap(undo);
    await settle(tester);

    expect(await stored(tester), (10, 20));
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets("the place page's map follows a write made elsewhere", (
    tester,
  ) async {
    await seed(tester, point: (10, 20));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: CavePlaceMapTab(
              caveUuid: hall.caveUuid,
              cavePlaceUuid: hall.uuid,
              rasterMap: map,
              useInteractiveEditor: true,
              onSaveRequired: () async => null,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    int? shownX() => tester
        .widget<RasterMapPlacePointEditor>(
          find.byType(RasterMapPlacePointEditor),
        )
        .cavePlacesWithDefinitions
        .firstWhere((c) => c.cavePlace.uuid == hall.uuid)
        .definition
        ?.xCoordinate;
    expect(shownX(), 10);

    await tester.runAsync(
      () => container
          .read(definitionRepositoryProvider)
          .saveDefinition(hall.uuid, map.uuid, 33, 44),
    );
    await settle(tester);

    expect(shownX(), 33);
    await close(tester);
  });

  testWidgets('a point changed since is left alone, and the message says so', (
    tester,
  ) async {
    await open(tester, point: (10, 20));
    await tapThePicture(tester);
    await switchToTheShaft(tester);
    await tester.runAsync(
      () => container
          .read(definitionRepositoryProvider)
          .saveDefinition(hall.uuid, map.uuid, 33, 44),
    );

    await tester.tap(undo);
    await settle(tester);

    expect(await stored(tester), (33, 44));
    expect(find.text(said('map_point_undo_changed_since')), findsOneWidget);
    await close(tester);
  });

  testWidgets('the message leaves the buttons under the map uncovered', (
    tester,
  ) async {
    await open(tester, point: (10, 20));
    await tester.tap(find.byTooltip(t('remove_definition')));
    await settle(tester);

    final bar = tester.getRect(find.byTooltip(t('remove_definition')));
    expect(tester.getRect(undo).bottom, lessThanOrEqualTo(bar.top));
    await close(tester);
  });
}
