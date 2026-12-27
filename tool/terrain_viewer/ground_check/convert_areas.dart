// Converts areas to files that check.mjs reads. See README.md.
import 'dart:convert';
import 'dart:io';

import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../test/support/invented_ground.dart';
import 'measured_conversion.dart';

const _usage =
    '''
usage: convert_areas.dart <output folder> <x>/<y>[:<x0>-<y0>-<x1>-<y1>]... [--mapterhorn <tile folder>]
  <x>/<y>        a cell of ground level ${TerrainAreaPlan.cellLevel}, rows from the south
  :<x0>-...      only the finer ground of a part of it, both corners in units
                 of level ${FineGroundPart.unitLevel} counted from the cell's own corner
  --mapterhorn   real heights, downloaded into the tile folder once;
                 without it the ground is invented''';

Future<void> main(List<String> arguments) async {
  final plans = <String, TerrainAreaPlan>{};
  Directory? output;
  Directory? tileFolder;
  for (var i = 0; i < arguments.length; i++) {
    final argument = arguments[i];
    if (argument == '--mapterhorn' && i + 1 < arguments.length) {
      tileFolder = Directory(arguments[++i]);
    } else if (output == null) {
      output = Directory(argument);
    } else {
      final (name, plan) = _plan(argument);
      plans[name] = plan;
    }
  }
  if (output == null || plans.isEmpty) {
    stderr.writeln(_usage);
    exit(64);
  }

  for (final MapEntry(key: name, value: plan) in plans.entries) {
    final folder = '${output.path}/$name';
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
    print('area $name: $result');
  }
  File('${output.path}/areas.json').writeAsStringSync(
    jsonEncode({
      'invented': tileFolder == null,
      'areas': [...plans.keys],
    }),
  );
}

/// What an argument asks for, and the folder it goes to.
(String, TerrainAreaPlan) _plan(String argument) {
  final [place, ...corners] = argument.split(':');
  final [x, y] = place.split('/').map(int.parse).toList();
  final cell = GroundTileId(TerrainAreaPlan.cellLevel, x, y);
  if (corners.isEmpty) return ('${x}_$y', TerrainAreaPlan(cell));
  final [x0, y0, x1, y1] = corners.single.split('-').map(int.parse).toList();
  final units = FineGroundPart.unitsAcross(cell);
  final part = FineGroundPart(
    cell: cell,
    startX: x * units + x0,
    startY: y * units + y0,
    endX: x * units + x1,
    endY: y * units + y1,
  );
  if (!part.isValid) throw ArgumentError.value(argument, null, 'not in a cell');
  return ('${x}_${y}_${corners.single}', TerrainAreaPlan.fine(part));
}
