import 'dart:convert';
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Which tiles some ready-made ground has, as its `layer.json` says. It can
/// still name one that has no file.
class GroundManifest {
  const GroundManifest(this._levels);

  /// Reads a `layer.json`. Throws a [FormatException] for anything that does
  /// not describe ground this app can draw.
  factory GroundManifest.parse(Uint8List bytes) {
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! Map ||
        !'${json['format']}'.startsWith('quantized-mesh-1.') ||
        // What these mean when they are left out is what is wanted here.
        (json['scheme'] ?? 'tms') != 'tms' ||
        (json['projection'] ?? 'EPSG:4326') != 'EPSG:4326') {
      throw const FormatException('not the ground expected');
    }
    final available = json['available'];
    if (available is! List || available.length > _mostLevels) {
      throw const FormatException('no list of tiles');
    }
    return GroundManifest([
      for (final level in available)
        if (level is List)
          [for (final range in level) _range(range)]
        else
          throw const FormatException('not a level'),
    ]);
  }

  static const int _mostLevels = 31;

  static GroundTileRange _range(Object? range) => switch (range) {
    {
      'startX': final int startX,
      'startY': final int startY,
      'endX': final int endX,
      'endY': final int endY,
    } =>
      (startX: startX, startY: startY, endX: endX, endY: endY),
    _ => throw const FormatException('not a range of tiles'),
  };

  final List<List<GroundTileRange>> _levels;

  bool has(GroundTileId id) =>
      id.z < _levels.length &&
      _levels[id.z].any(
        (r) =>
            id.x >= r.startX &&
            id.x <= r.endX &&
            id.y >= r.startY &&
            id.y <= r.endY,
      );
}
