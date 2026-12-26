import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/convert/area_conversion.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/invented_ground.dart';
import 'quantized_mesh_reader.dart';

/// Two neighbouring areas of invented ground, converted separately. Cesium's
/// own reading of the same tiles, header included, is checked by
/// `tool/terrain_viewer/ground_check`.
void main() {
  // To level 11 only: at that depth the areas already meet, with a fraction
  // of the source tiles.
  Map<GroundTileId, ConvertedGround> convert(GroundTileId cell) {
    final plan = TerrainAreaPlan(cell, fullLevel: 11);
    final conversion = AreaConversion(plan);
    var steps = 0;
    final ground = <GroundTileId, ConvertedGround>{};
    for (final source in plan.sources) {
      for (final tile in conversion.add(source, inventedSourceTile(source))) {
        steps++;
        if (tile is ConvertedGround) ground[tile.id] = tile;
      }
    }
    expect(steps, AreaConversion.stepCount(plan));
    return ground;
  }

  late final Map<GroundTileId, ConvertedGround> west, east;
  setUpAll(() {
    west = convert(const GroundTileId(9, 426, 384));
    east = convert(const GroundTileId(9, 429, 384));
  });

  test('every vertex stands at the height of the ground', () {
    expect(west, hasLength(greaterThan(189)));
    for (final MapEntry(key: id, value: tile) in west.entries) {
      final mesh = QuantizedMeshReader(tile);
      final zoom = GroundGrid.sourceZoomOf(id.z);
      // The coarse levels' hills are 300 m high with 32 pixels to a wave;
      // reading between two pixels cuts their tops off by metres.
      final allowed = (id.z < 10 ? 5 : 2) + mesh.quantum;
      for (final MapEntry(key: step, value: height) in mesh.heights.entries) {
        final (longitude, latitude) = mesh.placeOf(step);
        if (latitude.abs() > 1.48) continue; // no height tiles there
        expect(
          height,
          closeTo(inventedHeight(zoom, longitude, latitude), allowed),
          reason: '$id $step',
        );
      }
    }
  });

  test('neighbours meet at the same heights, also from two areas', () {
    var met = 0, metAcross = 0;
    for (final MapEntry(key: id, value: tile) in west.entries) {
      final nextEast = GroundTileId(id.z, id.x + 1, id.y);
      final nextNorth = GroundTileId(id.z, id.x, id.y + 1);
      for (final (other, eastward) in [
        (west[nextEast], true),
        (west[nextNorth], false),
        (west.containsKey(nextEast) ? null : east[nextEast], true),
      ]) {
        if (other == null) continue;
        met++;
        if (!west.containsKey(other.id)) metAcross++;
        final a = QuantizedMeshReader(tile), b = QuantizedMeshReader(other);
        var shared = 0;
        for (var i = 0; i <= GroundGrid.steps; i++) {
          final ha =
              a.heights[eastward
                  ? (GroundGrid.steps, i)
                  : (i, GroundGrid.steps)];
          final hb = b.heights[eastward ? (0, i) : (i, 0)];
          if (ha == null || hb == null) continue;
          shared++;
          expect(ha, closeTo(hb, a.quantum + b.quantum + 1e-3), reason: '$id');
        }
        expect(shared, greaterThanOrEqualTo(2));
      }
    }
    expect(met, greaterThan(300));
    // The surroundings of the two areas touch along 3 cells.
    expect(metAcross, greaterThanOrEqualTo(3 + 6 + 12));
  });

  test('a tile that two areas hold is the same file in both', () {
    final both = west.keys.toSet().intersection(east.keys.toSet());
    expect(both, isNotEmpty);
    for (final id in both) {
      expect(west[id]!.data, east[id]!.data, reason: '$id');
    }
  });
}
