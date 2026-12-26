import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

void main() {
  test('a point lies within the bounds of its cell', () {
    for (final (lat, lng) in [
      (45.5, 22.5),
      (-33.2, -70.1),
      (0.0, 0.0),
      (84.9, 179.99),
      (-84.9, -180.0),
    ]) {
      final cell = TerrainGrid.cellAt(lat, lng)!;
      final b = TerrainGrid.boundsOf(cell);
      expect(b.south <= lat && lat < b.north, isTrue, reason: '$lat');
      expect(b.west <= lng && lng < b.east, isTrue, reason: '$lng');
      expect(() => TerrainAreaPlan(cell), returnsNormally);
    }
  });

  test('a longitude past the date line is the same place', () {
    expect(TerrainGrid.cellAt(10, 181), TerrainGrid.cellAt(10, -179));
    expect(TerrainGrid.cellAt(10, 180), TerrainGrid.cellAt(10, -180));
  });

  test('there is no ground near the poles', () {
    expect(TerrainGrid.cellAt(86, 20), isNull);
    expect(TerrainGrid.cellAt(-86, 20), isNull);
  });

  group('near a point', () {
    final cell = TerrainGrid.cellAt(45.5, 22.5)!;
    final b = TerrainGrid.boundsOf(cell);
    final middle = ((b.south + b.north) / 2, (b.west + b.east) / 2);
    // 3 km are 0.027° of latitude and, at 45.5° N, 0.0385° of longitude.
    test('the middle needs its own cell only', () {
      expect(TerrainGrid.cellsNear(middle.$1, middle.$2), [cell]);
    });
    test('an edge within 3 km brings the neighbour', () {
      expect(TerrainGrid.cellsNear(b.north - 0.02, middle.$2), [
        cell,
        GroundTileId(9, cell.x, cell.y + 1),
      ]);
      expect(TerrainGrid.cellsNear(middle.$1, b.west + 0.035), [
        cell,
        GroundTileId(9, cell.x - 1, cell.y),
      ]);
    });
    test('an edge further away does not', () {
      expect(TerrainGrid.cellsNear(b.north - 0.03, middle.$2), [cell]);
      expect(TerrainGrid.cellsNear(middle.$1, b.west + 0.042), [cell]);
    });
    test('a corner brings all three', () {
      expect(
        TerrainGrid.cellsNear(b.south + 0.01, b.east - 0.01),
        hasLength(4),
      );
    });
  });

  group('bounds around cells', () {
    const size = 180 / 512;
    test('of one cell, with its surroundings', () {
      const cell = GroundTileId(9, 576, 384);
      expect(TerrainGrid.boundsAround([cell]), TerrainGrid.boundsOf(cell));
      final b = TerrainGrid.boundsAround([cell], margin: 1)!;
      expect(b.west, closeTo(576 * size - 180 - size, 1e-9));
      expect(b.east, closeTo(576 * size - 180 + 2 * size, 1e-9));
      expect(b.south, closeTo(45 - size, 1e-9));
      expect(b.north, closeTo(45 + 2 * size, 1e-9));
    });
    test('take the short way over the date line', () {
      final b = TerrainGrid.boundsAround(const [
        GroundTileId(9, 1022, 300),
        GroundTileId(9, 2, 310),
      ])!;
      expect(b.west, closeTo(180 - 2 * size, 1e-9));
      expect(b.east, closeTo(-180 + 3 * size, 1e-9));
      expect(b.west > b.east, isTrue);
    });
    test('stay on the earth at the pole and all the way round', () {
      final b = TerrainGrid.boundsAround([
        for (var x = 0; x < 1024; x += 2) GroundTileId(9, x, 0),
      ], margin: 1)!;
      expect((b.west, b.south, b.east), (-180, -90, 180));
    });
    test('of nothing are none', () {
      expect(TerrainGrid.boundsAround(const []), isNull);
    });
  });
}
