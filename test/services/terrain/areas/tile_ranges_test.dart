import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/areas/tile_ranges.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

void main() {
  test('a block of tiles is one rectangle', () {
    final ranges = TileRanges.of({
      for (var y = 3; y <= 5; y++)
        for (var x = 10; x <= 14; x++) GroundTileId(6, x, y),
    });
    expect(ranges, hasLength(7));
    expect(ranges.take(6), everyElement(isEmpty));
    expect(ranges[6], [(startX: 10, startY: 3, endX: 14, endY: 5)]);
  });

  test('rectangles hold exactly the tiles, each once', () {
    final random = Random(7);
    for (var round = 0; round < 50; round++) {
      final tiles = {
        for (var i = 0; i < 40; i++)
          GroundTileId(4, random.nextInt(9), random.nextInt(9)),
      };
      final told = [
        for (final r in TileRanges.of(tiles)[4])
          for (var x = r.startX; x <= r.endX; x++)
            for (var y = r.startY; y <= r.endY; y++) GroundTileId(4, x, y),
      ];
      expect(told, hasLength(tiles.length));
      expect(told.toSet(), tiles);
    }
  });
}
