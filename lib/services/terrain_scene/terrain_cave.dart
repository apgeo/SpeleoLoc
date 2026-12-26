import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';

/// A cave as the 3D view draws it: what its survey file holds, and where
/// that stands.
class TerrainCave {
  /// At the altitudes its placement gives, in metres above sea level.
  TerrainCave(this.geometry, this.placement) : standsOnGround = false {
    _checkAltitude();
  }

  /// With the placement's file point standing on the ground as it is drawn
  /// there: the altitudes of [placement] count from that ground, not from
  /// the sea. The page knows the ground's height and finds it again when
  /// finer ground arrives; `TerrainCaveDrawn` says what it found.
  TerrainCave.onGround(this.geometry, this.placement) : standsOnGround = true {
    _checkAltitude();
  }

  final CaveGeometry geometry;
  final CavePlacement placement;
  final bool standsOnGround;

  void _checkAltitude() {
    if (placement.altitudeM == null) {
      throw ArgumentError.value(placement, 'placement', 'without an altitude');
    }
  }
}
