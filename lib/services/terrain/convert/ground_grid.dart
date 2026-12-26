import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Width and height of a source height tile, in pixels.
const int sourceTileSize = 512;

/// Where the mesh points of one ground tile lie, on the earth and in the
/// pixels of the source tiles.
///
/// A tile is a [size] × [size] grid of points, edges included. The grid here
/// has one more point on every side, because the slope at an edge point needs
/// the height beyond it. Row 0 is the northernmost.
///
/// Every position is worked out from the point's number in the grid of the
/// whole earth, never from the tile's own corner: two tiles then compute the
/// same bits for the points they share, and so the same heights.
class GroundGrid {
  GroundGrid(this.tile) : sourceZoom = sourceZoomOf(tile.z) {
    final pixelsPerPoint =
        _worldPixels / (GroundTileId.columnsAt(tile.z) * steps);
    for (var i = 0; i < paddedSize; i++) {
      final point = tile.x * steps + i - 1;
      longitudes[i] = -math.pi + point * _stepRadians;
      columns[i] = point * pixelsPerPoint - 0.5;
    }
    final pointsUp = GroundTileId.rowsAt(tile.z) * steps;
    for (var i = 0; i < paddedSize; i++) {
      final point = ((tile.y + 1) * steps - (i - 1)).clamp(0, pointsUp);
      latitudes[i] = -math.pi / 2 + point * _stepRadians;
      rows[i] = _mercatorRow(latitudes[i]) * _worldPixels - 0.5;
    }
  }

  static const int size = 65;
  static const int steps = size - 1;
  static const int paddedSize = size + 2;

  /// A ground tile of level L is as wide as a mercator tile of zoom L + 1.
  /// Source tiles of 512 pixels, two zooms further out, still hold two pixels
  /// for each of the 64 steps of the mesh.
  static int sourceZoomOf(int groundLevel) => math.max(0, groundLevel - 1);

  /// Where web mercator ends; the ground beyond repeats the last row.
  static const double _mercatorLimit = 85.0511287798066 * math.pi / 180;

  final GroundTileId tile;
  final int sourceZoom;

  /// Radians, one for each column and row of the padded grid.
  final Float64List longitudes = Float64List(paddedSize);
  final Float64List latitudes = Float64List(paddedSize);

  /// The same places as pixels of the whole world at [sourceZoom], counted
  /// from pixel centre to pixel centre: a whole number is a pixel's middle.
  final Float64List columns = Float64List(paddedSize);
  final Float64List rows = Float64List(paddedSize);

  /// The distance between two mesh points, in radians, both ways.
  double get stepRadians => _stepRadians;

  double get _stepRadians => math.pi / (GroundTileId.rowsAt(tile.z) * steps);

  int get _worldPixels => sourceTileSize << sourceZoom;

  static double _mercatorRow(double latitude) {
    final s = math.sin(latitude.clamp(-_mercatorLimit, _mercatorLimit));
    return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
  }

  /// Every source tile that [HeightSampler] reads for this grid.
  Iterable<SourceTileId> get sourcesRead => _tiles(
    columns.first.floor(),
    columns.last.floor() + 1,
    rows.first.floor(),
    rows.last.floor() + 1,
  );

  /// The source tiles that lie under the ground tile itself.
  Iterable<SourceTileId> get sourcesCovering => _tiles(
    (columns[1] + 0.5).floor(),
    (columns[size] + 0.5).ceil() - 1,
    (rows[1] + 0.5).floor(),
    (rows[size] + 0.5).ceil() - 1,
  );

  /// Tiles holding a range of world pixels. East and west go round the
  /// earth; north and south stop at the last row.
  Iterable<SourceTileId> _tiles(
    int west,
    int east,
    int north,
    int south,
  ) sync* {
    final count = 1 << sourceZoom;
    final last = _worldPixels - 1;
    final firstRow = north.clamp(0, last) ~/ sourceTileSize;
    final lastRow = south.clamp(0, last) ~/ sourceTileSize;
    final firstColumn = (west / sourceTileSize).floor();
    final lastColumn = (east / sourceTileSize).floor();
    for (var y = firstRow; y <= lastRow; y++) {
      for (var x = firstColumn; x <= lastColumn; x++) {
        yield SourceTileId(sourceZoom, x % count, y);
      }
    }
  }
}
