import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/area_converter.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import 'invented_ground.dart';

/// Areas of invented ground held in memory, as the 3D view gets the
/// downloaded ones.
class InventedTerrain implements TerrainTileSource {
  InventedTerrain({
    required this.setId,
    required this.areas,
    required this.groundTiles,
    required this.pictureTiles,
    this.heightOffsetM = 0,
  });

  /// Converts [cell], and leaves out the tiles [without] names from what it
  /// says it holds as well as from what it holds.
  static Future<InventedTerrain> convert(
    GroundTileId cell, {
    bool Function(GroundTileId id)? without,
  }) async {
    final terrain = InventedTerrain(
      setId: '$cell',
      areas: [_boundsOf(cell)],
      groundTiles: {},
      pictureTiles: {},
    );
    await terrain._add(TerrainAreaPlan(cell), without: without);
    return terrain;
  }

  /// This ground with a rectangle of finer ground on it, as both files of a
  /// phone are served together: pictures of the finest zooms only there.
  Future<InventedTerrain> withFiner(FineGroundPart part) async {
    final terrain = InventedTerrain(
      setId: '$setId finer',
      areas: areas,
      groundTiles: {...groundTiles},
      pictureTiles: {...pictureTiles},
    );
    await terrain._add(TerrainAreaPlan.fine(part));
    return terrain;
  }

  Future<void> _add(
    TerrainAreaPlan plan, {
    bool Function(GroundTileId id)? without,
  }) async {
    final tiles = const AreaConverter().convert(
      plan,
      (id) async => inventedSourceTile(id),
    );
    await for (final tile in tiles) {
      switch (tile) {
        case ConvertedGround(:final id, :final data):
          if (!(without?.call(id) ?? false)) groundTiles[id] = data;
        case ConvertedPicture(:final id, :final data):
          pictureTiles[id] = data;
      }
    }
  }

  static GeoBounds _boundsOf(GroundTileId tile) {
    final size = 180 / (1 << tile.z);
    return (
      west: tile.x * size - 180,
      south: tile.y * size - 90,
      east: (tile.x + 1) * size - 180,
      north: (tile.y + 1) * size - 90,
    );
  }

  @override
  final String setId;
  @override
  final List<GeoBounds> areas;
  final Map<GroundTileId, Uint8List> groundTiles;
  final Map<SourceTileId, Uint8List> pictureTiles;

  @override
  List<GroundCredit> get credits => const [
    (text: 'Invented ground <of no place>', licence: null, link: null),
  ];

  @override
  final double heightOffsetM;

  @override
  int get picturesToZoom =>
      pictureTiles.keys.fold(0, (z, id) => id.z > z ? id.z : z);

  /// The cell and its eight neighbours.
  @override
  GeoBounds get pictureBounds {
    final (:west, :south, :east, :north) = areas.single;
    final size = east - west;
    return (
      west: west - size,
      south: south - size,
      east: east + size,
      north: north + size,
    );
  }

  @override
  Future<List<List<GroundTileRange>>> groundAvailable() async {
    final levels = <List<GroundTileRange>>[];
    final rows = <(int, int), List<int>>{};
    for (final id in groundTiles.keys) {
      (rows[(id.z, id.y)] ??= []).add(id.x);
    }
    for (final MapEntry(key: (z, y), value: columns) in rows.entries) {
      while (levels.length <= z) {
        levels.add([]);
      }
      columns.sort();
      for (var i = 0; i < columns.length;) {
        var last = i;
        while (last + 1 < columns.length &&
            columns[last + 1] == columns[last] + 1) {
          last++;
        }
        levels[z].add((
          startX: columns[i],
          startY: y,
          endX: columns[last],
          endY: y,
        ));
        i = last + 1;
      }
    }
    return levels;
  }

  @override
  Future<Uint8List?> ground(GroundTileId id) async => groundTiles[id];

  @override
  Future<Uint8List?> picture(SourceTileId id) async => pictureTiles[id];
}
