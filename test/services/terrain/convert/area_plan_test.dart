import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

void main() {
  List<GroundTileId> groundOf(TerrainAreaPlan plan) => [
    for (final zoom in {for (final s in plan.sources) s.z})
      ...plan.groundFrom(zoom),
  ];

  test('an area holds its cell, the surroundings and all tiles above', () {
    final plan = TerrainAreaPlan(const GroundTileId(9, 426, 384));
    final ground = groundOf(plan).toSet();
    expect(ground, hasLength(plan.groundCount));

    int at(int z) => ground.where((t) => t.z == z).length;
    expect([for (var z = 9; z <= 13; z++) at(z)], [9, 36, 144, 64, 256]);
    expect(at(0), 2);
    for (final tile in ground) {
      if (tile.z > 0) expect(ground, contains(tile.parent));
    }
  });

  test('coarsest first, and one more column of heights on either side', () {
    final plan = TerrainAreaPlan(const GroundTileId(9, 426, 384));
    final zooms = [for (final s in plan.sources) s.z];
    expect(zooms, [...zooms]..sort());

    // The cell is as wide as four source tiles of zoom 12.
    final finest = plan.sources.where((s) => s.z == 12);
    final columns = {for (final s in finest) s.x}.toList()..sort();
    expect(columns, [for (var x = 426 * 4 - 1; x <= 426 * 4 + 4; x++) x]);
    for (final s in finest) {
      final inside = s.x >= 426 * 4 && s.x < 426 * 4 + 4;
      expect(plan.hasPicture(s), inside, reason: '$s');
    }
  });

  test('every height a ground tile reads is fetched', () {
    // The last one touches the date line and the north pole.
    for (final cell in const [
      GroundTileId(9, 426, 384),
      GroundTileId(9, 0, 511),
    ]) {
      final plan = TerrainAreaPlan(cell);
      final sources = plan.sources.toSet();
      expect(sources, hasLength(plan.sources.length));
      for (final tile in groundOf(plan)) {
        for (final source in GroundGrid(tile).sourcesRead) {
          expect(sources, contains(source), reason: '$tile');
          final n = 1 << source.z;
          expect(source.x >= 0 && source.x < n, isTrue);
          expect(source.y >= 0 && source.y < n, isTrue);
        }
      }
    }
  });

  test('only a cell of level 9 is an area', () {
    for (final wrong in const [
      GroundTileId(10, 0, 0),
      GroundTileId(9, 1024, 0),
      GroundTileId(9, 0, 512),
    ]) {
      expect(() => TerrainAreaPlan(wrong), throwsArgumentError);
    }
  });
}
