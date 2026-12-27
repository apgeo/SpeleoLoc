import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/convert/area_converter.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/file_utils.dart';

import '../../test/support/invented_ground.dart';
import 'cave_model_fixtures.dart';

/// A cell somewhere in the ocean; the hills on it are a formula.
const inventedTerrainCell = GroundTileId(9, 426, 384);
const inventedCaveLongitude = (426 + 0.5) * 180 / 512 - 180 + 0.003;
const inventedCaveLatitude = (384 + 0.5) * 180 / 512 - 90 + 0.003;

/// Puts the invented ground of [plan] on the device, once: converting it
/// takes a while.
Future<void> storeInventedGround(
  ProviderContainer container,
  TerrainAreaPlan plan,
) async {
  final storage = await container
      .read(deviceStorageProvider)
      .noBackupDirectory();
  final folder = Directory(p.join(storage.path, 'terrain_areas'))
    ..createSync(recursive: true);
  final key = TerrainAreaKey(
    sourceId: 'mapterhorn',
    fullLevel: plan.fullLevel,
    cell: plan.cell,
    part: plan.part,
  );
  final file = File(p.join(folder.path, key.fileName));
  if (file.existsSync()) return;
  final area = TerrainAreaFile.create('${file.path}.new');
  var ground = 0;
  var pictures = 0;
  await for (final tile in const AreaConverter().convert(
    plan,
    (id) async => inventedSourceTile(id),
  )) {
    area.add(tile);
    tile is ConvertedGround ? ground++ : pictures++;
  }
  area
    ..finish(
      key,
      TerrainAreaInfo(
        created: DateTime.utc(2026, 3, 4, 12),
        credits: const [
          (
            text: 'Invented ground of no place',
            licence: 'CC0',
            link: 'https://example.org/ground',
          ),
        ],
        groundTiles: ground,
        pictureTiles: pictures,
      ),
    )
    ..close();
  File('${file.path}.new').renameSync(file.path);
}

/// A cave on that ground, with a survey whose first station its entrance is
/// at, so that the 3D terrain can draw it.
Future<({Uuid cave, Uuid entrance})> storeInventedCave(
  ProviderContainer container,
) async {
  const name = 'invented_terrain_test.lox';
  File(
    await getDocumentsFilePath(name),
  ).writeAsBytesSync(base64Decode(testCaveLoxBase64));
  final db = container.read(appDatabaseProvider);
  final cave = Uuid.v7();
  final entrance = Uuid.v7();
  await db
      .into(db.caves)
      .insert(CavesCompanion.insert(uuid: cave, title: 'Invented cave'));
  await db
      .into(db.cavePlaces)
      .insert(
        CavePlacesCompanion.insert(
          uuid: entrance,
          caveUuid: cave,
          title: 'Invented entrance',
          latitude: const Value(inventedCaveLatitude),
          longitude: const Value(inventedCaveLongitude),
          isEntrance: const Value(1),
          isMainEntrance: const Value(1),
        ),
      );
  final model = await container
      .read(documentationRepositoryProvider)
      .insertDocumentationFile(
        companion: DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: 'Invented survey',
          fileName: name,
          fileSize: 1,
          fileType: 'survey_model',
        ),
        parentLink: DocumentationGeofeatureLink(
          type: GeofeatureType.cave,
          geofeatureUuid: cave,
        ),
      );
  await container
      .read(placeStationMappingRepositoryProvider)
      .saveMapping(
        cavePlaceUuid: entrance,
        caveUuid: cave,
        documentationFileUuid: model,
        station: 'test_cave.main.1',
      );
  return (cave: cave, entrance: entrance);
}
