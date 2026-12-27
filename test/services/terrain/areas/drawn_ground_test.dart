import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/areas/drawn_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Which of several sources a square is drawn from.
void main() {
  const cell = GroundTileId(9, 426, 384);

  TerrainArea area(
    String source, {
    int day = 1,
    bool damaged = false,
    bool readable = true,
    GroundTileId at = cell,
  }) => TerrainArea(
    key: TerrainAreaKey(sourceId: source, fullLevel: 13, cell: at),
    path: source,
    sizeBytes: 1,
    info: readable
        ? TerrainAreaInfo(
            created: DateTime.utc(2026, 1, day),
            credits: const [],
            groundTiles: 1,
            pictureTiles: 1,
            damaged: damaged,
          )
        : null,
  );

  test('the one downloaded last, in either order', () {
    final areas = [area('a', day: 2), area('b', day: 3), area('c')];
    expect(areas.drawnAt(cell)!.path, 'b');
    expect(areas.reversed.drawnAt(cell)!.path, 'b');
  });

  test('a damaged one only when there is no other', () {
    final damaged = area('a', day: 9, damaged: true);
    expect([damaged, area('b')].drawnAt(cell)!.path, 'b');
    expect([area('b'), damaged].drawnAt(cell)!.path, 'b');
    expect([damaged].drawnAt(cell)!.path, 'a');
  });

  test('none that cannot be read or lies elsewhere', () {
    expect(
      [
        area('a', readable: false),
        area('b', at: const GroundTileId(9, 427, 384)),
      ].drawnAt(cell),
      isNull,
    );
  });
}
