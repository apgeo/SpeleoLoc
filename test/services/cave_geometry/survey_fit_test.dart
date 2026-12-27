import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_fit.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// When an entrance's coordinates are said to be far from its survey.
/// Everything is invented.
void main() {
  final cave = Uuid.v7(), model = Uuid.v7();
  const station = SurveyPoint(100, 200, 30);

  /// Two entrances' worth of a survey, its point (0, 0) at 10° E, 45° N.
  SurveyFit? fit(
    List<({double east, double north})> off, {
    double longitude = 10,
    double turnDegrees = 0,
  }) {
    final surveyed = CavePlacement(
      filePoint: const SurveyPoint(0, 0, 0),
      longitude: longitude,
      latitude: 45,
      altitudeM: 800,
      turnDegrees: turnDegrees,
      horizontalScale: 1,
      basis: CavePlacementBasis.surveyed,
    );
    final at = surveyed.toWorld(station);
    final perMetre = degreesPerMetreAt(at.latitude);
    final places = [
      for (final (index, by) in off.indexed)
        CavePlace(
          uuid: Uuid.v7(),
          title: 'E${index + 1}',
          caveUuid: cave,
          longitude: (at.longitude + by.east * perMetre.east + 540) % 360 - 180,
          latitude: at.latitude + by.north * perMetre.north,
          isEntrance: 1,
          isMainEntrance: 0,
        ),
    ];
    return SurveyFit.of(
      surveyed,
      EntrancePlacements.of(
        places: places,
        mappings: [
          for (final place in places)
            CavePlaceModelStation(
              uuid: Uuid.v7(),
              cavePlaceUuid: place.uuid,
              caveUuid: cave,
              documentationFileUuid: model,
              station: 'c.1',
              needsReview: 0,
            ),
        ],
        saved: const [],
        line: SurveyCentreline(
          stations: const [SurveyStation(name: 'c.1', position: station)],
          legs: const [],
        ),
        fileSha256: 'ab',
      ).entrances,
    );
  }

  test('what a phone is off by at an entrance is nothing to report', () {
    expect(fit([]), isNull);
    expect(fit([(east: 50, north: 0)]), isNull);
    expect(fit([(east: 60, north: -75)]), isNull);
  });

  test('more than that is, by how much', () {
    final found = fit([(east: 90, north: -120)], turnDegrees: 40)!;
    expect(found.compared, 1);
    expect(found.far.single.title, 'E1');
    expect(found.far.single.distanceM, closeTo(150, 0.1));
  });

  test('one that is off among others that fit is the one named', () {
    final found = fit([
      (east: 5, north: 0),
      (east: 0, north: 4000),
      (east: -20, north: 8),
    ])!;
    expect(found.isMost, isFalse);
    expect(found.far.map((gap) => gap.title), ['E2']);
    // Of two, the one that fits speaks for the survey: by chance it would not.
    expect(fit([(east: 0, north: 0), (east: 300, north: 0)])!.isMost, isFalse);
  });

  test('when most are off, one slip more does not make the distance', () {
    final found = fit([
      (east: 130, north: 0),
      (east: 0, north: 140),
      (east: 0, north: 90000),
      (east: 3, north: 0),
    ])!;
    expect(found.isMost, isTrue);
    expect(found.compared, 4);
    expect(found.usualDistanceM, closeTo(140, 0.1));
  });

  test('works across the date line', () {
    expect(fit([(east: 30, north: 0)], longitude: 179.9986), isNull);
    expect(
      fit([(east: 150, north: 0)], longitude: 179.9986)!.usualDistanceM,
      closeTo(150, 0.1),
    );
  });
}
