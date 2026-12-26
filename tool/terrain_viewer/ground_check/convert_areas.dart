// Converts areas to files that check.mjs reads. See README.md.
import 'dart:convert';
import 'dart:io';

import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../test/support/invented_ground.dart';
import 'measured_conversion.dart';

const _usage =
    '''
usage: convert_areas.dart <output folder> <x>/<y>... [--mapterhorn <tile folder>]
  <x>/<y>        a cell of ground level ${TerrainAreaPlan.cellLevel}, rows from the south
  --mapterhorn   real heights, downloaded into the tile folder once;
                 without it the ground is invented''';

Future<void> main(List<String> arguments) async {
  final cells = <GroundTileId>[];
  Directory? output;
  Directory? tileFolder;
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    if (argument == '--mapterhorn' && i + 1 < arguments.length) {
      tileFolder = Directory(arguments[++i]);
    } else if (output == null) {
      output = Directory(argument);
    } else {
      final [x, y] = argument.split('/').map(int.parse).toList();
      cells.add(GroundTileId(TerrainAreaPlan.cellLevel, x, y));
    }
  }
  if (output == null || cells.isEmpty) {
    stderr.writeln(_usage);
    exit(64);
  }

  for (final cell in cells) {
    final plan = TerrainAreaPlan(cell);
    final folder = '${output.path}/${cell.x}_${cell.y}';
    void keep(ConvertedTile tile) {
      final path = switch (tile) {
        ConvertedGround(:final id) => 'ground/${id.z}/${id.x}/${id.y}.terrain',
        ConvertedPicture(:final id) => 'pictures/${id.z}/${id.x}/${id.y}.png',
      };
      File('$folder/$path')
        ..createSync(recursive: true)
        ..writeAsBytesSync(tile.data);
    }

    final String result;
    if (tileFolder == null) {
      result = await measureConversion(
        plan,
        (id) async => inventedSourceTile(id),
        keep: keep,
      );
    } else {
      final tiles = MapterhornTiles(tileFolder);
      result =
          '${await measureConversion(plan, tiles.load, keep: keep)}; '
          'source ${(tiles.bytes / 1e6).toStringAsFixed(2)} MB, '
          '${tiles.missing} missing';
      tiles.close();
    }
    print('area ${cell.x}/${cell.y}: $result');
  }
  File('${output.path}/areas.json').writeAsStringSync(
    jsonEncode({
      'invented': tileFolder == null,
      'areas': [for (final cell in cells) '${cell.x}_${cell.y}'],
    }),
  );
}
