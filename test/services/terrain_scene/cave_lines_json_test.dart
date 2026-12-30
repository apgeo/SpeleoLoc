import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/terrain_scene/cave_lines_json.dart';

import 'scene_fixtures.dart';

void main() {
  const a = SurveyPoint(0, 0, 0);
  const b = SurveyPoint(100, 0, -20);
  const c = SurveyPoint(100, 50, 5);
  final line = SurveyCentreline(
    stations: const [SurveyStation(name: 'a', position: a)],
    legs: const [
      SurveyLeg(from: a, to: b),
      SurveyLeg(from: b, to: c, isSplay: true),
      SurveyLeg(from: a, to: c, isSurface: true),
    ],
  );

  test('tells legs under ground from those above, and drops wall shots', () {
    final json = caveLinesJson(line, placed(line, altitudeM: 700));
    expect(json['legs'], hasLength(6));
    expect(json['surfaceLegs'], hasLength(6));
    final legs = json['legs']! as List<num>;
    expect(legs.sublist(0, 3), [20.25, 40.25, 700]);
    expect(legs[5], 680);
    expect(json['topAltitude'], 705);
  });

  test('a turn by hand can be worked out from what it gives', () {
    final json = caveLinesJson(line, placed(line));
    final [east as num, north as num] = json['degreesPerMetre']! as List;
    final legs = json['legs']! as List<num>;
    expect((legs[3] - legs[0]) / east, closeTo(100, 1e-3));
    expect((legs[4] - legs[1]) / north, closeTo(0, 1e-3));
    expect(json['pivot'], [20.25, 40.25]);
    final anchor = json['wallsAnchor']! as List<num>;
    expect((anchor[0] - 20.25) / east, closeTo(line.origin.x, 1e-3));
    expect((anchor[1] - 40.25) / north, closeTo(line.origin.y, 1e-3));
    expect(anchor[2], line.origin.z);
  });

  test('the ground can be read at another point than the placement\'s '
      'own', () {
    final placement = placed(line, turnDegrees: 90);
    final own = caveLinesJson(line, placement);
    final json = caveLinesJson(line, placement, pivot: b);
    final [longitude as num, latitude as num] = json['pivot']! as List;
    final [_, north as num] = json['degreesPerMetre']! as List;
    // East in the file is south, turned a quarter clockwise.
    expect(longitude, closeTo(20.25, 1e-9));
    expect((latitude - 40.25) / north, closeTo(-100, 1e-3));
    expect(json['legs'], own['legs'], reason: 'the cave itself stays');
    expect(json['wallsAnchor'], own['wallsAnchor']);
  });

  test('writes no more digits than say something', () {
    final json = caveLinesJson(line, placed(line, turnDegrees: 33.3));
    for (final number in (json['legs']! as List<num>)) {
      expect('$number'.length, lessThan(15));
    }
  });

  test('sixty thousand legs are made in a blink', () {
    final many = SurveyCentreline(
      stations: const [SurveyStation(name: 'a', position: a)],
      legs: [
        for (var i = 0; i < 60000; i++)
          SurveyLeg(
            from: SurveyPoint(i / 7, i / 3, -i / 100),
            to: SurveyPoint((i + 1) / 7, (i + 1) / 3, -(i + 1) / 100),
          ),
      ],
    );
    final watch = Stopwatch()..start();
    final text = jsonEncode(caveLinesJson(many, placed(many)));
    printOnFailure('${watch.elapsedMilliseconds} ms, ${text.length} bytes');
    expect(watch.elapsedMilliseconds, lessThan(3000));
  });
}
