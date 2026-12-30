import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/glb_layout.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_placement.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_writer.dart';

/// Where a point of a survey file comes to stand in the world. Every
/// position is invented.
void main() {
  const file = SurveyPoint(400000, 5000000, 12);

  CavePlacement placement({
    double turnDegrees = 0,
    double horizontalScale = 1,
    double? altitudeM = 500,
    double latitude = 45,
    SurveyPoint filePoint = file,
  }) => CavePlacement(
    filePoint: filePoint,
    longitude: 10,
    latitude: latitude,
    altitudeM: altitudeM,
    turnDegrees: turnDegrees,
    horizontalScale: horizontalScale,
    basis: CavePlacementBasis.surveyed,
  );

  SurveyPoint off(double east, double north, [double up = 0]) =>
      SurveyPoint(file.x + east, file.y + north, file.z + up);

  // The length of a degree at 45 degrees north on WGS 84, as published.
  const metresPerDegreeNorth = 111131.75;
  const metresPerDegreeEast = 78846.81;

  /// Metres east and north of the placement's own point.
  (double, double) metres(WorldPoint point) => (
    (point.longitude - 10) * metresPerDegreeEast,
    (point.latitude - 45) * metresPerDegreeNorth,
  );

  void expectMetres(WorldPoint point, double east, double north) {
    final (e, n) = metres(point);
    expect(e, closeTo(east, 0.001), reason: 'east');
    expect(n, closeTo(north, 0.001), reason: 'north');
  }

  test('the point itself is where it is said to be', () {
    final point = placement(
      turnDegrees: 33,
      horizontalScale: 1.5,
    ).toWorld(file);
    expect((point.longitude, point.latitude, point.altitudeM), (10, 45, 500));
  });

  test('metres in the file are metres on the ground at 45 degrees north', () {
    expectMetres(placement().toWorld(off(1000, 0)), 1000, 0);
    expectMetres(placement().toWorld(off(0, 1000)), 0, 1000);
    expectMetres(placement().toWorld(off(-250, 40)), -250, 40);
  });

  test('a turn of two degrees moves a point one kilometre away by 35 m', () {
    final (east, north) = metres(
      placement(turnDegrees: 2).toWorld(off(0, 1000)),
    );
    expect(east, closeTo(34.899, 0.001), reason: 'clockwise, so to the east');
    expect(north, closeTo(999.391, 0.001));
    final moved = math.sqrt(east * east + math.pow(north - 1000, 2));
    expect(moved, closeTo(34.905, 0.001));
  });

  test('a quarter turn clockwise takes north to east and east to south', () {
    final turned = placement(turnDegrees: 90);
    expectMetres(turned.toWorld(off(0, 100)), 100, 0);
    expectMetres(turned.toWorld(off(100, 0)), 0, -100);
  });

  test('the scale is for the plan, never for heights', () {
    final point = placement(horizontalScale: 1.0004).toWorld(off(1000, 0, 80));
    expectMetres(point, 1000.4, 0);
    expect(point.altitudeM, 580);
  });

  test('without a height it still says where, and gives none', () {
    final point = placement(altitudeM: null).toWorld(off(0, 1000, 80));
    expectMetres(point, 0, 1000);
    expect(point.altitudeM, isNull);
  });

  test('agrees with the formula a SilexGIS server places stations by', () {
    /// The server's own steps, its turn counted anticlockwise.
    (double, double, double) server(
      SurveyPoint p, {
      required double turnDeg,
      required double scale,
      required double latitude,
    }) {
      const a = 6378137.0, f = 1.0 / 298.257223563, e2 = f * (2.0 - f);
      final radians = turnDeg * math.pi / 180.0;
      final dx = p.x - file.x, dy = p.y - file.y;
      final turnedX =
          file.x + (dx * math.cos(radians) - dy * math.sin(radians));
      final turnedY =
          file.y + (dx * math.sin(radians) + dy * math.cos(radians));
      final lat = latitude * math.pi / 180.0;
      final w = 1.0 - e2 * math.sin(lat) * math.sin(lat);
      final m = a * (1.0 - e2) / (w * math.sqrt(w));
      final n = a / math.sqrt(w);
      return (
        10 + (turnedX - file.x) * scale * 180.0 / (math.pi * n * math.cos(lat)),
        latitude + (turnedY - file.y) * scale * 180.0 / (math.pi * m),
        500 + (p.z - file.z),
      );
    }

    final random = math.Random(5);
    double within(double limit) => (random.nextDouble() * 2 - 1) * limit;
    for (var i = 0; i < 200; i++) {
      final turnDeg = within(180);
      final scale = 1 + within(0.01);
      final latitude = within(80);
      final point = off(within(5000), within(5000), within(500));
      final expected = server(
        point,
        turnDeg: turnDeg,
        scale: scale,
        latitude: latitude,
      );
      final got = placement(
        turnDegrees: -turnDeg,
        horizontalScale: scale,
        latitude: latitude,
      ).toWorld(point);
      // A tenth of a millimetre, in degrees.
      expect(got.longitude, closeTo(expected.$1, 1e-9));
      expect(got.latitude, closeTo(expected.$2, 1e-9));
      expect(got.altitudeM, closeTo(expected.$3, 1e-9));
    }
  });

  group('walls and survey line', () {
    /// The corners of the walls as the 3D engine draws them: moved by the
    /// node's transform, then laid out east, north and up on the plane that
    /// touches the ellipsoid at [anchor].
    List<WorldPoint> drawn(Uint8List glb, WorldPoint anchor) {
      final parts = splitGlb(glb);
      final json = jsonDecode(utf8.decode(parts.json)) as Map<String, dynamic>;
      final node = (json['nodes'] as List).single as Map<String, dynamic>;
      final [sx, sy, sz] = (node['scale'] as List).cast<double>();
      final [_, qy, _, qw] = (node['rotation'] as List).cast<double>();
      final cos = 1 - 2 * qy * qy;
      final sin = 2 * qy * qw;
      final view = (json['bufferViews'] as List)[1] as Map;
      final start = view['byteOffset'] as int;
      final corners = Uint8List.fromList(
        parts.binary.sublist(start, start + (view['byteLength'] as int)),
      ).buffer.asFloat32List();
      return [
        for (var i = 0; i < corners.length; i += 3)
          _onTangentPlane(
            anchor,
            east: cos * corners[i] * sx + sin * corners[i + 2] * sz,
            north: sin * corners[i] * sx - cos * corners[i + 2] * sz,
            up: corners[i + 1] * sy,
          ),
      ];
    }

    /// How far apart, in metres, the walls and the line put the same points.
    double apart({required double reach, required double turnDegrees}) {
      // Walls whose corners are stations, about an entrance at one end.
      final stations = [
        off(0, 0),
        off(reach, reach * 0.4, -reach * 0.1),
        off(reach * 0.3, reach, -reach * 0.2),
      ];
      final line = SurveyCentreline(
        stations: [
          for (final (i, at) in stations.indexed)
            SurveyStation(name: '$i', position: at),
        ],
        legs: const [],
      );
      final walls = SurveyWalls(
        positions: Float64List.fromList([
          for (final at in stations) ...[at.x, at.y, at.z],
        ]),
        triangles: Uint32List.fromList([0, 1, 2]),
      );
      final placed = placement(
        turnDegrees: turnDegrees,
        horizontalScale: 1.0004,
      );
      final corners = drawn(
        placeWallsGlb(
          writeWallsGlb(walls, line.origin),
          turnDegrees: placed.turnDegrees,
          horizontalScale: placed.horizontalScale,
        ),
        placed.wallsAnchor(line),
      );
      var most = 0.0;
      for (final (i, station) in stations.indexed) {
        final expected = placed.toWorld(station);
        final (e0, n0) = metres(expected);
        final (e1, n1) = metres(corners[i]);
        final up = corners[i].altitudeM! - expected.altitudeM!;
        most = math.max(
          most,
          math.sqrt(math.pow(e1 - e0, 2) + math.pow(n1 - n0, 2) + up * up),
        );
      }
      return most;
    }

    test('turned and stretched alike, land on the same places', () {
      for (final turn in [0.0, 2.0, 30.0, -75.0, 180.0]) {
        expect(
          apart(reach: 100, turnDegrees: turn),
          lessThan(0.01),
          reason: 'a cave of 100 m, turned $turn',
        );
        // The ground curves away under a flat model, and a degree is longer
        // up where the cave is than on the ellipsoid.
        expect(
          apart(reach: 1000, turnDegrees: turn),
          lessThan(0.15),
          reason: 'a cave of 1 km, turned $turn',
        );
      }
    });
  });

  test('refuses numbers that place nothing', () {
    for (final make in <CavePlacement Function()>[
      () => placement(latitude: 90),
      () => placement(latitude: double.nan),
      () => placement(turnDegrees: double.infinity),
      () => placement(horizontalScale: 0),
      () => placement(altitudeM: double.nan),
    ]) {
      expect(make, throwsArgumentError);
    }
  });
}

