/// The two tile grids of the terrain view. They number their rows from
/// opposite ends, so each has a type of its own: a mixed-up row would draw
/// the ground of another country without any error.
library;

/// A ground tile: geographic grid (EPSG:4326), two tiles at level 0, rows
/// counted from the south (TMS).
class GroundTileId {
  const GroundTileId(this.z, this.x, this.y);

  final int z;
  final int x;
  final int y;

  static int columnsAt(int z) => 2 << z;
  static int rowsAt(int z) => 1 << z;

  GroundTileId get parent => GroundTileId(z - 1, x >> 1, y >> 1);

  @override
  bool operator ==(Object other) =>
      other is GroundTileId && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(GroundTileId, z, x, y);

  @override
  String toString() => 'ground $z/$x/$y';
}

/// A height or picture tile: web mercator, one tile at zoom 0, rows counted
/// from the north (XYZ).
class SourceTileId {
  const SourceTileId(this.z, this.x, this.y);

  final int z;
  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is SourceTileId && other.z == z && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(SourceTileId, z, x, y);

  @override
  String toString() => 'source $z/$x/$y';
}
