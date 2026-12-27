import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/silexgis/model/sync_survey_models.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_repository.dart';
import 'package:speleoloc/services/terrain_scene/cave_lines_json.dart';

/// A model's placement from the wire to the 3D page, against the protocol's
/// own sentence: `(x − originX, y − originY)`, turned counter-clockwise by
/// `turnDeg` and multiplied by `horizontalScale`, is metres east and north of
/// `longitude`, `latitude`; the altitude is `altitudeM + (z − originZ)`.
///
/// The sentence is worked out here anew, and nothing of the app's arithmetic
/// is used for it. Every number is invented.
void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());

  // The length of a degree at 45 degrees north on WGS 84, as published.
  const metresPerDegreeNorth = 111131.75;
  const metresPerDegreeEast = 78846.81;

  Future<CavePlacement> received(Map<String, Object?> placement) async {
    final models = SilexgisSurveyModelRepository(db);
    final document = Uuid.v7();
    await models.record(
      'p-1',
      Uuid.v7(),
      Uuid.v7(),
      document,
      SyncSurveyModel.fromJson(<String, Object?>{
        'id': 'm',
        'caveId': 'c',
        'documentId': 'd',
        'format': 'lox',
        'sha256': 'ab',
        'placement': placement,
      }),
    );
    return (await models.surveyedPlacements(
      document,
      fileSha256: 'ab',
    )).single.placement;
  }

  /// Metres east, north and above the sea, by the protocol.
  (double, double, double) byProtocol(
    Map<String, Object?> placement,
    SurveyPoint p,
  ) {
    double of(String name) => (placement[name]! as num).toDouble();
    // A turn counter-clockwise is a multiplication by e^(i·turn).
    final angle = of('turnDeg') * math.pi / 180;
    final dx = p.x - of('originX'), dy = p.y - of('originY');
    final distance = math.sqrt(dx * dx + dy * dy);
    final direction = math.atan2(dy, dx) + angle;
    return (
      distance * math.cos(direction) * of('horizontalScale'),
      distance * math.sin(direction) * of('horizontalScale'),
      of('altitudeM') + (p.z - of('originZ')),
    );
  }

  final cases = <String, Map<String, Object?>>{
    'a file on a projected grid': const {
      'originX': 350000.0,
      'originY': 400000.0,
      'originZ': 0,
      'longitude': 23.0,
      'latitude': 45.0,
      'altitudeM': 800.0,
      'turnDeg': 1.25,
      'horizontalScale': 1.0004,
    },
    'one whose heights start elsewhere, turned the other way': const {
      'originX': 612345.67,
      'originY': 4987654.32,
      'originZ': 250.5,
      'longitude': 23.0,
      'latitude': 45.0,
      'altitudeM': 1200.0,
      'turnDeg': -2.5,
      'horizontalScale': 0.9996,
    },
    'a file in local metres': const {
      'originX': 0,
      'originY': 0,
      'originZ': 0,
      'longitude': 23.0,
      'latitude': 45.0,
      'altitudeM': 640.25,
      'turnDeg': 0,
      'horizontalScale': 1,
    },
  };

  for (final MapEntry(key: name, value: wire) in cases.entries) {
    test('$name is drawn where the protocol puts it, to the '
        'centimetre', () async {
      final placement = await received(wire);
      final x = (wire['originX']! as num).toDouble();
      final y = (wire['originY']! as num).toDouble();
      final z = (wire['originZ']! as num).toDouble();
      final points = [
        SurveyPoint(x, y, z),
        SurveyPoint(x + 1000, y, z - 120),
        SurveyPoint(x, y + 1000, z + 35.5),
        SurveyPoint(x - 640, y + 310, z - 7.25),
        SurveyPoint(x - 12.3, y - 890, z),
      ];
      final line = SurveyCentreline(
        stations: [
          for (final (i, p) in points.indexed)
            SurveyStation(name: '$i', position: p),
        ],
        legs: [
          for (var i = 1; i < points.length; i++)
            SurveyLeg(from: points[i - 1], to: points[i]),
        ],
      );
      final drawn = caveLinesJson(line, placement)['legs']! as List<num>;
      for (var i = 1; i < points.length; i++) {
        final (east, north, altitude) = byProtocol(wire, points[i]);
        final at = (i - 1) * 6 + 3;
        expect(
          (drawn[at] - 23.0) * metresPerDegreeEast,
          closeTo(east, 0.01),
          reason: 'east of point $i',
        );
        expect(
          (drawn[at + 1] - 45.0) * metresPerDegreeNorth,
          closeTo(north, 0.01),
          reason: 'north of point $i',
        );
        expect(drawn[at + 2], closeTo(altitude, 0.01), reason: 'height of $i');
      }
    });
  }

  test('a turn the server counts as two degrees swings what is north in the '
      'file to the west', () async {
    final placement = await received({
      ...cases['a file on a projected grid']!,
      'turnDeg': 2,
      'horizontalScale': 1,
    });
    final north = placement.toWorld(const SurveyPoint(350000, 401000, 0));
    // sin and cos of 2 degrees, over a kilometre.
    expect(
      (north.longitude - 23) * metresPerDegreeEast,
      closeTo(-34.899, 0.01),
    );
    expect(
      (north.latitude - 45) * metresPerDegreeNorth,
      closeTo(999.391, 0.01),
    );
    expect(placement.turnDegrees, -2);
  });
}
