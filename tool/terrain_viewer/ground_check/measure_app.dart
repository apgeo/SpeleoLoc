// Measures the conversion on a device: a stand-in for the app's main.dart,
// built into the app itself. See README.md.
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import 'measured_conversion.dart';

/// A cell of high mountains and one of plain, both open country.
const _cells = [
  GroundTileId(TerrainAreaPlan.cellLevel, 582, 385),
  GroundTileId(TerrainAreaPlan.cellLevel, 589, 382),
];

Future<void> main() async {
  runApp(const ColoredBox(color: Color(0xFF335533)));
  final folder = Directory.systemTemp.createTempSync('ground');
  try {
    for (final run in ['downloading', 'from files', 'from files again']) {
      for (final cell in _cells) {
        final tiles = MapterhornTiles(folder);
        final result = await measureConversion(
          TerrainAreaPlan(cell),
          tiles.load,
        );
        tiles.close();
        final source = (tiles.bytes / 1e6).toStringAsFixed(2);
        print('GROUND ${cell.x}/${cell.y} $run: $result; source $source MB');
      }
    }
    print('GROUND done');
  } catch (e) {
    print('GROUND failed: $e');
  } finally {
    folder.deleteSync(recursive: true);
  }
}
