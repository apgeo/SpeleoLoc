import 'dart:math' as math;

import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// A rectangle inside one cell of the grid that gets finer ground than the
/// cell itself, in whole ground tiles of [unitLevel], both ends included.
///
/// Whole tiles, about 1.7 × 2.4 km in Romania, so that what the caver sees
/// marked on the map is exactly what the ground service is asked for.
class FineGroundPart {
  const FineGroundPart({
    required this.cell,
    required this.startX,
    required this.startY,
    required this.endX,
    required this.endY,
  });

  /// The finest level of the cell's own ground, on which this builds.
  static const int unitLevel = 13;

  /// Down to here finer ground goes.
  static const int fullLevel = 15;

  final GroundTileId cell;
  final int startX;
  final int startY;
  final int endX;
  final int endY;

  /// Tiles of [unitLevel] along each side of a cell.
  static int unitsAcross(GroundTileId cell) => 1 << (unitLevel - cell.z);

  int get columns => endX - startX + 1;
  int get rows => endY - startY + 1;

  /// Whether it is a rectangle, and inside its cell.
  bool get isValid {
    final units = unitsAcross(cell);
    return startX >= cell.x * units &&
        endX < (cell.x + 1) * units &&
        startY >= cell.y * units &&
        endY < (cell.y + 1) * units &&
        startX <= endX &&
        startY <= endY;
  }

  /// Row by row from the south.
  Iterable<GroundTileId> get tiles sync* {
    for (var y = startY; y <= endY; y++) {
      for (var x = startX; x <= endX; x++) {
        yield GroundTileId(unitLevel, x, y);
      }
    }
  }

  bool contains(GroundTileId tile) =>
      tile.z == unitLevel &&
      tile.x >= startX &&
      tile.x <= endX &&
      tile.y >= startY &&
      tile.y <= endY;

  /// The rectangle with [a] and [b] in opposite corners, one part for each
  /// cell of [cellLevel] it reaches into.
  static List<FineGroundPart> between(
    GroundTileId a,
    GroundTileId b, {
    required int cellLevel,
  }) {
    final units = 1 << (unitLevel - cellLevel);
    final west = math.min(a.x, b.x), east = math.max(a.x, b.x);
    final south = math.min(a.y, b.y), north = math.max(a.y, b.y);
    return [
      for (var y = south ~/ units; y <= north ~/ units; y++)
        for (var x = west ~/ units; x <= east ~/ units; x++)
          FineGroundPart(
            cell: GroundTileId(cellLevel, x, y),
            startX: math.max(west, x * units),
            startY: math.max(south, y * units),
            endX: math.min(east, (x + 1) * units - 1),
            endY: math.min(north, (y + 1) * units - 1),
          ),
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is FineGroundPart &&
      other.cell == cell &&
      other.startX == startX &&
      other.startY == startY &&
      other.endX == endX &&
      other.endY == endY;

  @override
  int get hashCode => Object.hash(cell, startX, startY, endX, endY);

  @override
  String toString() => 'fine $startX/$startY to $endX/$endY';
}
