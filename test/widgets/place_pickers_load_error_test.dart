import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/raster_map_place_selector.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/definition_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/cave_place_picker_dialog.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// The map point selector and the place picker say so when what they list
/// cannot be read, instead of spinning for ever or listing nothing; the
/// selector offers no editor until the map's stored points were read.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory documents;
  late bool failing;

  setUp(() {
    failing = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        definitionRepositoryProvider.overrideWith(
          (ref) => _FlakyDefinitions(
            () => failing,
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => _FlakyPlaces(
            () => failing,
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    documents = Directory.systemTemp.createTempSync('speleoloc_pickers_');
    mockPathProvider(documents: documents);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    documents.deleteSync(recursive: true);
  });

  String t(String key) => LocServ.inst.t(key);

  testWidgets('map point selector: error view, retry, editor', (tester) async {
    late RasterMap map;
    await tester.runAsync(() async {
      final cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      File(
        '${documents.path}/invented.png',
      ).writeAsBytesSync(img.encodePng(img.Image(width: 40, height: 40)));
      final maps = container.read(rasterMapRepositoryProvider);
      await maps.addRasterMap(
        RasterMapsCompanion.insert(
          uuid: Uuid.v7(),
          title: 'Invented map',
          mapType: 'plane view',
          fileName: 'invented.png',
          caveUuid: cave,
          orderIndex: const Value(0),
        ),
      );
      map = (await maps.getRasterMaps(cave)).single;
    });

    failing = true;
    await pumpScreen(
      tester,
      container,
      RasterMapPlaceSelectorPage(
        rasterMap: map,
        cavePlaceUuid: Uuid.v7(),
        cavePlacesWithDefinitions: const [],
      ),
    );

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(RasterMapPlacePointEditor), findsNothing);

    failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.byType(RasterMapPlacePointEditor), findsOneWidget);
  });

  testWidgets('place picker: error view, retry, places', (tester) async {
    late Uuid cave;
    await tester.runAsync(() async {
      cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      await container
          .read(cavePlaceRepositoryProvider)
          .addCavePlace(cave, 'Invented hall');
    });

    failing = true;
    await pumpScreen(
      tester,
      container,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => CavePlacePickerDialog.show(context, cave),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsOneWidget);
    expect(find.text('Invented hall'), findsNothing);

    failing = false;
    await tester.tap(find.text(t('retry')));
    await settleWithRealTime(tester);

    expect(find.byType(LoadErrorView), findsNothing);
    expect(find.text('Invented hall'), findsOneWidget);
  });
}

class _FlakyDefinitions extends DefinitionRepository {
  _FlakyDefinitions(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<List<CavePlaceWithDefinition>>
  getCavePlacesWithDefinitionsForRasterMap(
    Uuid caveUuid,
    Uuid rasterMapUuid,
  ) async {
    if (_failing()) throw StateError('invented failure');
    return super.getCavePlacesWithDefinitionsForRasterMap(
      caveUuid,
      rasterMapUuid,
    );
  }
}

class _FlakyPlaces extends CavePlaceRepository {
  _FlakyPlaces(this._failing, super.db, super.user, super.logger);

  final bool Function() _failing;

  @override
  Future<List<CavePlace>> getCavePlaces(Uuid caveUuid) async {
    if (_failing()) throw StateError('invented failure');
    return super.getCavePlaces(caveUuid);
  }
}
