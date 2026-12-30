import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';

/// Reads little-endian values one after another and refuses to read past the
/// end, so no count a file states is believed before the bytes are there.
class SurveyByteReader {
  SurveyByteReader(this._bytes) : _data = ByteData.sublistView(_bytes);

  final Uint8List _bytes;
  final ByteData _data;
  int _at = 0;

  /// No point on Earth is this far from a grid's zero, in metres; a larger
  /// number is a damaged one.
  static const double _farthest = 1e8;

  int get offset => _at;
  int get remaining => _bytes.length - _at;

  int u8() => _bytes[_advance(1)];

  int i32() => _data.getInt32(_advance(4), Endian.little);

  int u32() => _data.getUint32(_advance(4), Endian.little);

  double coordinate() {
    final value = _data.getFloat64(_advance(8), Endian.little);
    if (!value.isFinite || value.abs() > _farthest) {
      throw SurveyGeometryException.damaged(
        'no coordinate at byte ${_at - 8} of ${_bytes.length}',
      );
    }
    return value;
  }

  SurveyPoint point() => SurveyPoint(coordinate(), coordinate(), coordinate());

  void skip(int count) => _advance(count);

  /// The next [count] bytes, as a view.
  Uint8List bytes(int count) {
    final start = _advance(count);
    return Uint8List.sublistView(_bytes, start, start + count);
  }

  /// The bytes up to the next line feed, which is consumed too.
  Uint8List line() {
    final end = _bytes.indexOf(0x0a, _at);
    if (end < 0) {
      throw SurveyGeometryException.damaged('a line from byte $_at never ends');
    }
    final line = bytes(end - _at);
    skip(1);
    return line;
  }

  int _advance(int count) {
    if (count > remaining) {
      throw SurveyGeometryException.damaged(
        '$count bytes wanted at byte $_at of ${_bytes.length}',
      );
    }
    final start = _at;
    _at += count;
    return start;
  }
}
