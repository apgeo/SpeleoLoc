import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

void main() {
  GroundTileId unit(int x, int y) => GroundTileId(13, x, y);

  test('holds the points it was drawn between, whichever came first', () {
    const north = 45.9, south = 45.8, west = 24.9, east = 25.1;
    final corners = [
      TerrainRectangle.unitAt(north, west),
      TerrainRectangle.unitAt(south, east),
    ];
    final one = TerrainRectangle(corners.first, corners.last);
    final other = TerrainRectangle(corners.last, corners.first);
    expect(one, other);
    expect(one.hashCode, other.hashCode);
    final b = one.bounds;
    const unitDegrees = 180 / 8192;
    expect(b.west, inInclusiveRange(west - unitDegrees, west));
    expect(b.east, inInclusiveRange(east, east + unitDegrees));
    expect(b.south, inInclusiveRange(south - unitDegrees, south));
    expect(b.north, inInclusiveRange(north, north + unitDegrees));
    final km = TerrainRectangle.kilometres(b);
    expect(km.width, closeTo((b.east - b.west) * 77.5, 0.3));
    expect(km.height, closeTo((b.north - b.south) * 111.3, 0.1));
  });

  test('is cut along the squares, and each piece is told where it lies', () {
    // Across the corner of four squares.
    final rectangle = TerrainRectangle(unit(9326, 6190), unit(9329, 6193));
    final parts = rectangle.parts;
    expect(parts, hasLength(4));
    expect(parts.every((part) => part.isValid), isTrue);
    expect({for (final part in parts) part.cell}, hasLength(4));
    expect(parts.expand((part) => part.tiles).toSet(), hasLength(16));
    expect(
      parts
          .map(TerrainRectangle.boundsOf)
          .map((b) => b.west)
          .reduce((a, b) => a < b ? a : b),
      rectangle.bounds.west,
    );
  });

  test('of more than a square is too large', () {
    expect(
      TerrainRectangle(unit(100, 5000), unit(115, 5015)).isTooLarge,
      isFalse,
    );
    expect(
      TerrainRectangle(unit(100, 5000), unit(116, 5015)).isTooLarge,
      isTrue,
    );
  });

  test('stays on the ground there is', () {
    expect(TerrainRectangle.unitAt(90, 180).x, 16383);
    expect(TerrainRectangle.unitAt(90, 0), TerrainRectangle.unitAt(85.2, 0));
  });

  test('a corner keeps the one opposite in its place', () {
    final rectangle = TerrainRectangle(unit(10, 5003), unit(12, 5001));
    for (final (:corner, :opposite) in rectangle.corners) {
      expect(TerrainRectangle(corner, opposite), rectangle);
    }
    expect(rectangle.corners.first.corner, unit(10, 5001));
    expect(rectangle.corners[2].corner, unit(12, 5003));
  });
}
