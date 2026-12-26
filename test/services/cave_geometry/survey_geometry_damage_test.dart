import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_reader.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';

/// Damaged files end in a [SurveyGeometryException] and nothing else: no
/// other error, no endless loop, and no part of a cave from a file cut short.
/// The files are the invented surveys of test_data/cave_models.
void main() {
  /// A read that hangs is killed with its isolate rather than hanging the
  /// tests, and fails as a timeout.
  Future<T> bounded<T>(T Function() run) =>
      Isolate.run(run).timeout(const Duration(seconds: 60));

  for (final name in [
    'test_cave.lox',
    'test_surface.lox',
    'test_cave.3d',
    'test_surface.3d',
  ]) {
    test('$name cut anywhere is refused', () async {
      final read = await bounded(() => _lengthsRead(name));
      if (name.endsWith('.3d')) {
        expect(read, isEmpty);
        return;
      }
      // Nothing in a .lox says how much should follow, so only a cut exactly
      // between two chunks behind the legs goes unnoticed.
      final ends = _chunkEnds(name);
      expect(read, ends.sublist(2, ends.length - 1));
    });

    test('$name with any byte changed is read or refused', () async {
      final outcome = await bounded(() => _changedBytes(name));
      expect(outcome.refused, greaterThan(0));
      expect(outcome.slowest, lessThan(const Duration(seconds: 2)));
    });

    test('$name damaged in many places is read or refused', () async {
      final outcome = await bounded(() => _damagedAtRandom(name));
      expect(outcome.refused, greaterThan(1000));
      expect(outcome.slowest, lessThan(const Duration(seconds: 2)));
    });
  }

  test('noise behind a genuine start is refused', () async {
    final refused = await bounded(() {
      final random = Random(7);
      var refused = 0;
      for (var i = 0; i < 2000; i++) {
        final noise = Uint8List.fromList([
          for (var n = 0; n < 400; n++) random.nextInt(256),
        ]);
        final survex = Uint8List.fromList([
          ...'Survex 3D Image File\nv8\n\n\n'.codeUnits,
          0,
          ...noise,
        ]);
        if (!_reads(noise, SurveyModelFormat.lox)) refused++;
        if (!_reads(survex, SurveyModelFormat.survex3d)) refused++;
      }
      return refused;
    });
    expect(refused, 4000);
  });
}

typedef _Outcome = ({int refused, Duration slowest});

Uint8List _fixture(String name) =>
    File('test_data/cave_models/$name').readAsBytesSync();

SurveyModelFormat _format(String name) => SurveyModelFormat.fromFileName(name)!;

/// Whether [bytes] read as a cave. Anything thrown but the typed failure
/// passes through and fails the test.
bool _reads(Uint8List bytes, SurveyModelFormat format) {
  try {
    readSurveyGeometry(bytes, format);
    return true;
  } on SurveyGeometryException {
    return false;
  }
}

List<int> _lengthsRead(String name) {
  final whole = _fixture(name);
  return [
    for (var length = 0; length < whole.length; length++)
      if (_reads(Uint8List.sublistView(whole, 0, length), _format(name)))
        length,
  ];
}

List<int> _chunkEnds(String name) {
  final words = ByteData.sublistView(_fixture(name));
  final ends = <int>[];
  var at = 0;
  while (at < words.lengthInBytes) {
    at +=
        16 +
        words.getUint32(at + 4, Endian.little) +
        words.getUint32(at + 12, Endian.little);
    ends.add(at);
  }
  return ends;
}

_Outcome _tryAll(Iterable<Uint8List> files, SurveyModelFormat format) {
  var refused = 0;
  var slowest = Duration.zero;
  for (final file in files) {
    final watch = Stopwatch()..start();
    if (!_reads(file, format)) refused++;
    if (watch.elapsed > slowest) slowest = watch.elapsed;
  }
  return (refused: refused, slowest: slowest);
}

_Outcome _changedBytes(String name) {
  final whole = _fixture(name);
  return _tryAll([
    for (var at = 0; at < whole.length; at++)
      for (final change in [0x01, 0x80, 0xff, whole[at]])
        Uint8List.fromList(whole)..[at] ^= change,
  ], _format(name));
}

_Outcome _damagedAtRandom(String name) {
  final whole = _fixture(name);
  final random = Random(1);
  Uint8List damaged() {
    final copy = Uint8List.fromList(whole);
    for (var n = random.nextInt(8) + 1; n > 0; n--) {
      final at = random.nextInt(copy.length);
      // Runs of one value too: they make large counts and long names.
      final run = min(random.nextInt(6) + 1, copy.length - at);
      copy.fillRange(at, at + run, [0, 0xff, random.nextInt(256)][n % 3]);
    }
    return copy;
  }

  return _tryAll([for (var i = 0; i < 5000; i++) damaged()], _format(name));
}
