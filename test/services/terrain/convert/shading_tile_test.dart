import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/shading_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

void main() {
  const size = sourceTileSize;
  const id = SourceTileId(12, 2330, 1460);
  final shading = ShadingTile();

  img.Image draw(double Function(int col, int row) height) {
    final heights = Float32List(size * size);
    for (var i = 0; i < heights.length; i++) {
      heights[i] = height(i % size, i ~/ size);
    }
    return img.decodePng(shading.draw(id, heights))!;
  }

  num brightness(img.Image image, int x, int y) {
    final p = image.getPixel(x, y);
    return p.r + p.g + p.b;
  }

  test('slopes facing north-west are lit, the others lie in shade', () {
    // One height throughout in the middle row, so the colour is the same.
    final north = draw((c, r) => 1000.0 + (r - 256) * 4.0);
    final south = draw((c, r) => 1000.0 - (r - 256) * 4.0);
    final west = draw((c, r) => 1000.0 + (c - 256) * 4.0);
    final east = draw((c, r) => 1000.0 - (c - 256) * 4.0);
    final flat = brightness(draw((c, r) => 1000), 256, 256);
    expect(brightness(north, 256, 256), greaterThan(flat));
    expect(brightness(west, 256, 256), greaterThan(flat));
    expect(brightness(south, 256, 256), lessThan(flat));
    expect(brightness(east, 256, 256), lessThan(flat));
  });

  test('an even slope is even up to the border of the tile', () {
    final image = draw((c, r) => 3000.0 + c * 5 + r * 3);
    final middle = brightness(image, 256, 256);
    for (final (x, y) in [(0, 0), (511, 0), (0, 511), (511, 511), (0, 256)]) {
      expect(brightness(image, x, y), middle);
    }
  });

  test('the sea is one blue; land below sea level is not sea', () {
    final image = draw((c, r) => c < 256 ? 0 : -3);
    final sea = image.getPixel(10, 10), land = image.getPixel(500, 10);
    expect(sea.b, greaterThan(sea.r));
    expect(land.b, lessThan(land.g));
    final open = img.decodePng(shading.seaPicture)!;
    expect((open.width, open.height), (size, size));
    final p = open.getPixel(300, 300);
    expect((p.r, p.g, p.b), (sea.r, sea.g, sea.b));
  });
}
