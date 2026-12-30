import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Degrees. [west] is greater than [east] where a range crosses the date line.
typedef GeoBounds = ({double west, double south, double east, double north});

/// A rectangle of ground tiles of one level, both ends included.
typedef GroundTileRange = ({int startX, int startY, int endX, int endY});

/// Where ground came from, in words that must be shown with it.
typedef GroundCredit = ({String text, String? licence, String? link});

/// The ground and pictures one 3D view draws: the downloaded areas of one
/// source, seen as a single set of tiles.
///
/// Never of two sources together: they disagree by metres and share the
/// tiles above their cells.
abstract interface class TerrainTileSource {
  /// Differs whenever the set of areas behind it does. The 3D engine keeps a
  /// source whose address is unchanged, so this belongs in the address.
  String get setId;

  /// The full detail of each area, without its coarser surroundings.
  List<GeoBounds> get areas;

  List<GroundCredit> get credits;

  /// How much higher this ground counts than from sea level, in metres. An
  /// altitude above the sea is raised by it before it is drawn.
  double get heightOffsetM;

  /// The finest zoom any picture has.
  int get picturesToZoom;

  /// What pictures cover, surroundings included.
  GeoBounds get pictureBounds;

  /// For each level from 0, the tiles held. The engine asks only for these.
  Future<List<List<GroundTileRange>>> groundAvailable();

  /// A quantized-mesh tile, gzip-compressed, or null when there is none.
  Future<Uint8List?> ground(GroundTileId id);

  /// A PNG, or null when there is none.
  Future<Uint8List?> picture(SourceTileId id);
}
