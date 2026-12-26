import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';

/// A height tile of nothing but sea level. It compresses to almost nothing
/// and reads quickly, which the invented ground's tiles do not.
final Uint8List flatTile = img.encodePng(
  img.Image(width: sourceTileSize, height: sourceTileSize)
    ..clear(img.ColorRgb8(128, 0, 0)),
);
