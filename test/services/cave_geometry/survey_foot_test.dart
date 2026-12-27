import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/survey_foot.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// Which point of a survey is set on the ground. Everything is invented.
void main() {
  final cave = Uuid.v7(), model = Uuid.v7();

  const plain = [
    SurveyStation(name: 'c.low', position: SurveyPoint(0, 0, -40)),
    SurveyStation(name: 'c.top', position: SurveyPoint(9, 0, 12)),
    SurveyStation(
      name: 'c.path',
      position: SurveyPoint(20, 0, 80),
      isSurface: true,
    ),
    SurveyStation(
      name: 'c.-',
      position: SurveyPoint(9, 1, 14),
      isAnonymous: true,
    ),
  ];
  const doors = [
    SurveyStation(
      name: 'c.lower door',
      position: SurveyPoint(1, 0, -30),
      isEntrance: true,
    ),
    SurveyStation(
      name: 'c.upper door',
      position: SurveyPoint(2, 0, 5),
      isEntrance: true,
    ),
  ];

  CavePlace place(String title, {bool main = false, bool isEntrance = true}) =>
      CavePlace(
        uuid: Uuid.v7(),
        title: title,
        caveUuid: cave,
        isEntrance: isEntrance && !main ? 1 : 0,
        isMainEntrance: main ? 1 : 0,
      );

  CavePlaceModelStation at(
    CavePlace place,
    String station, {
    double? splayUp,
  }) => CavePlaceModelStation(
    uuid: Uuid.v7(),
    cavePlaceUuid: place.uuid,
    caveUuid: cave,
    documentationFileUuid: model,
    station: station,
    splayUp: splayUp,
    needsReview: 0,
  );

  SurveyFoot foot(
    List<SurveyStation> stations, {
    List<CavePlace> places = const [],
    List<CavePlaceModelStation> mappings = const [],
    List<SurveyLeg> legs = const [],
  }) => SurveyFoot.of(
    places: places,
    mappings: mappings,
    line: SurveyCentreline(stations: stations, legs: legs),
  );

  test('a mapped entrance goes first, the main one before others', () {
    final a = place('A'), main = place('Main', main: true);
    final hall = place('A hall', isEntrance: false);
    final found = foot(
      [...plain, ...doors],
      places: [hall, a, main],
      mappings: [
        at(hall, 'c.top'),
        at(a, 'c.top'),
        at(main, 'c.low', splayUp: 2),
      ],
    );
    expect(found.reason, SurveyFootReason.mappedEntrance);
    expect(found.name, 'Main');
    expect(found.point, const SurveyPoint(0, 0, -38));
  });

  test('one at a station of another file gives way to the next', () {
    final a = place('A'), main = place('Main', main: true);
    final found = foot(
      plain,
      places: [main, a],
      mappings: [at(main, 'gone'), at(a, 'c.low')],
    );
    expect(found.name, 'A');
  });

  test('then the station the survey marks, of several the highest', () {
    final found = foot([...plain, ...doors], places: [place('Unmapped')]);
    expect(found.reason, SurveyFootReason.markedEntrance);
    expect(found.name, 'c.upper door');
  });

  test('then the highest station of the cave, not of a survey above it', () {
    final found = foot(plain);
    expect(found.reason, SurveyFootReason.highestStation);
    expect(found.name, 'c.top');
    expect(foot([plain[2]]).name, 'c.path');
  });

  test('a line without any station still has a point', () {
    final found = foot(
      const [],
      legs: const [
        SurveyLeg(from: SurveyPoint(0, 0, 1), to: SurveyPoint(0, 0, 7)),
        SurveyLeg(from: SurveyPoint(0, 0, 7), to: SurveyPoint(0, 0, 3)),
      ],
    );
    expect(found.point.z, 7);
    expect(found.name, isNull);
  });
}
