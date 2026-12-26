import 'dart:math' as math;

import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// The fixed squares ground is downloaded in: the ground tiles of
/// [TerrainAreaPlan.cellLevel], about 39 × 28 km in Romania.
abstract final class TerrainGrid {
  static const int _level = TerrainAreaPlan.cellLevel;
  static final int columns = GroundTileId.columnsAt(_level);
  static final int rows = GroundTileId.rowsAt(_level);

  /// Width and height of a cell, in degrees.
  static final double cellDegrees = 180 / rows;

  /// The heights come as web mercator tiles, which end short of the poles.
  static const double maxLatitude = 85;

  /// The cell a point lies in, or null too near a pole for any ground.
  static GroundTileId? cellAt(double latitude, double longitude) {
    if (latitude.abs() > maxLatitude) return null;
    final x = ((longitude + 180) / cellDegrees).floor() % columns;
    final y = ((latitude + 90) / cellDegrees).floor();
    return GroundTileId(_level, x, y);
  }

  static GeoBounds boundsOf(GroundTileId cell) => (
    west: cell.x * cellDegrees - 180,
    south: cell.y * cellDegrees - 90,
    east: (cell.x + 1) * cellDegrees - 180,
    north: (cell.y + 1) * cellDegrees - 90,
  );

  /// The cell of a point and those less than [withinKm] away, its own first:
  /// a cave near an edge needs the hillside beyond it too.
  static List<GroundTileId> cellsNear(
    double latitude,
    double longitude, {
    double withinKm = 3,
  }) {
    const kmPerDegree = 111.2;
    final up = withinKm / kmPerDegree;
    final across = up / math.cos(latitude * math.pi / 180);
    return {
      ?cellAt(latitude, longitude),
      for (final dy in [0.0, up, -up])
        for (final dx in [0.0, across, -across])
          ?cellAt(latitude + dy, longitude + dx),
    }.toList();
  }

  /// The smallest range that holds [cells] and [margin] more on every side.
  /// It may cross the date line. Null for no cells.
  static GeoBounds? boundsAround(
    Iterable<GroundTileId> cells, {
    int margin = 0,
  }) {
    if (cells.isEmpty) return null;
    final south = math.max(0, cells.map((c) => c.y).reduce(math.min) - margin);
    final north = math.min(
      rows - 1,
      cells.map((c) => c.y).reduce(math.max) + margin,
    );
    // Around the earth, the range is what the widest gap leaves.
    final taken = {for (final c in cells) c.x}.toList()..sort();
    var gap = -1;
    var west = 0;
    for (var i = 0; i < taken.length; i++) {
      final before = i == 0 ? taken.last - columns : taken[i - 1];
      if (taken[i] - before > gap) {
        gap = taken[i] - before;
        west = taken[i];
      }
    }
    final width = columns - gap + 1 + 2 * margin;
    if (width >= columns) {
      return (
        west: -180,
        south: south * cellDegrees - 90,
        east: 180,
        north: (north + 1) * cellDegrees - 90,
      );
    }
    final first = GroundTileId(_level, (west - margin) % columns, south);
    final last = GroundTileId(_level, (first.x + width - 1) % columns, north);
    return (
      west: boundsOf(first).west,
      south: boundsOf(first).south,
      east: boundsOf(last).east,
      north: boundsOf(last).north,
    );
  }
}
