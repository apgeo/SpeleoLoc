import 'dart:convert';
import 'dart:typed_data';

/// Builds invented `.lox` files chunk by chunk, for what Therion would not
/// write into a fixture.
class LoxFile {
  final BytesBuilder _file = BytesBuilder();

  Uint8List get bytes => _file.toBytes();

  /// A chunk of [records], or one that claims [count] of them.
  void chunk(int type, List<LoxRecord> records, {int? count}) {
    final data = BytesBuilder();
    final body = BytesBuilder();
    for (final record in records) {
      body.add(record._write(data));
    }
    _file
      ..add(_words([type, body.length, count ?? records.length, data.length]))
      ..add(body.toBytes())
      ..add(data.toBytes());
  }

  /// Two stations and the leg between them.
  void smallCave({String first = '1', String second = '2'}) {
    chunk(1, [LoxRecord.survey(0, 'cave', parent: 0)]);
    chunk(2, [
      LoxRecord.station(0, first, x: 0),
      LoxRecord.station(1, second, x: 10),
    ]);
    chunk(3, [LoxRecord.shot(0, 1)]);
  }
}

class LoxRecord {
  LoxRecord._(this._write);

  final Uint8List Function(BytesBuilder data) _write;

  static LoxRecord survey(int id, String name, {required int parent}) =>
      LoxRecord._(
        (data) => _join([
          _words([id]),
          _text(data, name),
          _words([parent, 0, 0]),
        ]),
      );

  static LoxRecord station(
    int id,
    String? name, {
    int survey = 0,
    int flags = 0,
    double x = 0,
    double y = 0,
    double z = 0,
  }) => LoxRecord._(
    (data) => _join([
      _words([id, survey]),
      if (name == null) _words([0, 0]) else _text(data, name),
      _words([0, 0, flags]),
      _doubles([x, y, z]),
    ]),
  );

  static LoxRecord shot(int from, int to, {int flags = 0}) => LoxRecord._(
    (data) => _join([
      _words([from, to]),
      _doubles(List.filled(8, 0)),
      _words([flags, 0, 0]),
      _doubles([60]),
    ]),
  );

  static LoxRecord scrap(List<double> points, List<int> triangles) =>
      LoxRecord._((data) {
        final pointsAt = data.length;
        data.add(_doubles(points));
        final trianglesAt = data.length;
        data.add(_words(triangles));
        return _words([
          0,
          0,
          points.length ~/ 3,
          pointsAt,
          points.length * 8,
          triangles.length ~/ 3,
          trianglesAt,
          triangles.length * 4,
        ]);
      });

  static LoxRecord raw(List<int> words) => LoxRecord._((_) => _words(words));

  static Uint8List _text(BytesBuilder data, String text) {
    final bytes = utf8.encode(text);
    final at = data.length;
    data
      ..add(bytes)
      ..addByte(0);
    return _words([at, bytes.length + 1]);
  }
}

Uint8List _words(List<int> values) =>
    Uint8List.sublistView(Uint32List.fromList(values));

Uint8List _doubles(List<double> values) =>
    Uint8List.sublistView(Float64List.fromList(values));

Uint8List _join(List<Uint8List> parts) =>
    Uint8List.fromList([for (final part in parts) ...part]);
