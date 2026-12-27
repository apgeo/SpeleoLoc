import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// A map laid over the shaded ground of a 3D view, which shows through
/// wherever the map has no picture.
abstract interface class TerrainMapSource {
  /// The finest zoom there are pictures of.
  int get maximumLevel;

  GeoBounds get bounds;

  /// Whose map it is, in words that must be shown with it.
  String get credit;

  /// A picture, or null when there is none.
  Future<Uint8List?> tile(SourceTileId id);
}
