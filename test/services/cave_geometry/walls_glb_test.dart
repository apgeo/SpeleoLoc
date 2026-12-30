import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/glb_layout.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_reader.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_placement.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_writer.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';

/// The wall model as the 3D engine takes it: about its own zero point, east
/// along +X, up along +Y, north along −Z. All of it invented.
void main() {
  Map<String, dynamic> jsonOf(Uint8List glb) =>
      jsonDecode(utf8.decode(splitGlb(glb).json)) as Map<String, dynamic>;
  Map<String, dynamic> nodeOf(Uint8List glb) =>
      (jsonOf(glb)['nodes'] as List).single as Map<String, dynamic>;

  /// The numbers of accessor [index]: 0 corners, 1 positions, 2 normals.
  List<num> valuesOf(Uint8List glb, int index) {
    final view = (jsonOf(glb)['bufferViews'] as List)[index] as Map;
    final start = view['byteOffset'] as int;
    // Copied, so that the lists start on a boundary of their own.
    final bytes = Uint8List.fromList(
      splitGlb(glb).binary.sublist(start, start + (view['byteLength'] as int)),
    );
    return index == 0
        ? bytes.buffer.asUint32List()
        : bytes.buffer.asFloat32List();
  }

  // A triangle lying flat, far from the grid's zero: a corner, one metre
  // east of it and two metres north of it.
  final flat = SurveyWalls(
    positions: Float64List.fromList([
      ...[400000.123, 5000000.456, 800.0],
      ...[400001.123, 5000000.456, 800.0],
      ...[400000.123, 5000002.456, 800.0],
    ]),
    triangles: Uint32List.fromList([0, 1, 2]),
  );
  const origin = SurveyPoint(400000, 5000000, 790);

  test('takes the origin off before rounding, and turns to the glTF axes', () {
    final glb = writeWallsGlb(flat, origin);
    final expected = [
      ...[0.123, 10.0, -0.456],
      ...[1.123, 10.0, -0.456],
      ...[0.123, 10.0, -2.456],
    ];
    final positions = valuesOf(glb, 1);
    for (var i = 0; i < expected.length; i++) {
      expect(positions[i], closeTo(expected[i], 1e-6), reason: '$i');
    }
    expect(valuesOf(glb, 0), [0, 1, 2]);
    // Anticlockwise from above, so it faces up.
    expect(valuesOf(glb, 2), [0, 1, 0, 0, 1, 0, 0, 1, 0]);
    expect(nodeOf(glb), {'name': 'walls', 'mesh': 0});
  });

  test('a fixture comes out whole', () {
    final cave = readSurveyGeometry(
      File('test_data/cave_models/test_surface.lox').readAsBytesSync(),
      SurveyModelFormat.lox,
    );
    final glb = writeWallsGlb(cave.walls, cave.centreline.origin);
    expect(valuesOf(glb, 0), cave.walls.triangles);
    final positions = valuesOf(glb, 1);
    final walls = cave.walls.positions;
    final zero = cave.centreline.origin;
    for (var i = 0; i < walls.length; i += 3) {
      expect(positions[i] + zero.x, closeTo(walls[i], 1e-4));
      expect(zero.y - positions[i + 2], closeTo(walls[i + 1], 1e-4));
      expect(positions[i + 1] + zero.z, closeTo(walls[i + 2], 1e-4));
    }
    final accessor = (jsonOf(glb)['accessors'] as List)[1] as Map;
    for (var axis = 0; axis < 3; axis++) {
      final along = [
        for (var i = axis; i < positions.length; i += 3) positions[i],
      ];
      expect((accessor['min'] as List)[axis], along.reduce(math.min));
      expect((accessor['max'] as List)[axis], along.reduce(math.max));
    }
  });

  group('placing', () {
    /// Where the node's transform puts a point, in metres east, north, up.
    List<double> placed(Uint8List glb, List<double> eastNorthUp) {
      final node = nodeOf(glb);
      final [sx, sy, sz] = (node['scale'] as List).cast<double>();
      final [qx, qy, qz, qw] = (node['rotation'] as List).cast<double>();
      expect([qx, qz], [0, 0], reason: 'about the vertical only');
      expect(qy * qy + qw * qw, closeTo(1, 1e-12));
      final x = eastNorthUp[0] * sx;
      final y = eastNorthUp[2] * sy;
      final z = -eastNorthUp[1] * sz;
      // The rotation matrix of a quaternion (0, qy, 0, qw).
      final cos = 1 - 2 * qy * qy;
      final sin = 2 * qy * qw;
      return [cos * x + sin * z, sin * x - cos * z, y];
    }

    Matcher near(List<double> point) => pairwiseCompare<double, double>(
      point,
      (a, b) => (a - b).abs() < 1e-9,
      'near',
    );

    final glb = writeWallsGlb(flat, origin);

    test('turns clockwise seen from above', () {
      final turned = placeWallsGlb(glb, turnDegrees: 90, horizontalScale: 1);
      expect(placed(turned, [0, 1, 0]), near([1, 0, 0]));
      expect(placed(turned, [1, 0, 5]), near([0, -1, 5]));
      final back = placeWallsGlb(glb, turnDegrees: -30, horizontalScale: 1);
      expect(placed(back, [0, 1, 0]), near([-0.5, math.sqrt(3) / 2, 0]));
    });

    test('stretches the plan and not the height', () {
      final wide = placeWallsGlb(glb, turnDegrees: 0, horizontalScale: 1.5);
      expect(placed(wide, [2, 4, 6]), near([3, 6, 6]));
    });

    test('leaves the vertices and the given file alone', () {
      final before = Uint8List.fromList(glb);
      final once = placeWallsGlb(glb, turnDegrees: 12, horizontalScale: 1.0004);
      expect(glb, before);
      expect(splitGlb(once).binary, splitGlb(glb).binary);
      expect(jsonOf(once)['accessors'], jsonOf(glb)['accessors']);
      // A second placement replaces the first.
      expect(
        placeWallsGlb(once, turnDegrees: 7, horizontalScale: 2),
        placeWallsGlb(glb, turnDegrees: 7, horizontalScale: 2),
      );
    });

    test('refuses a placement that is none, and another file', () {
      for (final (turn, scale) in [
        (double.nan, 1.0),
        (0.0, 0.0),
        (0.0, double.infinity),
      ]) {
        expect(
          () => placeWallsGlb(glb, turnDegrees: turn, horizontalScale: scale),
          throwsArgumentError,
        );
      }
      expect(
        () => placeWallsGlb(
          Uint8List.sublistView(glb, 0, glb.length - 4),
          turnDegrees: 0,
          horizontalScale: 1,
        ),
        throwsFormatException,
      );
    });
  });
}
