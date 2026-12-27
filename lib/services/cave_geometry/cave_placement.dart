import 'dart:math' as math;

import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// How a model's place in the world is known.
enum CavePlacementBasis {
  /// From the coordinate system its survey was made in.
  surveyed,

  /// From the position of one mapped entrance, with north taken to be the
  /// file's own.
  approximate,
}

/// A point of the world, in WGS 84 degrees.
class WorldPoint {
  const WorldPoint({
    required this.longitude,
    required this.latitude,
    this.altitudeM,
  });

  final double longitude;
  final double latitude;

  /// Metres above sea level, or null while the placement has no height.
  final double? altitudeM;

  @override
  String toString() => 'WorldPoint($longitude, $latitude, $altitudeM)';
}

/// Where a survey file's own coordinates stand in the world: one point of
/// the file is at one point of the world, and everything else is metres from
/// there, turned, stretched in plan and laid along the ellipsoid.
///
/// The arithmetic is the one a SilexGIS server places the same file by, so
/// that numbers it hands over put every station where it has them. It bends
/// the survey along the ellipsoid while the wall model stays flat, so the
/// two part by some ten centimetres at the ends of a one-kilometre cave,
/// which is less than such a survey is off by itself.
class CavePlacement {
  CavePlacement({
    required this.filePoint,
    required this.longitude,
    required this.latitude,
    required this.altitudeM,
    required this.turnDegrees,
    required this.horizontalScale,
    required this.basis,
  }) {
    if (!longitude.isFinite) throw ArgumentError.value(longitude, 'longitude');
    // At a pole there is no east to go by.
    if (!latitude.isFinite || latitude.abs() >= 90) {
      throw ArgumentError.value(latitude, 'latitude');
    }
    if (altitudeM case final altitude? when !altitude.isFinite) {
      throw ArgumentError.value(altitude, 'altitudeM');
    }
    if (!turnDegrees.isFinite) {
      throw ArgumentError.value(turnDegrees, 'turnDegrees');
    }
    if (!horizontalScale.isFinite || horizontalScale <= 0) {
      throw ArgumentError.value(horizontalScale, 'horizontalScale');
    }
  }

  /// The point of the file whose place in the world is given.
  final SurveyPoint filePoint;

  final double longitude;
  final double latitude;

  /// Of [filePoint], in metres above sea level; null while it is not known.
  final double? altitudeM;

  /// From the file's north to true north, clockwise seen from above, as
  /// `placeWallsGlb` takes it. A SilexGIS server counts the other way.
  final double turnDegrees;

  /// Ground metres per metre of the file in plan. Heights are not scaled.
  final double horizontalScale;

  final CavePlacementBasis basis;

  late final ({double north, double east}) _degreesPerMetre = degreesPerMetreAt(
    latitude,
  );

  late final double _cos = math.cos(turnDegrees * math.pi / 180);
  late final double _sin = math.sin(turnDegrees * math.pi / 180);

  WorldPoint toWorld(SurveyPoint point) {
    final dx = (point.x - filePoint.x) * horizontalScale;
    final dy = (point.y - filePoint.y) * horizontalScale;
    final east = dx * _cos + dy * _sin;
    final north = dy * _cos - dx * _sin;
    final altitude = altitudeM;
    return WorldPoint(
      longitude: longitude + east * _degreesPerMetre.east,
      latitude: latitude + north * _degreesPerMetre.north,
      altitudeM: altitude == null ? null : altitude + (point.z - filePoint.z),
    );
  }

  /// The same place and turn, with heights that put [point] at [altitudeM].
  CavePlacement withPointAt(SurveyPoint point, {required double altitudeM}) =>
      CavePlacement(
        filePoint: filePoint,
        longitude: longitude,
        latitude: latitude,
        altitudeM: altitudeM - (point.z - filePoint.z),
        turnDegrees: turnDegrees,
        horizontalScale: horizontalScale,
        basis: basis,
      );

  /// Where the wall model's zero point stands. The model itself carries
  /// [turnDegrees] and [horizontalScale], which `placeWallsGlb` puts there.
  WorldPoint wallsAnchor(SurveyCentreline line) => toWorld(line.origin);
}

/// Metres from [a] to [b] along the ground, heights left out. For places near
/// each other: it goes by one metre's length at [a].
double groundDistanceM(WorldPoint a, WorldPoint b) {
  final perMetre = degreesPerMetreAt(a.latitude);
  // Never the long way round the Earth.
  final across = (b.longitude - a.longitude + 540) % 360 - 180;
  final east = across / perMetre.east;
  final north = (b.latitude - a.latitude) / perMetre.north;
  return math.sqrt(east * east + north * north);
}

/// How many degrees of latitude and of longitude a metre is on the WGS 84
/// ellipsoid at [latitude], by its radii of curvature there.
({double north, double east}) degreesPerMetreAt(double latitude) {
  const equatorialRadius = 6378137.0;
  const flattening = 1 / 298.257223563;
  const eccentricitySquared = flattening * (2 - flattening);
  final radians = latitude * math.pi / 180;
  final sin = math.sin(radians);
  final w = 1 - eccentricitySquared * sin * sin;
  final meridian =
      equatorialRadius * (1 - eccentricitySquared) / (w * math.sqrt(w));
  final primeVertical = equatorialRadius / math.sqrt(w);
  return (
    north: 180 / (math.pi * meridian),
    east: 180 / (math.pi * primeVertical * math.cos(radians)),
  );
}
