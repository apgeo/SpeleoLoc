import 'dart:convert';
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/packed_survey_line.dart';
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

  static const int _headBytes = 5 * 4;
  static const int _stationBytes = 2 * 4 + 3 * 8; // and its name
  static const int _legBytes = 4 + 6 * 8;

  /// [wallTriangles] is how many triangles the survey file's walls have.
  Uint8List encode(SurveyCentreline line, {required int wallTriangles}) {
    // Sized first and filled in place: a list of pieces, one or more a leg,
    // takes many times what they add up to.
    var size =
        _headBytes +
        line.stations.length * _stationBytes +
        line.legs.length * _legBytes;
    for (final station in line.stations) {
      size += utf8.encode(station.name).length;
    }
    final bytes = Uint8List(size);
    final data = ByteData.sublistView(bytes);
    var at = 0;
    void word(int value) {
      data.setUint32(at, value, Endian.little);
      at += 4;
    }

    void number(double value) {
      data.setFloat64(at, value, Endian.little);
      at += 8;
    }

    void point(SurveyPoint point) {
      number(point.x);
      number(point.y);
      number(point.z);
    }

    word(_magic);
    word(_version);
    word(wallTriangles);
    word(line.stations.length);
    word(line.legs.length);
    for (final station in line.stations) {
      final name = utf8.encode(station.name);
      word(
        (station.isEntrance ? _entrance : 0) |
            (station.isSurface ? _surface : 0) |
            (station.isAnonymous ? _anonymous : 0),
      );
      word(name.length);
      bytes.setAll(at, name);
      at += name.length;
      point(station.position);
    }
    for (final leg in line.legs) {
      word(
        (leg.isSurface ? _surface : 0) |
            (leg.isDuplicate ? _duplicate : 0) |
            (leg.isSplay ? _splay : 0),
      );
      point(leg.from);
      point(leg.to);
    }
    return bytes;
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
    final stations = PackedSurveyStations();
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
    final legs = PackedSurveyLegs();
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
