import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Which ground a 3D view draws where a square was downloaded from more than
/// one source. One view never joins two of them, so there has to be a choice,
/// and it has to be the same wherever the app speaks of it.
extension DrawnGround on Iterable<TerrainArea> {
  /// The one downloaded last; a damaged one only when there is no other. Null
  /// where there is no usable ground of [cell].
  TerrainArea? drawnAt(GroundTileId cell) {
    TerrainArea? best;
    for (final area in this) {
      if (!area.isUsableCell || area.key.cell != cell) continue;
      if (best == null || _isBetter(area.info!, best.info!)) best = area;
    }
    return best;
  }

  static bool _isBetter(TerrainAreaInfo a, TerrainAreaInfo b) =>
      a.damaged != b.damaged ? b.damaged : a.created.isAfter(b.created);
}
