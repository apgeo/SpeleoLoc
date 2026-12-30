import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// The mesh to take the heights of a ground tile from, and the tile it is of:
/// that one, or the nearest above it that there is. Null where there is none.
typedef MeshUnder = ({GroundTileId id, QuantizedMesh mesh});

/// Works out the heights of a picture tile's pixels from ready-made ground,
/// as `decodeTerrariumTile` gives those of a height tile.
class MeshHeights {
  /// [offsetM] is what the ground's heights are above those counted from sea
  /// level; the heights given are without it.
  MeshHeights({this.offsetM = 0});

  final double offsetM;

  static const int _size = sourceTileSize;

  /// A picture is as wide as four ground tiles of the level it is made from.
  static const int _across = 4;
  static const int _tilePixels = _size ~/ _across;

  /// The level whose ground a picture of [zoom] is made from, the finest that
  /// `GroundGrid.sourceZoomOf` gives that zoom.
  static int levelOf(int zoom) => zoom + 1;

  /// Every ground tile of that level under [picture].
  static List<GroundTileId> tilesUnder(SourceTileId picture) {
    final level = levelOf(picture.z);
    final latitudes = _latitudes(picture);
    final north = _rowOf(latitudes.first, level);
    final south = _rowOf(latitudes.last, level);
    return [
      for (var y = south; y <= north; y++)
        for (var x = 0; x < _across; x++)
          GroundTileId(level, picture.x * _across + x, y),
    ];
  }

  /// In degrees, of the middle of each row of pixels from the north.
  static Float64List _latitudes(SourceTileId id) {
    final world = _size << id.z;
    final latitudes = Float64List(_size);
    for (var row = 0; row < _size; row++) {
      final up = math.pi * (1 - 2 * (id.y * _size + row + 0.5) / world);
      latitudes[row] =
          (2 * math.atan(math.exp(up)) - math.pi / 2) * 180 / math.pi;
    }
    return latitudes;
  }

  static int _rowOf(double latitude, int level) =>
      _northing(latitude, level).floor();

  /// In ground tiles of [level] from the south pole.
  static double _northing(double latitude, int level) =>
      (latitude + 90) / 180 * GroundTileId.rowsAt(level);

  /// The heights of [picture]'s pixels, row by row from the north-west. Where
  /// there is no ground at all they are 0, as in the sea.
  ///
  /// Throws a [FormatException] for a mesh that leaves part of its tile open.
  Float32List of(
    SourceTileId picture,
    MeshUnder? Function(GroundTileId tile) meshUnder,
  ) {
    final heights = Float32List(_size * _size);
    final level = levelOf(picture.z);
    final latitudes = _latitudes(picture);
    var from = 0;
    while (from < _size) {
      final y = _rowOf(latitudes[from], level);
      var to = from + 1;
      while (to < _size && _rowOf(latitudes[to], level) == y) {
        to++;
      }
      for (var x = 0; x < _across; x++) {
        final tile = GroundTileId(level, picture.x * _across + x, y);
        if (meshUnder(tile) case final under?) {
          _fill(heights, x * _tilePixels, from, to, latitudes, tile, under);
        }
      }
      from = to;
    }
    return heights;
  }

