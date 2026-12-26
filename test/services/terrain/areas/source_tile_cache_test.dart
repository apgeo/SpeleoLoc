import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/source_tile_cache.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

void main() {
  late Directory root;
  late SourceTileCache cache;

  setUp(() {
    root = Directory.systemTemp.createTempSync('source_tiles_');
    cache = SourceTileCache(Directory(p.join(root.path, 'tiles')));
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('tells a tile from none there and from not asked for', () async {
    await cache.folder.create();
    await cache.write(const SourceTileId(1, 0, 0), Uint8List(3));
    await cache.write(const SourceTileId(1, 0, 1), null);
    final (:held, :bytes) = await cache.read(const SourceTileId(1, 0, 0));
    expect((held, bytes!.length), (true, 3));
    expect(await cache.read(const SourceTileId(1, 0, 1)), (
      held: true,
      bytes: null,
    ));
    expect(await cache.read(const SourceTileId(1, 1, 1)), (
      held: false,
      bytes: null,
    ));
  });

  test('is deleted whole while tiles are being written', () async {
    for (var round = 0; round < 20; round++) {
      await cache.folder.create();
      final writes = [
        for (var x = 0; x < 16; x++)
          cache.write(SourceTileId(4, x, round), Uint8List(20000)),
      ];
      await Future.wait([...writes, cache.delete()]);
      expect(cache.folder.existsSync(), isFalse);
    }
  });
}
