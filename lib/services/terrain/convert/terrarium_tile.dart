import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';

/// Reads a height tile, WebP or PNG, into metres above sea level, row by row
/// from the north-west. The height is spread over the colours the "Terrarium"
/// way: red × 256 + green + blue / 256 − 32768.
///
/// Throws a [FormatException] for anything that is not such a tile, a cut-off
/// download included.
Float32List decodeTerrariumTile(Uint8List bytes) {
  img.Image? image;
  try {
    image = img.decodeImage(bytes);
  } catch (e) {
    // The decoders run off the end of damaged data in several ways.
    throw FormatException('Damaged height tile: $e');
  }
  if (image == null) throw const FormatException('Not a picture');
  if (image.width != sourceTileSize || image.height != sourceTileSize) {
    throw FormatException(
      'Height tile of ${image.width} × ${image.height} pixels',
    );
  }
  if (image.hasPalette ||
      image.format != img.Format.uint8 ||
      image.numChannels < 3) {
    image = image.convert(format: img.Format.uint8, numChannels: 3);
  }
  // Straight from the buffer: the package's pixel objects cost several times
  // more than the arithmetic.
  final pixels = image.toUint8List();
  final channels = image.numChannels;
  final heights = Float32List(sourceTileSize * sourceTileSize);
  for (var i = 0, p = 0; i < heights.length; i++, p += channels) {
    heights[i] =
        pixels[p] * 256.0 + pixels[p + 1] + pixels[p + 2] / 256 - 32768;
  }
  return heights;
}
