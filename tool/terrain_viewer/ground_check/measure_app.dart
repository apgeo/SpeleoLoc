// Measures the conversion on a device: a stand-in for the app's main.dart,
// built into the app itself. See README.md.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import 'measured_conversion.dart';

/// A cell of high mountains and one of plain, both open country.
const _cells = [
  GroundTileId(TerrainAreaPlan.cellLevel, 582, 385),
  GroundTileId(TerrainAreaPlan.cellLevel, 589, 382),
];

/// `<x>/<y>:<x0>-<y0>-<x1>-<y1>`: a part of a cell, to download its finer
/// ground once as the app does instead of all the rest.
const _part = String.fromEnvironment('GROUND_PART');

Future<void> main() async {
  runApp(const ColoredBox(color: Color(0xFF335533)));
  if (_part.isNotEmpty) return _downloadPart();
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

Future<void> _downloadPart() async {
  // Time to read the network counters from outside.
  await Future<void>.delayed(const Duration(seconds: 15));
  final [x, y, x0, y0, x1, y1] = _part
      .split(RegExp('[/:-]'))
      .map(int.parse)
      .toList();
  final cell = GroundTileId(TerrainAreaPlan.cellLevel, x, y);
  final units = FineGroundPart.unitsAcross(cell);
  final part = FineGroundPart(
    cell: cell,
    startX: x * units + x0,
    startY: y * units + y0,
    endX: x * units + x1,
    endY: y * units + y1,
  );
  final container = ProviderContainer();
  final downloads = container.read(terrainAreaDownloadsProvider);
  final before = ProcessInfo.currentRss;
  var highest = before;
  final watch = Stopwatch()..start();
  downloads.start([], parts: [part], mayCost: true);
  while (downloads.isRunning) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    highest = math.max(highest, ProcessInfo.currentRss);
  }
  watch.stop();
  final item = downloads.items.single;
  if (item.problem case final problem?) {
    print('GROUND failed: ${problem.name}');
    return;
  }
  String mb(int bytes) => (bytes / 1e6).toStringAsFixed(2);
  final area = (await container.read(terrainAreaStoreProvider).list())
      .firstWhere((area) => area.key.part == part);
  print(
    'GROUND finer $_part: seconds '
    '${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)}; '
    '${area.info!.groundTiles} ground and ${area.info!.pictureTiles} picture '
    'tiles; kept ${mb(area.sizeBytes)} MB; memory ${mb(before)} MB before, '
    '${mb(highest)} MB at most',
  );
  print('GROUND done');
}
