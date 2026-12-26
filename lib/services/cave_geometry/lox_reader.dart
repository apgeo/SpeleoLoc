import 'dart:convert';
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/packed_survey_line.dart';
import 'package:speleoloc/services/cave_geometry/survey_byte_reader.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';
import 'package:speleoloc/services/cave_geometry/survey_name_budget.dart';

/// Reads Therion's `.lox` model.
///
/// The file is a row of chunks. Each opens with four 32-bit words: its type,
/// the bytes its records take, their number, and the bytes of the data area
/// behind them, where the records point for names, vertices and triangles.
/// Nothing states the length of the whole file, so one cut exactly between
/// two chunks reads as a cave without what followed.
SurveyGeometry readLox(Uint8List bytes) => _LoxReader(bytes)._read();

class _LoxReader {
  _LoxReader(Uint8List bytes) : _file = SurveyByteReader(bytes);

  final SurveyByteReader _file;
  final SurveyNameBudget _names = SurveyNameBudget();

  final Set<int> _surveyIds = {};

  /// The path of each survey in the viewer's tree.
  final Map<int, String> _surveyPaths = {};
  int? _lastSurveyId;
  String _lastSurveyPath = '';

  final PackedSurveyStations _stations = PackedSurveyStations();
  final Map<int, int> _stationIndex = {};
  final PackedSurveyLegs _legs = PackedSurveyLegs();

  /// Legs and walls are read last, straight to where they stay: a leg needs
  /// its stations, and the walls are sized before they are filled. Held
  /// twice, those of a big cave would not fit a phone's memory.
  final List<void Function()> _readShots = [];
  final List<_ScrapChunk> _scraps = [];

  Float64List _positions = Float64List(0);
  int _vertexCount = 0;
  Uint32List _corners = Uint32List(0);
  int _cornerCount = 0;

  SurveyGeometry _read() {
    while (_file.remaining > 0) {
      _readChunk();
    }
    for (final read in _readShots) {
      read();
    }
    _readScraps();
    if (_legs.isEmpty) {
      throw const SurveyGeometryException(
        SurveyGeometryFailure.empty,
        'the file holds no legs',
      );
    }
    return SurveyGeometry(
      centreline: SurveyCentreline(stations: _stations, legs: _legs),
      walls: SurveyWalls(
        positions: _positions,
        triangles: Uint32List.sublistView(_corners, 0, _cornerCount),
      ),
    );
  }

  void _readChunk() {
    final type = _file.u32();
    final recordBytes = _file.u32();
    final count = _file.u32();
    final dataBytes = _file.u32();
    final records = _file.bytes(recordBytes);
    final data = _ChunkData(_file.bytes(dataBytes));
    switch (type) {
      case 1:
        _readRecords(records, count, 24, (r) => _readSurvey(r, data));
      case 2:
        _readRecords(records, count, 52, (r) => _readStation(r, data));
      case 3:
        _readShots.add(() => _readRecords(records, count, 92, _readShot));
      case 4:
        _scraps.add((records: records, count: count, data: data));
      default:
      // The surface grid (5), its picture (6), or something a newer Therion
      // adds: none of it is the cave.
    }
  }

  void _readRecords(
    Uint8List records,
    int count,
    int size,
    void Function(SurveyByteReader record) read,
  ) {
    // Exactly, not at least: a count that is too low would lose the rest of
    // the cave without a word.
    if (count * size != records.length) {
      throw SurveyGeometryException.damaged(
        '$count records of $size bytes in ${records.length}',
      );
    }
    final reader = SurveyByteReader(records);
    for (var i = 0; i < count; i++) {
      read(reader);
    }
  }

  void _readSurvey(SurveyByteReader record, _ChunkData data) {
    final id = record.u32();
    final name = data.text(record) ?? '';
    final parent = record.u32();
    data.text(record); // the title
    if (!_surveyIds.add(id)) {
      throw const SurveyGeometryException.damaged('two surveys with one id');
    }
    final parentPath = _pathOf(parent);
    // The survey a file hangs from is its own parent. The viewer leaves it
    // out of its tree, and so out of every station's name.
    if (parent == id) return;
    _names.spend(parentPath.length + name.length);
    _surveyPaths[id] = _joinedName(parentPath, name);
  }

  /// The path of survey [id], empty for one the viewer's tree does not hold.
  ///
  /// The last answer is kept because the viewer keeps it: a survey read
  /// between two records of one parent does not change where the second goes.
  String _pathOf(int id) {
    if (id != _lastSurveyId) {
      _lastSurveyId = id;
      _lastSurveyPath = _surveyPaths[id] ?? '';
    }
    return _lastSurveyPath;
  }

  void _readStation(SurveyByteReader record, _ChunkData data) {
    final id = record.u32();
    final path = _pathOf(record.u32());
    // The viewer's own spelling for a station the file gives no name.
    final name = data.text(record) ?? '[$id]';
    data.text(record); // the comment
    final flags = record.u32();
    final position = record.point();
    if (_stationIndex.containsKey(id)) {
      throw const SurveyGeometryException.damaged('two stations with one id');
    }
    _names.spend(path.length + name.length);
    _stationIndex[id] = _stations.length;
    _stations.add(
      SurveyStation(
        name: _joinedName(path, name),
        position: position,
        isSurface: flags & 1 != 0,
        isEntrance: flags & 2 != 0,
        // Therion's two marks for a point that is no station.
        isAnonymous: name == '-' || name == '.',
      ),
    );
  }

