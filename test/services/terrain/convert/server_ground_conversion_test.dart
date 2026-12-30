import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/convert/server_ground_conversion.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/fake_server_ground.dart';

/// What the conversion keeps of the tiles it has read.
void main() {
  /// How often the first of 40 tiles is read when all are used in turn, and
  /// it once more, with [more] bytes that no reader looks at in each.
  int readsOfFirst(int more) {
    final file = Uint8List.fromList([
      ...FakeServerGround.flatMesh,
      ...(ByteData(5)
            ..setUint8(0, 200)
            ..setUint32(1, more, Endian.little))
          .buffer
          .asUint8List(),
      ...Uint8List(more),
    ]);
    const first = GroundTileId(13, 6816, 6144);
    var reads = 0;
    final conversion = ServerGroundConversion(
      read: (id) {
        if (id == first) reads++;
        return file;
      },
      heightOffsetM: 0,
    );
    for (var i = 0; i < 40; i++) {
      conversion.ground(GroundTileId(13, first.x + i, first.y));
    }
    conversion.ground(first);
    return reads;
  }

  test('tiles of a usual size are held, large ones only a few', () {
    expect(readsOfFirst(10), 1);
    expect(readsOfFirst(1024 * 1024), 2);
  });
}
