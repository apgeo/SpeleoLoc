import 'dart:math' as math;
import 'dart:typed_data';

/// A point in a survey file's own coordinates: metres east, north and up on
/// whatever grid the file was made in.
class SurveyPoint {
  const SurveyPoint(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  @override
  bool operator ==(Object other) =>
      other is SurveyPoint && other.x == x && other.y == y && other.z == z;

  @override
  int get hashCode => Object.hash(x, y, z);

  @override
  String toString() => 'SurveyPoint($x, $y, $z)';
}

class SurveyStation {
  const SurveyStation({
    required this.name,
    required this.position,
    this.isEntrance = false,
    this.isSurface = false,
    this.isAnonymous = false,
  });

  /// The dotted name, spelled as the 3D viewer reports it: place mappings
  /// store that spelling.
  final String name;
  final SurveyPoint position;
  final bool isEntrance;

  /// Only on legs above ground. The formats differ for a station of a surface
  /// survey that shares its point with one of the cave.
  final bool isSurface;

  /// The far end of a wall shot, which the survey gave no name of its own.
  final bool isAnonymous;
}

class SurveyLeg {
  const SurveyLeg({
    required this.from,
    required this.to,
    this.isSurface = false,
    this.isDuplicate = false,
    this.isSplay = false,
  });

  final SurveyPoint from;
  final SurveyPoint to;

  /// Measured above ground.
  final bool isSurface;

  /// Surveyed a second time.
  final bool isDuplicate;

  /// A shot at the passage wall, not along the passage.
  final bool isSplay;
}

/// The survey line of a cave: its stations and legs, and where they lie.
class SurveyCentreline {
  /// Needs at least one leg or station.
  factory SurveyCentreline({
    required List<SurveyStation> stations,
    required List<SurveyLeg> legs,
  }) {
    var minX = double.infinity, minY = double.infinity, minZ = double.infinity;
    var maxX = -double.infinity,
        maxY = -double.infinity,
        maxZ = -double.infinity;
    void include(SurveyPoint point) {
      minX = math.min(minX, point.x);
      minY = math.min(minY, point.y);
      minZ = math.min(minZ, point.z);
      maxX = math.max(maxX, point.x);
      maxY = math.max(maxY, point.y);
      maxZ = math.max(maxZ, point.z);
    }

    for (final station in stations) {
      include(station.position);
    }
    for (final leg in legs) {
      include(leg.from);
      include(leg.to);
    }
    if (minX > maxX) throw ArgumentError('a survey line without any point');
    return SurveyCentreline._(
      stations,
      legs,
      SurveyPoint(minX, minY, minZ),
      SurveyPoint(maxX, maxY, maxZ),
    );
  }

  SurveyCentreline._(this.stations, this.legs, this.min, this.max);

  final List<SurveyStation> stations;
  final List<SurveyLeg> legs;

  /// The corners of the box around every station and leg end, the ends of
  /// wall shots included.
  final SurveyPoint min;
  final SurveyPoint max;

  /// The middle of that box, and the zero point of the wall model.
  ///
  /// Its x and y are the point a SilexGIS server places the cave by: the
  /// middle over the same points, by the same arithmetic. A different rule
  /// here would shift the cave against the server's numbers.
  late final SurveyPoint origin = SurveyPoint(
    (min.x + max.x) / 2,
    (min.y + max.y) / 2,
    (min.z + max.z) / 2,
  );

  /// The station a place mapping names, or null. Of two with one name the
  /// last counts, as in the 3D viewer's page.
  SurveyStation? stationNamed(String name) => switch (_byName[name]) {
    final index? => stations[index],
    null => null,
  };

  late final Map<String, int> _byName = {
    for (final (index, station) in stations.indexed)
      if (!station.isAnonymous) station.name: index,
  };
}

/// The cave's wall surfaces as one mesh.
class SurveyWalls {
  const SurveyWalls({required this.positions, required this.triangles});

  /// Three numbers (x, y, z) per vertex, in the file's coordinates.
  final Float64List positions;

  /// Three vertex numbers per triangle, neighbours wound the same way.
  final Uint32List triangles;

  int get vertexCount => positions.length ~/ 3;
  int get triangleCount => triangles.length ~/ 3;
}

/// What a survey file draws, untransformed: nothing here says where on Earth
/// the cave is.
class SurveyGeometry {
  const SurveyGeometry({required this.centreline, required this.walls});

  final SurveyCentreline centreline;
  final SurveyWalls walls;
}
