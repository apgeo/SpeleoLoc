import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// A cave as the 3D view draws it: what its survey file holds, and where
/// that stands.
class TerrainCave {
  /// At the altitudes its placement gives, in metres above sea level.
  TerrainCave(this.geometry, this.placement)
    : standsOnGround = false,
      footPoint = placement.filePoint {
    _checkAltitude();
  }

  /// With [footPoint], or else the placement's file point, standing on the
  /// ground as it is drawn there: the altitudes of [placement] count from
  /// that ground, not from the sea. The page knows the ground's height and
  /// finds it again when finer ground arrives; `TerrainCaveDrawn` says what
  /// it found.
  TerrainCave.onGround(this.geometry, this.placement, {SurveyPoint? footPoint})
    : standsOnGround = true,
      footPoint = footPoint ?? placement.filePoint {
    _checkAltitude();
  }

  /// The same cave [metres] higher, for ground that counts its heights from
  /// elsewhere than sea level. One that stands on the ground stays as it is:
  /// it takes its height from that ground already.
  TerrainCave raisedBy(double metres) => standsOnGround || metres == 0
      ? this
      : TerrainCave(
          geometry,
          placement.withPointAt(
            placement.filePoint,
            altitudeM: placement.altitudeM! + metres,
          ),
        );

  final CaveGeometry geometry;
  final CavePlacement placement;
  final bool standsOnGround;

  /// The point of the survey file whose spot on the ground is asked for.
  final SurveyPoint footPoint;

  void _checkAltitude() {
    if (placement.altitudeM == null) {
      throw ArgumentError.value(placement, 'placement', 'without an altitude');
    }
  }
}