  /// Fills the rows [from] to [to] of the pixels from [left] on that lie on
  /// [tile].
  void _fill(
    Float32List heights,
    int left,
    int from,
    int to,
    Float64List latitudes,
    GroundTileId tile,
    MeshUnder under,
  ) {
    const full = QuantizedMesh.full;
    const last = _tilePixels - 1;
    final mesh = under.mesh;
    // The pixels in the units of the mesh.
    final step = full / _tilePixels / (1 << (tile.z - under.id.z));
    final first =
        (tile.x / (1 << (tile.z - under.id.z)) - under.id.x) * full + step / 2;
    final rows = [
      for (var row = from; row < to; row++)
        (_northing(latitudes[row], under.id.z) - under.id.y) * full,
    ];
    for (var row = from; row < to; row++) {
      final start = row * _size + left;
      heights.fillRange(start, start + _tilePixels, double.nan);
    }

    // Sea is told by its height being exactly 0, which rounding must not hide.
    final rounding = mesh.heightRounding * 1.01 + 1e-4;
    final metres = Float64List(mesh.vertexCount);
    for (var i = 0; i < metres.length; i++) {
      final height = mesh.heightOf(i) - offsetM;
      metres[i] = height.abs() <= rounding ? 0 : height;
    }

    // A pixel on the line between two triangles may be taken by both, and is
    // to be missed by neither.
    const slack = 1e-3;
    final across = mesh.across, up = mesh.up, corners = mesh.corners;
    for (var i = 0; i < corners.length; i += 3) {
      final a = corners[i], b = corners[i + 1], c = corners[i + 2];
      final ua = across[a], ub = across[b], uc = across[c];
      final va = up[a], vb = up[b], vc = up[c];
      final turn = (ub - ua) * (vc - va) - (uc - ua) * (vb - va);
      if (turn == 0) continue;
      if (math.max(ua, math.max(ub, uc)) < first - slack ||
          math.min(ua, math.min(ub, uc)) > first + last * step + slack) {
        continue;
      }
      final low = math.min(va, math.min(vb, vc)) - slack;
      final high = math.max(va, math.max(vb, vc)) + slack;
      final ha = metres[a], hb = metres[b] - ha, hc = metres[c] - ha;
      final perAcross = (hb * (vc - va) - hc * (vb - va)) / turn;
      final perUp = (hc * (ub - ua) - hb * (uc - ua)) / turn;
      // The rows run southwards.
      for (var r = _firstAtMost(rows, high); r < rows.length; r++) {
        final v = rows[r];
        if (v < low) break;
        var west = double.infinity, east = double.negativeInfinity;
        void crossing(int u0, int v0, int u1, int v1) {
          if (v < math.min(v0, v1) - slack || v > math.max(v0, v1) + slack) {
            return;
          }
          if (v0 == v1) {
            west = math.min(west, math.min(u0, u1).toDouble());
            east = math.max(east, math.max(u0, u1).toDouble());
            return;
          }
          final along = ((v - v0) / (v1 - v0)).clamp(0.0, 1.0);
          final u = u0 + (u1 - u0) * along;
          west = math.min(west, u);
          east = math.max(east, u);
        }

        crossing(ua, va, ub, vb);
        crossing(ub, vb, uc, vc);
        crossing(uc, vc, ua, va);
        if (west > east) continue;
        final begin = math.max(0, ((west - slack - first) / step).ceil());
        final end = math.min(last, ((east + slack - first) / step).floor());
        final row = (from + r) * _size + left;
        for (var col = begin; col <= end; col++) {
          heights[row + col] =
              ha + (first + col * step - ua) * perAcross + (v - va) * perUp;
        }
      }
    }
    _close(heights, left, from, to);
  }

  /// The first of [rows], which fall, that is not above [limit].
  static int _firstAtMost(List<double> rows, double limit) {
    var low = 0, high = rows.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (rows[middle] > limit) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// Gives the few pixels that fell between two triangles the height beside
  /// them.
  static void _close(Float32List heights, int left, int from, int to) {
    var open = 0;
    double? near;
    void look(int at) {
      if (!heights[at].isNaN) {
        near = heights[at];
      } else {
        open++;
        if (near case final height?) heights[at] = height;
      }
    }

    // There and back: the first ones have nothing before them.
    for (var row = from; row < to; row++) {
      for (var col = 0; col < _tilePixels; col++) {
        look(row * _size + left + col);
      }
    }
    if (open == 0) return;
    // Measured against the whole tile, as when it was read: a hole that did
    // not matter there may still be most of a strip a few rows high.
    if (near == null || open > _tilePixels * _tilePixels ~/ 50) {
      throw const FormatException('leaves part of its tile open');
    }
    for (var row = to - 1; row >= from; row--) {
      for (var col = _tilePixels - 1; col >= 0; col--) {
        look(row * _size + left + col);
      }
    }
  }
}
