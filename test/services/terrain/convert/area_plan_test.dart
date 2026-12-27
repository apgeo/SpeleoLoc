import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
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

  const units = 1 << 4;

  test('finer ground is the two levels below the chosen tiles, no more', () {
    const part = FineGroundPart(
      cell: GroundTileId(9, 426, 384),
      startX: 426 * units + 3,
      startY: 384 * units + 5,
      endX: 426 * units + 4,
      endY: 384 * units + 7,
    );
    final plan = TerrainAreaPlan.fine(part);
    final ground = groundOf(plan);
    expect(ground.toSet(), hasLength(ground.length));
    expect(ground.where((t) => t.z == 14), hasLength(6 * 4));
    expect(ground.where((t) => t.z == 15), hasLength(6 * 16));
    expect(ground, hasLength(plan.groundCount));
    for (final tile in ground) {
      final unit = tile.z == 14 ? tile.parent : tile.parent.parent;
      expect(part.contains(unit), isTrue);
      expect(plan.sources, containsAll(GroundGrid(tile).sourcesRead));
    }
    expect({for (final s in plan.sources) s.z}, {13, 14});
  });

  test('a rectangle over four cells is four parts that hold all of it', () {
    const a = GroundTileId(13, 427 * units + 1, 385 * units + 2);
    const b = GroundTileId(13, 427 * units - 2, 385 * units - 1);
    final parts = FineGroundPart.between(a, b, cellLevel: 9);
    expect(
      {for (final p in parts) p.cell},
      {
        const GroundTileId(9, 426, 384),
        const GroundTileId(9, 427, 384),
        const GroundTileId(9, 426, 385),
        const GroundTileId(9, 427, 385),
      },
    );
    expect(parts.every((p) => p.isValid), isTrue);
    final tiles = [for (final p in parts) ...p.tiles];
    expect(tiles.toSet(), hasLength(tiles.length));
    expect(tiles, hasLength(4 * 4));
    expect(FineGroundPart.between(b, a, cellLevel: 9), parts);
  });

  test('a part that leaves its cell is refused', () {
    const part = FineGroundPart(
      cell: GroundTileId(9, 426, 384),
      startX: 426 * units + 15,
      startY: 384 * units,
      endX: 426 * units + 16,
      endY: 384 * units,
    );
    expect(() => TerrainAreaPlan.fine(part), throwsArgumentError);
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
