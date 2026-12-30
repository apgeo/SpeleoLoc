import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';

import '../../support/invented_terrain.dart';

/// Three ground tiles and one picture of nothing: what the bytes mean is the
/// engine's to know.
InventedTerrain fewTiles(String setId, {double heightOffsetM = 0}) =>
    InventedTerrain(
      setId: setId,
      heightOffsetM: heightOffsetM,
      areas: const [(west: 20, south: 40, east: 20.5, north: 40.5)],
      groundTiles: {
        const GroundTileId(0, 0, 0): _gzip([1]),
        const GroundTileId(0, 1, 0): _gzip([2]),
        const GroundTileId(1, 3, 1): _gzip([3, 3]),
      },
      pictureTiles: {
        const SourceTileId(2, 1, 3): Uint8List.fromList([9, 9]),
      },
    );

Uint8List _gzip(List<int> data) => Uint8List.fromList(gzip.encode(data));

/// Ground whose file cannot be read any more.
class BrokenTerrain extends InventedTerrain {
  BrokenTerrain()
    : super(
        setId: 'broken',
        areas: fewTiles('').areas,
        groundTiles: {},
        pictureTiles: {},
      );

  @override
  Future<List<List<GroundTileRange>>> groundAvailable() =>
      throw const FileSystemException('gone');

  @override
  Future<Uint8List?> ground(GroundTileId id) =>
      throw const FileSystemException('gone');
}

/// Ground that was let go of while the page still asked for it.
class ClosedTerrain extends BrokenTerrain {
  @override
  Future<List<List<GroundTileRange>>> groundAvailable() =>
      throw StateError('closed');
}

/// One of the invented surveys of test_data/cave_models/.
Future<CaveGeometry> inventedCave(Directory folder, String name) =>
    CaveGeometryCache(directory: () async => folder).open(
      File('test_data/cave_models/$name'),
      name.endsWith('.lox')
          ? SurveyModelFormat.lox
          : SurveyModelFormat.survex3d,
    );

/// The first station of [line] at an invented place.
CavePlacement placed(
  SurveyCentreline line, {
  double turnDegrees = 0,
  double longitude = 20.25,
  double altitudeM = 0,
}) => CavePlacement(
  filePoint: line.stations.first.position,
  longitude: longitude,
  latitude: 40.25,
  altitudeM: altitudeM,
  turnDegrees: turnDegrees,
  horizontalScale: 1,
  basis: CavePlacementBasis.approximate,
);

CavePlacement withoutAltitude(CavePlacement placement) => CavePlacement(
  filePoint: placement.filePoint,
  longitude: placement.longitude,
  latitude: placement.latitude,
  altitudeM: null,
  turnDegrees: placement.turnDegrees,
  horizontalScale: placement.horizontalScale,
  basis: placement.basis,
);

/// A map of nowhere that answers every address with [picture].
class InventedMap implements TerrainMapSource {
  const InventedMap({this.credit = '© Invented maps', this.picture});

  @override
  final String credit;
  final Uint8List? picture;

  @override
  int get maximumLevel => 14;

  @override
  GeoBounds get bounds => (west: 20, south: 40, east: 21, north: 41);

  @override
  Future<Uint8List?> tile(SourceTileId id) async => picture;
}
