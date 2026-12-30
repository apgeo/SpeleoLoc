import 'dart:math' as math;

import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// The rectangle a caver draws on the map to get finer ground there, in whole
/// units of finer ground. [from] and [to] lie in opposite corners.
class TerrainRectangle {
  const TerrainRectangle(this.from, this.to);

  final GroundTileId from;
  final GroundTileId to;

  /// As much as one square of the map holds. A finger drawn across half the
  /// country is not to become a download of gigabytes.
  static const int maxUnits = 256;

  static const int _level = FineGroundPart.unitLevel;
  static final double _unitDegrees = 180 / GroundTileId.rowsAt(_level);

  /// The unit a point lies in, or the nearest one there is ground for.
  static GroundTileId unitAt(double latitude, double longitude) => GroundTileId(
    _level,
    ((longitude + 180) / _unitDegrees).floor().clamp(
      0,
      GroundTileId.columnsAt(_level) - 1,
    ),
    ((latitude.clamp(-TerrainGrid.maxLatitude, TerrainGrid.maxLatitude) + 90) /
            _unitDegrees)
        .floor(),
  );

  int get _columns => (from.x - to.x).abs() + 1;
  int get _rows => (from.y - to.y).abs() + 1;

  bool get isTooLarge => _columns * _rows > maxUnits;

  /// One for each square it reaches into.
  List<FineGroundPart> get parts =>
      FineGroundPart.between(from, to, cellLevel: TerrainAreaPlan.cellLevel);

  GeoBounds get bounds => _bounds(
    math.min(from.x, to.x),
    math.min(from.y, to.y),
    math.max(from.x, to.x),
    math.max(from.y, to.y),
  );

  static GeoBounds boundsOf(FineGroundPart part) =>
      _bounds(part.startX, part.startY, part.endX, part.endY);

  static GeoBounds _bounds(int startX, int startY, int endX, int endY) => (
    west: startX * _unitDegrees - 180,
    south: startY * _unitDegrees - 90,
    east: (endX + 1) * _unitDegrees - 180,
    north: (endY + 1) * _unitDegrees - 90,
  );

  static ({double width, double height}) kilometres(GeoBounds bounds) {
    const perDegree = 111.32;
    final middle = (bounds.south + bounds.north) / 2;
    return (
      width:
          (bounds.east - bounds.west) *
          perDegree *
          math.cos(middle * math.pi / 180),
      height: (bounds.north - bounds.south) * perDegree,
    );
  }

  /// Its corners: the unit there and the one opposite, which stays where it
  /// is while the corner is dragged. South-west first, then anticlockwise.
  List<({GroundTileId corner, GroundTileId opposite})> get corners {
    final west = math.min(from.x, to.x), east = math.max(from.x, to.x);
    final south = math.min(from.y, to.y), north = math.max(from.y, to.y);
    GroundTileId unit(int x, int y) => GroundTileId(_level, x, y);
    return [
      (corner: unit(west, south), opposite: unit(east, north)),
      (corner: unit(east, south), opposite: unit(west, north)),
      (corner: unit(east, north), opposite: unit(west, south)),
      (corner: unit(west, north), opposite: unit(east, south)),
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is TerrainRectangle && other.bounds == bounds;

  @override
  int get hashCode => bounds.hashCode;
}