  void _readShot(SurveyByteReader record) {
    final from = record.u32();
    final to = record.u32();
    record.skip(8 * 8); // passage dimensions at both ends
    final flags = record.u32();
    record.skip(4 + 4 + 8); // section type, survey, threshold
    _legs.add(_leg(_stationIndex[from], _stationIndex[to], flags));
  }

  SurveyLeg _leg(int? from, int? to, int flags) {
    if (from == null || to == null) {
      throw const SurveyGeometryException.damaged('a leg to no station');
    }
    final a = _stations[from];
    final b = _stations[to];
    return SurveyLeg(
      from: a.position,
      to: b.position,
      isSurface: flags & 1 != 0,
      isDuplicate: flags & 2 != 0,
      // Some files leave the flag off every wall shot; the point it ends at
      // says so all the same.
      isSplay: flags & 16 != 0 || a.isAnonymous || b.isAnonymous,
    );
  }

  void _readScraps() {
    var points = 0, triangles = 0;
    for (final (:records, :count, :data) in _scraps) {
      var bytes = 0;
      _readRecords(records, count, 32, (record) {
        record.skip(4 + 4); // id, survey
        final pointCount = record.u32();
        record.skip(4 + 4); // where they are
        final triangleCount = record.u32();
        record.skip(4 + 4);
        points += pointCount;
        triangles += triangleCount;
        bytes += pointCount * _pointBytes + triangleCount * _triangleBytes;
      });
      // Before anything is made of a size the file only states.
      if (bytes > data.length) {
        throw SurveyGeometryException.damaged(
          '$bytes bytes of wall in a ${data.length} byte data area',
        );
      }
    }
    _positions = Float64List(points * 3);
    _corners = Uint32List(triangles * 3);
    for (final (:records, :count, :data) in _scraps) {
      _readRecords(records, count, 32, (record) => _readScrap(record, data));
    }
  }

  static const _pointBytes = 3 * 8;
  static const _triangleBytes = 3 * 4;

  void _readScrap(SurveyByteReader record, _ChunkData data) {
    record.skip(4 + 4); // id, survey
    final pointCount = record.u32();
    final points = data.block(record, pointCount * _pointBytes);
    final triangleCount = record.u32();
    final corners = data.block(record, triangleCount * _triangleBytes);

    final start = _vertexCount * 3;
    for (var i = 0; i < pointCount * 3; i++) {
      _positions[start + i] = points.coordinate();
    }

    int? lastA, lastB, lastC;
    for (var i = 0; i < triangleCount; i++) {
      var a = corners.u32();
      final b = corners.u32();
      var c = corners.u32();
      if (a >= pointCount || b >= pointCount || c >= pointCount) {
        throw const SurveyGeometryException.damaged('a wall corner too many');
      }
      // Therion writes some triangles without an area.
      if (a == b || b == c || c == a) continue;
      // Therion winds neighbours either way. Two that run along a shared
      // edge in the same direction face opposite sides, and their shading
      // would cancel out.
      if (lastA != null) {
        bool runsAlong(int from, int to) =>
            (from == lastA && to == lastB) ||
            (from == lastB && to == lastC) ||
            (from == lastC && to == lastA);
        if (runsAlong(a, b) || runsAlong(b, c) || runsAlong(c, a)) {
          (a, c) = (c, a);
        }
      }
      (lastA, lastB, lastC) = (a, b, c);
      _corners[_cornerCount++] = _vertexCount + a;
      _corners[_cornerCount++] = _vertexCount + b;
      _corners[_cornerCount++] = _vertexCount + c;
    }
    _vertexCount += pointCount;
  }

  static String _joinedName(String path, String name) =>
      path.isEmpty ? name : '$path.$name';
}

typedef _ScrapChunk = ({Uint8List records, int count, _ChunkData data});

/// A chunk's data area, which its records point into.
class _ChunkData {
  _ChunkData(this._bytes);

  final Uint8List _bytes;
  int _handedOut = 0;

  int get length => _bytes.length;

  /// The text [record] points to, or null when it points to none.
  String? text(SurveyByteReader record) {
    final block = _pointedTo(record);
    if (block.isEmpty) return null;
    // The size counts a closing zero byte.
    return utf8.decode(
      Uint8List.sublistView(block, 0, block.length - 1),
      allowMalformed: true,
    );
  }

  /// The block [record] points to, which must be [length] bytes long.
  SurveyByteReader block(SurveyByteReader record, int length) {
    final block = _pointedTo(record);
    if (block.length != length) {
      throw SurveyGeometryException.damaged(
        '${block.length} bytes of wall where $length belong',
      );
    }
    return SurveyByteReader(block);
  }

  Uint8List _pointedTo(SurveyByteReader record) {
    final position = record.u32();
    final size = record.u32();
    if (size == 0) return Uint8List(0);
    // Therion gives every record a stretch of its own, so together they
    // cannot take more than there is. Without this, a small file could point
    // a million records at the same large block.
    _handedOut += size;
    if (position + size > _bytes.length || _handedOut > _bytes.length) {
      throw SurveyGeometryException.damaged(
        '$size bytes wanted at $position of a ${_bytes.length} byte data area',
      );
    }
    return Uint8List.sublistView(_bytes, position, position + size);
  }
}
