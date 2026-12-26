import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/packed_survey_line.dart';
import 'package:speleoloc/services/cave_geometry/survey_centreline_codec.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// Packed legs and stations give back what was put in, before and after the
/// cache has written them out. More of them than one block holds; all
/// invented.
void main() {
  const count = 10000;
  SurveyPoint point(int i) => SurveyPoint(i / 7, i / 3 + 4e6, -i / 100);
  final legs = [
    for (var i = 0; i < count; i++)
      SurveyLeg(
        from: point(i),
        to: point(i + 1),
        isSurface: i % 2 == 0,
        isDuplicate: i % 3 == 0,
        isSplay: i % 5 == 0,
      ),
  ];
  final stations = [
    for (var i = 0; i < count; i++)
      SurveyStation(
        name: i % 7 == 0 ? '' : 'peșteră.$i',
        position: point(i),
        isEntrance: i % 2 == 0,
        isSurface: i % 3 == 0,
        isAnonymous: i % 7 == 0,
      ),
  ];

  List<Object> leg(SurveyLeg l) => [
    l.from,
    l.to,
    l.isSurface,
    l.isDuplicate,
    l.isSplay,
  ];
  List<Object> station(SurveyStation s) => [
    s.name,
    s.position,
    s.isEntrance,
    s.isSurface,
    s.isAnonymous,
  ];

  test('what is put in comes out', () {
    final packedLegs = PackedSurveyLegs();
    legs.forEach(packedLegs.add);
    final packedStations = PackedSurveyStations();
    stations.forEach(packedStations.add);

    expect(packedLegs.map(leg), legs.map(leg));
    expect(packedStations.map(station), stations.map(station));
    expect(() => packedLegs[count], throwsRangeError);
    expect(() => packedLegs[-1], throwsRangeError);
  });

  test('and is the same after the cache has kept it', () {
    const codec = SurveyCentrelineCodec();
    final line = SurveyCentreline(stations: stations, legs: legs);
    final (line: read, :wallTriangles) = codec.decode(
      codec.encode(line, wallTriangles: 12),
    );
    expect(wallTriangles, 12);
    expect(read.legs.map(leg), legs.map(leg));
    expect(read.stations.map(station), stations.map(station));
    expect(read.origin, line.origin);
    expect(read.stationNamed('peșteră.9999')!.position, point(9999));
    expect(read.stationNamed(''), isNull);
  });
}
