import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/fake_server_ground.dart';

/// Ground tiles that somebody else made, whole and damaged ones.
void main() {
  const id = GroundTileId(13, 426 * 16 + 3, 384 * 16 + 5);
  final whole = inventedMesh(id, inventedHills);

  Matcher refused() => throwsFormatException;

  /// Where the number of triangles is.
  int trianglesAt(Uint8List file) =>
      92 + 6 * ByteData.sublistView(file).getUint32(88, Endian.little);

  /// Where the extensions begin.
  int extensionsAt(Uint8List file) {
    final data = ByteData.sublistView(file);
    var at = trianglesAt(file);
    at += 4 + 6 * data.getUint32(at, Endian.little);
    for (var edge = 0; edge < 4; edge++) {
      at += 4 + 2 * data.getUint32(at, Endian.little);
    }
    return at;
  }

  test('reads what the writer wrote', () {
    final mesh = QuantizedMesh.read(whole);
    expect(mesh.vertexCount, greaterThan(100));
    expect(mesh.lowest, lessThan(mesh.highest));
    expect(mesh.across.reduce(math.max), QuantizedMesh.full);
    expect(mesh.corners.length % 3, 0);
    expect(gzip.decode(mesh.toGround(id)), whole);
  });

  test('keeps the normals and no other extension', () {
    final added = Uint8List.fromList([
      ...whole.sublist(0, extensionsAt(whole)),
      // The water mask, and the list of further tiles.
      2, 1, 0, 0, 0, 255,
      4, 6, 0, 0, 0, 2, 0, 0, 0, 0x7b, 0x7d,
      ...whole.sublist(extensionsAt(whole)),
    ]);
    expect(gzip.decode(QuantizedMesh.read(added).toGround(id)), whole);
  });

  test('gives a tile without normals some that point up', () {
    final bare = Uint8List.sublistView(whole, 0, extensionsAt(whole));
    final flat = inventedMesh(id, (_, _) => 0);
    final kept = gzip.decode(QuantizedMesh.read(bare).toGround(id));
    expect(kept, hasLength(whole.length));
    // On flat ground those are the ones the writer works out.
    final bareFlat = Uint8List.sublistView(flat, 0, extensionsAt(flat));
    expect(gzip.decode(QuantizedMesh.read(bareFlat).toGround(id)), flat);
  });

  test('refuses a file cut off anywhere', () {
    final end = extensionsAt(whole);
    for (var length = 0; length < whole.length; length += 7) {
      if (length == end) continue;
      expect(
        () => QuantizedMesh.read(Uint8List.sublistView(whole, 0, length)),
        refused(),
        reason: '$length bytes',
      );
    }
  });

  group('refuses', () {
    void change(String what, void Function(ByteData data) by) => test(what, () {
      final file = Uint8List.fromList(whole);
      by(ByteData.sublistView(file));
      expect(() => QuantizedMesh.read(file), refused());
    });

    change('more points than there are bytes', (d) {
      d.setUint32(88, 0xffffffff, Endian.little);
    });
    change('more triangles than there are bytes', (d) {
      d.setUint32(trianglesAt(whole), 0x7fffffff, Endian.little);
    });
    change('a triangle of a point that is not there', (d) {
      d.setUint16(trianglesAt(whole) + 4 + 30, 0x7fff, Endian.little);
    });
    change('a point outside of the tile', (d) {
      d.setUint16(92, 0xfffe, Endian.little);
    });
    change('a height that is no number', (d) {
      d.setFloat32(24, double.nan, Endian.little);
    });
    change('a height out of this world', (d) {
      d.setFloat32(28, 1e9, Endian.little);
    });
    change('a middle that is no number', (d) {
      d.setFloat64(8, double.infinity, Endian.little);
    });
    change('an extension longer than the file', (d) {
      d.setUint32(extensionsAt(whole) + 1, 0x7fffffff, Endian.little);
    });

    test('a hole, and triangles upon triangles', () {
      final at = trianglesAt(whole);
      final count = ByteData.sublistView(whole).getUint32(at, Endian.little);
      Uint8List withTriangles(int n, List<int> indices) {
        final head = ByteData(4)..setUint32(0, n, Endian.little);
        return Uint8List.fromList([
          ...whole.sublist(0, at),
          ...head.buffer.asUint8List(),
          ...indices,
          ...whole.sublist(at + 4 + 6 * count),
        ]);
      }

      final indices = whole.sublist(at + 4, at + 4 + 6 * count);
      expect(
        () => QuantizedMesh.read(withTriangles(count, indices)),
        returnsNormally,
      );
      expect(
        () => QuantizedMesh.read(
          withTriangles(count ~/ 2, indices.sublist(0, 6 * (count ~/ 2))),
        ),
        refused(),
      );
      // Zeros name one new point after another, so again from the first.
      final again = <int>[...indices];
      final last = ByteData(2);
      final points = QuantizedMesh.read(whole).vertexCount;
      for (final corner in QuantizedMesh.read(whole).corners) {
        last.setUint16(0, points - corner, Endian.little);
        again.addAll(last.buffer.asUint8List());
      }
      expect(
        () => QuantizedMesh.read(withTriangles(2 * count, again)),
        refused(),
      );
    });

    test('noise, always in the same way', () {
      final random = math.Random(7);
      for (var i = 0; i < 3000; i++) {
        final file = Uint8List.fromList(whole);
        for (var n = 0; n <= random.nextInt(4); n++) {
          file[random.nextInt(file.length)] = random.nextInt(256);
        }
        try {
          QuantizedMesh.read(file).toGround(id);
        } on FormatException {
          continue;
        }
      }
    });
  });
}
