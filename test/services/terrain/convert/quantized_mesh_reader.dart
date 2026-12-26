import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';

/// Reads the parts of a ground tile the tests look at.
class QuantizedMeshReader {
  QuantizedMeshReader(ConvertedGround tile) : _tile = tile {
    final data = ByteData.sublistView(
      Uint8List.fromList(gzip.decode(tile.data)),
    );
    final low = data.getFloat32(24, Endian.little);
    final high = data.getFloat32(28, Endian.little);
    quantum = (high - low) / 32767;
    final n = data.getUint32(88, Endian.little);
    List<int> values(int start) {
      var value = 0;
      return [
        for (var i = 0; i < n; i++)
          value += _unzigzag(data.getUint16(start + 2 * i, Endian.little)),
      ];
    }

    final u = values(92), v = values(92 + 2 * n), h = values(92 + 4 * n);
    for (var i = 0; i < n; i++) {
      heights[(_step(u[i]), _step(v[i]))] = low + h[i] * quantum;
    }
  }

  final ConvertedGround _tile;

  /// What rounding may move a height by, twice.
  late final double quantum;

  /// Heights by mesh step, counted from the south-west corner.
  final Map<(int, int), double> heights = {};

  /// Longitude and latitude of a mesh step, in radians.
  (double, double) placeOf((int, int) step) {
    final size = math.pi / (1 << _tile.id.z);
    return (
      -math.pi + (_tile.id.x + step.$1 / GroundGrid.steps) * size,
      -math.pi / 2 + (_tile.id.y + step.$2 / GroundGrid.steps) * size,
    );
  }

  static int _unzigzag(int coded) => (coded >> 1) ^ -(coded & 1);

  static int _step(int along) => (along * GroundGrid.steps / 32767).round();
}