/// The point [east], [north] and [up] metres from [anchor] along straight
/// axes there, by way of earth-centred coordinates.
WorldPoint _onTangentPlane(
  WorldPoint anchor, {
  required double east,
  required double north,
  required double up,
}) {
  const a = 6378137.0, f = 1 / 298.257223563, e2 = f * (2 - f);
  final lon = anchor.longitude * math.pi / 180;
  final lat = anchor.latitude * math.pi / 180;
  double primeVertical(double at) =>
      a / math.sqrt(1 - e2 * math.sin(at) * math.sin(at));
  final n = primeVertical(lat);
  final h = anchor.altitudeM!;
  final x =
      (n + h) * math.cos(lat) * math.cos(lon) -
      math.sin(lon) * east -
      math.sin(lat) * math.cos(lon) * north +
      math.cos(lat) * math.cos(lon) * up;
  final y =
      (n + h) * math.cos(lat) * math.sin(lon) +
      math.cos(lon) * east -
      math.sin(lat) * math.sin(lon) * north +
      math.cos(lat) * math.sin(lon) * up;
  final z =
      (n * (1 - e2) + h) * math.sin(lat) +
      math.cos(lat) * north +
      math.sin(lat) * up;

  final fromAxis = math.sqrt(x * x + y * y);
  var latitude = math.atan2(z, fromAxis * (1 - e2));
  var height = 0.0;
  for (var i = 0; i < 10; i++) {
    final at = primeVertical(latitude);
    height = fromAxis / math.cos(latitude) - at;
    latitude = math.atan2(z, fromAxis * (1 - e2 * at / (at + height)));
  }
  return WorldPoint(
    longitude: math.atan2(y, x) * 180 / math.pi,
    latitude: latitude * 180 / math.pi,
    altitudeM: height,
  );
}
