import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Ground that exists nowhere: hills of many sizes added up, over the whole
/// earth. A source zoom holds only the hills it has the pixels for, as a real
/// height service's coarser tiles do.
///
/// `tool/terrain_viewer/ground_check/check.mjs` holds the same formula, so
/// that the finished tiles can be judged by a second implementation. Change
/// both.
double inventedHeight(int sourceZoom, double longitude, double latitude) {
  var height = 1200.0;
  for (var k = 1; (1 << k) <= (16 << sourceZoom); k++) {
    // Whole waves around the earth, so nothing jumps at 180°.
    final waves = 1 << k;
    final size = math.min(300.0, 800000 / waves);
    height +=
        size *
        math.sin(waves * longitude + 1.7 * k) *
        math.cos(waves * latitude + 0.9 * k);
  }
  return height;
}

/// The invented ground as a height tile, PNG in the "Terrarium" coding.
Uint8List inventedSourceTile(SourceTileId id) {
  const size = sourceTileSize;
  final world = size << id.z;
  final pixels = Uint8List(size * size * 3);
  var p = 0;
  for (var row = 0; row < size; row++) {
    final y = math.pi * (1 - 2 * (id.y * size + row + 0.5) / world);
    final latitude = 2 * math.atan(math.exp(y)) - math.pi / 2;
    for (var col = 0; col < size; col++) {
      final longitude =
          2 * math.pi * (id.x * size + col + 0.5) / world - math.pi;
      final coded = ((inventedHeight(id.z, longitude, latitude) + 32768) * 256)
          .round();
      pixels[p++] = coded >> 16;
      pixels[p++] = (coded >> 8) & 0xff;
      pixels[p++] = coded & 0xff;
    }
  }
  final image = img.Image.fromBytes(
    width: size,
    height: size,
    bytes: pixels.buffer,
    numChannels: 3,
  );
  return img.encodePng(image, level: 0, filter: img.PngFilter.none);
}
