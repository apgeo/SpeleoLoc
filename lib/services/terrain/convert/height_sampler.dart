import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Heights of one source zoom, read between the pixels (bilinear) and across
/// the borders of the source tiles held.
class HeightSampler {
  HeightSampler(this.zoom);

  final int zoom;
  final Map<int, Float32List> _tiles = {};

  static const int _shift = 9;
  static const int _mask = sourceTileSize - 1;

  int get heldTiles => _tiles.length;

  int _key(int x, int y) => (y << zoom) | x;

  /// Adds a tile's heights, as [decodeTerrariumTile] returns them.
  void add(SourceTileId id, Float32List heights) {
    assert(id.z == zoom && sourceTileSize == 1 << _shift);
    _tiles[_key(id.x, id.y)] = heights;
  }

  void remove(SourceTileId id) => _tiles.remove(_key(id.x, id.y));

  bool holds(SourceTileId id) => _tiles.containsKey(_key(id.x, id.y));

  /// Fills [heights] with the height at every point of [grid], padding
  /// included, row by row from the north-west. All of
  /// [GroundGrid.sourcesRead] must have been added.
  void sample(GroundGrid grid, Float32List heights) {
    assert(grid.sourceZoom == zoom);
    const n = GroundGrid.paddedSize;
    final lastRow = (sourceTileSize << zoom) - 1;
    final columnMask = lastRow; // the world is a power of two pixels wide
    var out = 0;
    for (var r = 0; r < n; r++) {
      final row = grid.rows[r];
      final floor = row.floor();
      final south = row - floor;
      final y0 = floor.clamp(0, lastRow);
      final y1 = (floor + 1).clamp(0, lastRow);
      for (var c = 0; c < n; c++) {
        final column = grid.columns[c];
        final west = column.floor();
        final east = column - west;
        final x0 = west & columnMask;
        final x1 = (west + 1) & columnMask;
        final top = _pixel(x0, y0) * (1 - east) + _pixel(x1, y0) * east;
        final bottom = _pixel(x0, y1) * (1 - east) + _pixel(x1, y1) * east;
        heights[out++] = top * (1 - south) + bottom * south;
      }
    }
  }

  double _pixel(int x, int y) {
    final tile = _tiles[_key(x >> _shift, y >> _shift)]!;
    return tile[((y & _mask) << _shift) | (x & _mask)];
  }
}
