import 'dart:convert';
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/survey_byte_reader.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';

/// Reads and writes the file the cache keeps a survey line in.
///
/// [_version] goes up whenever this layout, or anything the readers or the
/// wall writer make of a survey file, changes: an entry of another version
/// is made again from the survey file.
class SurveyCentrelineCodec {
  const SurveyCentrelineCodec();

  static const int _magic = 0x434c4c53; // SLLC
  static const int _version = 1;

  static const int _entrance = 1;
  static const int _surface = 2;
  static const int _anonymous = 4;
  static const int _duplicate = 8;
  static const int _splay = 16;

  /// [wallTriangles] is how many triangles the survey file's walls have.
  Uint8List encode(SurveyCentreline line, {required int wallTriangles}) {
    final out = BytesBuilder(copy: false);
    void words(List<int> values) =>
        out.add(Uint8List.sublistView(Uint32List.fromList(values)));
    void points(List<SurveyPoint> points) => out.add(
      Uint8List.sublistView(
        Float64List.fromList([
          for (final point in points) ...[point.x, point.y, point.z],
        ]),
      ),
    );

    words([
      _magic,
      _version,
      wallTriangles,
      line.stations.length,
      line.legs.length,
    ]);
    for (final station in line.stations) {
      final name = utf8.encode(station.name);
      words([
        (station.isEntrance ? _entrance : 0) |
            (station.isSurface ? _surface : 0) |
            (station.isAnonymous ? _anonymous : 0),
        name.length,
      ]);
      out.add(name);
      points([station.position]);
    }
    for (final leg in line.legs) {
      words([
        (leg.isSurface ? _surface : 0) |
            (leg.isDuplicate ? _duplicate : 0) |
            (leg.isSplay ? _splay : 0),
      ]);
      points([leg.from, leg.to]);
    }
    return out.takeBytes();
  }

  /// Throws a [SurveyGeometryException] for content [encode] did not write.
  ({SurveyCentreline line, int wallTriangles}) decode(Uint8List bytes) {
    final file = SurveyByteReader(bytes);
    if (file.u32() != _magic || file.u32() != _version) {
      throw const SurveyGeometryException.damaged('another kind of file');
    }
    final wallTriangles = file.u32();
    final stationCount = file.u32();
    final legCount = file.u32();
    final stations = <SurveyStation>[];
    for (var i = 0; i < stationCount; i++) {
      final flags = file.u32();
      stations.add(
        SurveyStation(
          name: utf8.decode(file.bytes(file.u32()), allowMalformed: true),
          position: file.point(),
          isEntrance: flags & _entrance != 0,
          isSurface: flags & _surface != 0,
          isAnonymous: flags & _anonymous != 0,
        ),
      );
    }
    final legs = <SurveyLeg>[];
    for (var i = 0; i < legCount; i++) {
      final flags = file.u32();
      legs.add(
        SurveyLeg(
          from: file.point(),
          to: file.point(),
          isSurface: flags & _surface != 0,
          isDuplicate: flags & _duplicate != 0,
          isSplay: flags & _splay != 0,
        ),
      );
    }
    if (file.remaining > 0 || legs.isEmpty) {
      throw const SurveyGeometryException.damaged('not a whole survey line');
    }
    return (
      line: SurveyCentreline(stations: stations, legs: legs),
      wallTriangles: wallTriangles,
    );
  }
}
