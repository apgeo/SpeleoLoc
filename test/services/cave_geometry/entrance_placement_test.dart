import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// Which entrances can place a survey model, why none can, and where the
/// model then stands. All rows and positions are invented.
void main() {
  final cave = Uuid.v7();
  final model = Uuid.v7();

  final line = SurveyCentreline(
    stations: const [
      SurveyStation(name: 'cave.1', position: SurveyPoint(100, 200, 30)),
      SurveyStation(name: 'cave.2', position: SurveyPoint(160, 280, 10)),
    ],
    legs: const [],
  );

  CavePlace entrance(
    String title, {
    bool main = false,
    double? latitude = 45,
    double? longitude = 10,
  }) => CavePlace(
    uuid: Uuid.v7(),
    title: title,
    caveUuid: cave,
    latitude: latitude,
    longitude: longitude,
    altitude: 777,
    isEntrance: main ? 0 : 1,
    isMainEntrance: main ? 1 : 0,
  );

  CavePlaceModelStation mapping(
    CavePlace place, {
    String station = 'cave.1',
    (double, double, double)? splay,
  }) => CavePlaceModelStation(
    uuid: Uuid.v7(),
    cavePlaceUuid: place.uuid,
    caveUuid: cave,
    documentationFileUuid: model,
    station: station,
    splayEast: splay?.$1,
    splayNorth: splay?.$2,
    splayUp: splay?.$3,
    needsReview: 0,
  );

  EntrancePlacements of(
    List<CavePlace> places,
    List<CavePlaceModelStation> mappings, [
    List<CaveModelPlacementData> saved = const [],
    String fileSha256 = 'a file',
  ]) => EntrancePlacements.of(
    places: places,
    mappings: mappings,
    saved: saved,
    line: line,
    fileSha256: fileSha256,
  );

  CaveModelPlacementData savedFor(
    CavePlace place, {
    int at = 1,
    double turn = 0,
    int check = 0,
  }) => CaveModelPlacementData(
    documentationFileUuid: model,
    cavePlaceUuid: place.uuid,
    turnDegrees: turn,
    shiftEast: 0,
    shiftNorth: 0,
    shiftUp: 0,
    entranceCheck: check,
    updatedAt: at,
  );

  group('the order', () {
    final a = entrance('A');
    final b = entrance('B');
    final main = entrance('Main', main: true);
    final mapped = [
      for (final e in [a, b, main]) mapping(e),
    ];

    test('is the main entrance, then the others by title', () {
      final found = of([b, main, a], mapped);
      expect(found.entrances.map((e) => e.title), ['Main', 'A', 'B']);
      expect(found.entrances.map((e) => e.isMain), [true, false, false]);
      expect(found.chosen!.title, 'Main');
      expect(found.problem, isNull);
    });

    test('gives way to the entrance saved last', () {
      final found = of(
        [a, b, main],
        mapped,
        [savedFor(a, at: 5), savedFor(b, at: 9), savedFor(main, at: 7)],
      );
      expect(found.entrances.first.title, 'Main');
      expect(found.chosen!.title, 'B');
    });

    test('returns to the main one when the saved one cannot place', () {
      final found = of([a, main], [mapping(main)], [savedFor(a)]);
      expect(found.chosen!.title, 'Main');
    });
  });

  group('without one, the reason is', () {
    const problems = EntrancePlacementProblem.values;
    final mapped = entrance('Mapped');
    final cases = <EntrancePlacementProblem, EntrancePlacements>{
      problems[0]: of([entrance('Chamber').copyWith(isEntrance: 0)], const []),
      problems[1]: of([entrance('Lost', latitude: null)], const []),
      problems[2]: of([entrance('Unmapped')], const []),
      problems[3]: of([mapped], [mapping(mapped, station: 'cave.9')]),
    };
    test('named for each', () {
      expect(problems, [
        EntrancePlacementProblem.noEntrance,
        EntrancePlacementProblem.noCoordinates,
        EntrancePlacementProblem.notMapped,
        EntrancePlacementProblem.stationNotInFile,
      ]);
      for (final MapEntry(key: problem, value: found) in cases.entries) {
        expect(found.problem, problem);
        expect(found.entrances, isEmpty);
        expect(found.chosen, isNull);
      }
    });

    test('no entrance, for a mapped place that is none', () {
      final chamber = entrance('Chamber').copyWith(isEntrance: 0);
      expect(
        of([chamber], [mapping(chamber)]).problem,
        EntrancePlacementProblem.noEntrance,
      );
    });

    test('no coordinates, for half of them or some off the globe', () {
      for (final place in [
        entrance('Half', longitude: null),
        entrance('Off', latitude: 91),
        entrance('Off', longitude: -500),
      ]) {
        expect(
          of([place], [mapping(place)]).problem,
          EntrancePlacementProblem.noCoordinates,
        );
      }
    });

    test('of several, the one closest to a placed model', () {
      final lost = entrance('Lost', latitude: null);
      final unmapped = entrance('Unmapped');
      for (final places in [
        [lost, unmapped],
        [unmapped, lost],
      ]) {
        expect(
          of(places, [mapping(lost)]).problem,
          EntrancePlacementProblem.notMapped,
        );
      }
    });
  });

  group('the model stands', () {
    final place = entrance('Main', main: true);
    PlacementEntrance only(CavePlaceModelStation m) => of([place], [m]).chosen!;

    test('with the mapped station at the entrance, on the drawn ground', () {
      final placed = only(mapping(place)).placement(groundHeightM: 640);
      final at = placed.toWorld(const SurveyPoint(100, 200, 30));
      expect((at.longitude, at.latitude, at.altitudeM), (10, 45, 640));
      expect(placed.basis, CavePlacementBasis.approximate);
      expect(placed.turnDegrees, 0);
      expect(placed.horizontalScale, 1);
      // Twenty metres lower in the file, so on the hill too.
      expect(placed.toWorld(const SurveyPoint(160, 280, 10)).altitudeM, 620);
    });

    test('by the end of the wall shot when that is what is mapped', () {
      final found = only(mapping(place, splay: (1.5, -2, 0.5)));
      expect(found.filePoint, const SurveyPoint(101.5, 198, 30.5));
      final at = found
          .placement(groundHeightM: 640)
          .toWorld(const SurveyPoint(101.5, 198, 30.5));
      expect((at.longitude, at.latitude, at.altitudeM), (10, 45, 640));
    });

    test('without heights until the ground is drawn', () {
      final placed = only(mapping(place)).placement();
      expect(placed.altitudeM, isNull);
      expect(placed.latitude, 45);
    });

    test('moved along true east and north, and turned about the entrance', () {
      final placed = only(mapping(place)).placement(
        groundHeightM: 640,
        correction: const PlacementCorrection(
          turnDegrees: 90,
          shiftEast: 30,
          shiftNorth: -40,
          shiftUp: 2,
        ),
      );
      final perMetre = degreesPerMetreAt(45);
      final at = placed.toWorld(const SurveyPoint(100, 200, 30));
      expect((at.longitude - 10) / perMetre.east, closeTo(30, 1e-6));
      expect((at.latitude - 45) / perMetre.north, closeTo(-40, 1e-6));
      expect(at.altitudeM, 642);
      // What was 10 m north of it is 10 m east of it.
      final north = placed.toWorld(const SurveyPoint(100, 210, 30));
      expect(
        (north.longitude - at.longitude) / perMetre.east,
        closeTo(10, .01),
      );
      expect(north.latitude, closeTo(at.latitude, 1e-9));
    });

    test('by the saved correction when none is given', () {
      final found = of([place], [mapping(place)], [
        savedFor(place, turn: 12),
      ]).chosen!;
      expect(found.correction, const PlacementCorrection(turnDegrees: 12));
      expect(found.placement().turnDegrees, 12);
      expect(
        found.placement(correction: PlacementCorrection.none).turnDegrees,
        0,
      );
    });
  });

  group('the placement is to be checked', () {
    final place = entrance('Main', main: true);
    final mapped = mapping(place, splay: (1, 2, 3));
    final check = of([place], [mapped]).chosen!.entranceCheck;

    bool asks(CavePlace now, CavePlaceModelStation m, {double turn = 5}) => of(
      [now],
      [m],
      [savedFor(place, turn: turn, check: check)],
    ).chosen!.needsCheck;

    test('after the entrance or its station moved', () {
      final changed = {
        'latitude': (place.copyWith(latitude: const Value(45.0001)), mapped),
        'longitude': (place.copyWith(longitude: const Value(10.0001)), mapped),
        'station': (place, mapped.copyWith(station: 'cave.2')),
        'wall shot': (place, mapped.copyWith(splayUp: const Value(3.5))),
        'no wall shot': (
          place,
          mapped.copyWith(
            splayEast: const Value(null),
            splayNorth: const Value(null),
            splayUp: const Value(null),
          ),
        ),
      };
      for (final MapEntry(key: what, value: (now, m)) in changed.entries) {
        expect(asks(now, m), isTrue, reason: what);
      }
    });

    test('after the file of the model was replaced, and still stands', () {
      final found = of([place], [mapped], [
        savedFor(place, turn: 5, check: check),
      ], 'another file').chosen!;
      expect(found.needsCheck, isTrue);
      expect(found.placement().turnDegrees, 5);
    });

    test('not after anything else changed', () {
      expect(asks(place, mapped), isFalse);
      expect(
        asks(
          place.copyWith(
            title: 'Renamed',
            altitude: const Value(1),
            updatedAt: const Value(99),
          ),
          mapped.copyWith(uuid: Uuid.v7(), updatedAt: const Value(99)),
        ),
        isFalse,
      );
      // The last digits, as a server may round them.
      expect(
        asks(place.copyWith(latitude: const Value(45.000000001)), mapped),
        isFalse,
      );
    });

    test('nor when nothing was corrected', () {
      expect(asks(place, mapped.copyWith(station: 'cave.2'), turn: 0), isFalse);
    });
  });

  test('the check value is too short to work a position out of', () {
    for (var i = 0; i < 50; i++) {
      final place = entrance('E$i', latitude: 40 + i / 7);
      expect(
        of([place], [mapping(place)]).chosen!.entranceCheck,
        inInclusiveRange(0, 0xFFFF),
      );
    }
  });
}
