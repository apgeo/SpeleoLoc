import 'dart:typed_data';

import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// A finished tile, ready to be stored.
sealed class ConvertedTile {
  const ConvertedTile(this.data);

  final Uint8List data;
}

/// Quantized-mesh ground, gzip-compressed.
class ConvertedGround extends ConvertedTile {
  const ConvertedGround(this.id, super.data);

  final GroundTileId id;
}

/// A shaded relief picture, PNG.
class ConvertedPicture extends ConvertedTile {
  const ConvertedPicture(this.id, super.data);

  final SourceTileId id;
}
