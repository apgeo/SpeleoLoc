import 'dart:typed_data';

import 'package:speleoloc/services/map/mbtiles_isolate_reader.dart';
import 'package:speleoloc/services/map/mbtiles_reader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';

/// One of the caver's own MBTiles maps, laid over the 3D ground. Needs no
/// network. Whoever opened [reader] closes it.
class OwnMap implements TerrainMapSource {
  OwnMap(this.reader, {required this.credit});

  final MbTilesIsolateReader reader;

  @override
  final String credit;

  /// As on the surface map, for a file that does not say.
  static const int _usualMaximum = 19;

  @override
  int get maximumLevel => reader.metadata.maxZoom ?? _usualMaximum;

  @override
  GeoBounds get bounds => boundsOf(reader.metadata);

  /// What the file says it covers; the whole world when it says nothing or
  /// nonsense, as hand-made files do.
  static GeoBounds boundsOf(MbTilesMetadata metadata) {
    const limit = 85.0;
    if (metadata.hasBounds) {
      final west = metadata.west!.clamp(-180.0, 180.0);
      final east = metadata.east!.clamp(-180.0, 180.0);
      final south = metadata.south!.clamp(-limit, limit);
      final north = metadata.north!.clamp(-limit, limit);
      if (west < east && south < north) {
        return (west: west, south: south, east: east, north: north);
      }
    }
    return (west: -180, south: -limit, east: 180, north: limit);
  }

  @override
  Future<Uint8List?> tile(SourceTileId id) => reader.tile(id.z, id.x, id.y);
}
