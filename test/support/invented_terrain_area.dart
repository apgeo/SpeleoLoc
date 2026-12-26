import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Writes a finished area file of [cell] into [folder] that holds one ground
/// tile and one picture, neither of which can be drawn.
void writeInventedArea(Directory folder, GroundTileId cell) {
  final key = TerrainAreaKey(sourceId: 'mapterhorn', fullLevel: 13, cell: cell);
  TerrainAreaFile.create(p.join(folder.path, key.fileName))
    ..add(ConvertedGround(cell, Uint8List(40)))
    ..add(ConvertedPicture(const SourceTileId(0, 0, 0), Uint8List(40)))
    ..finish(
      key,
      TerrainAreaInfo(
        created: DateTime.utc(2026, 3, 4, 12),
        credits: const [
          (
            text: 'Invented survey, Nobody',
            licence: 'CC0',
            link: 'https://example.org/survey',
          ),
        ],
        groundTiles: 1,
        pictureTiles: 1,
      ),
    )
    ..close();
}
