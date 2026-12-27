import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Writes a finished area file of [cell] into [folder] that holds one ground
/// tile and one picture, neither of which can be drawn.
void writeInventedArea(Directory folder, GroundTileId cell) => _write(
  folder,
  TerrainAreaKey(sourceId: 'mapterhorn', fullLevel: 13, cell: cell),
);

/// The same for the finer ground of [part]; with no tile at all, as where the
/// source had none, when [found] is false.
void writeInventedPart(
  Directory folder,
  FineGroundPart part, {
  bool found = true,
}) => _write(
  folder,
  TerrainAreaKey.ofPart(part, sourceId: 'mapterhorn'),
  tiles: found ? 1 : 0,
);

void _write(Directory folder, TerrainAreaKey key, {int tiles = 1}) {
  final file = TerrainAreaFile.create(p.join(folder.path, key.fileName));
  if (tiles > 0) {
    file
      ..add(ConvertedGround(key.cell, Uint8List(40)))
      ..add(ConvertedPicture(const SourceTileId(0, 0, 0), Uint8List(40)));
  }
  file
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
        groundTiles: tiles,
        pictureTiles: tiles,
      ),
    )
    ..close();
}
