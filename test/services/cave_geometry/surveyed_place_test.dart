import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/surveyed_place.dart';
import 'package:speleoloc/services/cave_geometry/surveyed_placements.dart';

/// Which placement a cave is drawn by when several servers list one, and when
/// that is said. Everything is invented.
void main() {
  /// A kilometre of cave.
  final line = SurveyCentreline(
    stations: const [
      SurveyStation(name: 'c.1', position: SurveyPoint(0, 0, 0)),
      SurveyStation(name: 'c.2', position: SurveyPoint(1000, 100, -50)),
    ],
    legs: const [],
  );

  ListedPlacement at(
    String source, {
    SurveyPoint filePoint = const SurveyPoint(0, 0, 0),
    double north = 0,
    double? altitudeM = 800,
    double turnDegrees = 0,
  }) => (
    source: source,
    placement: CavePlacement(
      filePoint: filePoint,
      longitude: 10,
      latitude: 45 + north * degreesPerMetreAt(45).north,
      altitudeM: altitudeM,
      turnDegrees: turnDegrees,
      horizontalScale: 1,
      basis: CavePlacementBasis.surveyed,
    ),
  );

  SurveyedPlace? place(List<ListedPlacement> listed) =>
      SurveyedPlace.of(listed, line);

  test('none, or one, is what it is', () {
    expect(place([]), isNull);
    final one = place([at('a')])!;
    expect(one.source, 'a');
    expect(one.apartM, isNull);
  });

  test('less than a centimetre is the same place', () {
    expect(place([at('a'), at('b', north: 0.009)])!.apartM, isNull);
    expect(place([at('a'), at('b', altitudeM: 800.009)])!.apartM, isNull);
  });

  test('more is told, and the first is drawn', () {
    final found = place([at('a'), at('b', north: 0.02), at('c', north: 3)])!;
    expect(found.source, 'a');
    expect(found.apartM, closeTo(3, 0.001));
    expect(
      place([at('a'), at('b', altitudeM: 804)])!.apartM,
      closeTo(4, 0.001),
    );
  });

  test('also when they agree on the point they are given by', () {
    // One degree over a kilometre.
    expect(
      place([at('a'), at('b', turnDegrees: 1)])!.apartM,
      closeTo(17.5, 0.2),
    );
  });

  test('the one that knows the altitude goes first, and does not contradict '
      'one that does not', () {
    final found = place([at('a', altitudeM: null), at('b')])!;
    expect(found.source, 'b');
    expect(found.apartM, isNull);
  });

  test('the same place by another point of the file is the same', () {
    final other = at('a').placement.toWorld(const SurveyPoint(500, 50, -20));
    final found = place([
      at('a'),
      (
        source: 'b',
        placement: CavePlacement(
          filePoint: const SurveyPoint(500, 50, -20),
          longitude: other.longitude,
          latitude: other.latitude,
          altitudeM: other.altitudeM,
          turnDegrees: 0,
          horizontalScale: 1,
          basis: CavePlacementBasis.surveyed,
        ),
      ),
    ])!;
    expect(found.apartM, isNull);
  });
}
