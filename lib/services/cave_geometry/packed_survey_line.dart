import 'dart:collection';
import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// The legs of a survey file, kept as plain numbers.
///
/// A long cave has hundreds of thousands of them, most of them shots at the
/// wall, and as objects with two points each they take several times the
/// memory of the file. Whoever asks for a leg is given an object made for
/// the occasion.
class PackedSurveyLegs extends _PackedList<SurveyLeg> {
  PackedSurveyLegs() : super(pointsPerRow: 2);

  static const _surface = 1;
  static const _duplicate = 2;
  static const _splay = 4;

  @override
  void add(SurveyLeg element) => _addRow(
    (element.isSurface ? _surface : 0) |
        (element.isDuplicate ? _duplicate : 0) |
        (element.isSplay ? _splay : 0),
    element.from,
    element.to,
  );

  @override
  SurveyLeg operator [](int index) {
    final marks = _marksOf(index);
    return SurveyLeg(
      from: _pointOf(index, 0),
      to: _pointOf(index, 1),
      isSurface: marks & _surface != 0,
      isDuplicate: marks & _duplicate != 0,
      isSplay: marks & _splay != 0,
    );
  }
}

/// The stations of a survey file, kept as [PackedSurveyLegs] keeps legs. The
/// far end of a wall shot is one too, and mostly has no name.
class PackedSurveyStations extends _PackedList<SurveyStation> {
  PackedSurveyStations() : super(pointsPerRow: 1);

  static const _entrance = 1;
  static const _surface = 2;
  static const _anonymous = 4;

  final List<String> _names = [];

  @override
  void add(SurveyStation element) {
    _names.add(element.name);
    _addRow(
      (element.isEntrance ? _entrance : 0) |
          (element.isSurface ? _surface : 0) |
          (element.isAnonymous ? _anonymous : 0),
      element.position,
    );
  }

  @override
  SurveyStation operator [](int index) {
    final marks = _marksOf(index);
    return SurveyStation(
      name: _names[index],
      position: _pointOf(index, 0),
      isEntrance: marks & _entrance != 0,
      isSurface: marks & _surface != 0,
      isAnonymous: marks & _anonymous != 0,
    );
  }
}

/// A list that only grows, of rows of points and one byte of marks each.
abstract class _PackedList<T> extends ListBase<T> {
  _PackedList({required int pointsPerRow}) : _numbers = pointsPerRow * 3;

  /// In blocks, so that growing never holds an old and a new copy at once.
  static const _rowsPerBlock = 4096;

  final int _numbers;
  final List<Float64List> _coordinates = [];
  final List<Uint8List> _marks = [];
  int _length = 0;

  void _addRow(int marks, SurveyPoint first, [SurveyPoint? second]) {
    final row = _length % _rowsPerBlock;
    if (row == 0) {
      _coordinates.add(Float64List(_rowsPerBlock * _numbers));
      _marks.add(Uint8List(_rowsPerBlock));
    }
    _marks.last[row] = marks;
    final block = _coordinates.last;
    var at = row * _numbers;
    block[at++] = first.x;
    block[at++] = first.y;
    block[at++] = first.z;
    if (second != null) {
      block[at++] = second.x;
      block[at++] = second.y;
      block[at++] = second.z;
    }
    _length++;
  }

  int _marksOf(int index) {
    RangeError.checkValidIndex(index, this, null, _length);
    return _marks[index ~/ _rowsPerBlock][index % _rowsPerBlock];
  }

  SurveyPoint _pointOf(int index, int which) {
    final block = _coordinates[index ~/ _rowsPerBlock];
    final at = index % _rowsPerBlock * _numbers + which * 3;
    return SurveyPoint(block[at], block[at + 1], block[at + 2]);
  }

  @override
  int get length => _length;

  @override
  set length(int length) => throw UnsupportedError('a survey only grows');

  @override
  void operator []=(int index, T value) =>
      throw UnsupportedError('a survey only grows');
}
