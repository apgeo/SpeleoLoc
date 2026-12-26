import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/packed_survey_line.dart';
import 'package:speleoloc/services/cave_geometry/survey_byte_reader.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';
import 'package:speleoloc/services/cave_geometry/survey_name_budget.dart';

/// Reads Survex's `.3d`, version 8, the one today's Survex and Therion write.
/// It holds no walls, only legs, stations and passage dimensions.
SurveyGeometry readSurvex3d(Uint8List bytes) => _Survex3dReader(bytes)._read();

class _Survex3dReader {
  _Survex3dReader(Uint8List bytes) : _file = SurveyByteReader(bytes);

  static const _magic = 'Survex 3D Image File';
  static final _otherVersion = RegExp(r'^(v[2-79]|v\d\d+|[Bb]?v0\.01)$');

  final SurveyByteReader _file;
  final SurveyNameBudget _names = SurveyNameBudget();
  final _Label _label = _Label();
  final PackedSurveyStations _stations = PackedSurveyStations();
  final PackedSurveyLegs _legs = PackedSurveyLegs();

  SurveyGeometry _read() {
    _readHeader();
    _readItems();
    // The end mark is one zero byte, which damage can put anywhere.
    if (_file.remaining > 0) {
      throw SurveyGeometryException.damaged(
        '${_file.remaining} bytes behind the end mark',
      );
    }
    if (_legs.isEmpty) {
      throw const SurveyGeometryException(
        SurveyGeometryFailure.empty,
        'the file holds no legs',
      );
    }
    return SurveyGeometry(
      centreline: SurveyCentreline(stations: _stations, legs: _legs),
      walls: SurveyWalls(positions: Float64List(0), triangles: Uint32List(0)),
    );
  }

  void _readHeader() {
    if (String.fromCharCodes(_file.line()) != _magic) {
      throw const SurveyGeometryException.damaged('not a Survex 3D file');
    }
    final version = String.fromCharCodes(_file.line());
    if (version != 'v8') {
      if (_otherVersion.hasMatch(version)) {
        throw SurveyGeometryException(
          SurveyGeometryFailure.unsupported,
          'Survex 3D format $version',
        );
      }
      throw const SurveyGeometryException.damaged('no format version');
    }
    _file.line(); // title, coordinate system, separator
    _file.line(); // date
    if (_file.u8() & 0x80 != 0) {
      // Its passages are unrolled onto one plane, so it has no place on a map.
      throw const SurveyGeometryException(
        SurveyGeometryFailure.unsupported,
        'an extended elevation',
      );
    }
  }

  void _readItems() {
    SurveyPoint? at;
    var style = -1;
    while (true) {
      final item = _file.u8();
      switch (item) {
        case 0x00 when style == 0:
          return;
        case <= 0x04:
          style = item;
        case 0x0f:
          at = _point();
        case 0x10: // no date
          break;
        case 0x11: // a date, then two forms of a range of dates
          _file.skip(2);
        case 0x12:
          _file.skip(3);
        case 0x13:
          _file.skip(4);
        case 0x1f: // misclosure
          _file.skip(5 * 4);
        case 0x30 || 0x31: // passage dimensions in two and in four bytes each
          _label.update(_file);
          _file.skip(4 * 2);
        case 0x32 || 0x33:
          _label.update(_file);
          _file.skip(4 * 4);
        case >= 0x40 && < 0x80:
          if (item & 0x20 == 0) _label.update(_file);
          final from = at;
          if (from == null) {
            throw const SurveyGeometryException.damaged('a leg from nowhere');
          }
          final to = at = _point();
          _legs.add(
            SurveyLeg(
              from: from,
              to: to,
              isSurface: item & 0x01 != 0,
              isDuplicate: item & 0x02 != 0,
              isSplay: item & 0x04 != 0,
            ),
          );
        case >= 0x80:
          _label.update(_file);
          _addStation(item & 0x7f);
        default:
          throw SurveyGeometryException.damaged(
            'unknown item $item at byte ${_file.offset - 1}',
          );
      }
    }
  }

  void _addStation(int flags) {
    _names.spend(_label.length);
    final name = _label.toString();
    _stations.add(
      SurveyStation(
        name: name,
        position: _point(),
        // The rest of the bits: exported, fixed, on the wall.
        isSurface: flags & 0x03 == 0x01,
        isEntrance: flags & 0x04 != 0,
        isAnonymous: flags & 0x20 != 0 || name.isEmpty,
      ),
    );
  }

  /// Whole centimetres in the file.
  SurveyPoint _point() =>
      SurveyPoint(_file.i32() / 100, _file.i32() / 100, _file.i32() / 100);
}

/// The current name. Each item says how many bytes to drop from its end and
/// which to add.
class _Label {
  Uint8List _bytes = Uint8List(256);
  int length = 0;

  void update(SurveyByteReader file) {
    final packed = file.u8();
    var drop = packed >> 4;
    var add = packed & 0x0f;
    if (packed == 0) {
      drop = _count(file);
      add = _count(file);
    }
    if (drop > length) {
      throw const SurveyGeometryException.damaged('a name cut below nothing');
    }
    length -= drop;
    final added = file.bytes(add);
    if (length + add > _bytes.length) {
      _bytes = Uint8List(math.max(_bytes.length * 2, length + add))
        ..setRange(0, length, _bytes);
    }
    _bytes.setRange(length, length + add, added);
    length += add;
  }

  static int _count(SurveyByteReader file) {
    final short = file.u8();
    return short == 0xff ? file.u32() : short;
  }

  /// One character per byte, whatever the encoding: the viewer reads these
  /// names so, and the mappings hold what it reports.
  @override
  String toString() => String.fromCharCodes(_bytes, 0, length);
}
