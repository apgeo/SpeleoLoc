import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Which tiles one downloaded area holds, and which source tiles they need.
///
/// An area is one [cell] of the ground grid at [cellLevel], about 39 × 28 km
/// in Romania, down to [fullLevel]; its eight neighbours down to
/// [surroundingsLevel], so that the horizon is not a blur; and every tile
/// above those nine, up to both halves of the world. That makes each area
/// drawable alone.
///
/// Finer ground for a [part] of a cell is a plan of its own, holding only the
/// levels below [standardLevel]: it is drawn together with the cell's area.
///
/// Two areas share tiles, and either copy may be used. So a tile must come
/// out the same whichever area it was made for: it depends on its own source
/// tiles only, and all of those are fetched even where they reach outside
/// the area.
class TerrainAreaPlan {
  TerrainAreaPlan(this.cell, {this.fullLevel = standardLevel}) : part = null {
    if (cell.z != cellLevel ||
        cell.x < 0 ||
        cell.x >= GroundTileId.columnsAt(cellLevel) ||
        cell.y < 0 ||
        cell.y >= GroundTileId.rowsAt(cellLevel)) {
      throw ArgumentError.value(cell, 'cell', 'not a tile of level $cellLevel');
    }
    if (fullLevel < surroundingsLevel) {
      throw ArgumentError.value(fullLevel, 'fullLevel');
    }
    _addTiles();
  }

  TerrainAreaPlan.fine(FineGroundPart this.part)
    : cell = part.cell,
      fullLevel = FineGroundPart.fullLevel {
    if (cell.z != cellLevel || !part!.isValid) {
      throw ArgumentError.value(part, 'part');
    }
    _addTiles();
  }

  void _addTiles() {
    for (final tile in _groundTiles()) {
      final grid = GroundGrid(tile);
      final zoom = grid.sourceZoom;
      (_ground[zoom] ??= []).add(tile);
      (_sources[zoom] ??= {}).addAll(grid.sourcesRead);
      (_pictures[zoom] ??= {}).addAll(grid.sourcesCovering);
    }
  }

  static const int cellLevel = 9;
  static const int surroundingsLevel = 11;
  static const int standardLevel = 13;

  final GroundTileId cell;
  final int fullLevel;

  /// The rectangle of finer ground; null for a cell's own area.
  final FineGroundPart? part;

  final Map<int, List<GroundTileId>> _ground = {};
  final Map<int, Set<SourceTileId>> _sources = {};
  final Map<int, Set<SourceTileId>> _pictures = {};

  /// Every source tile, coarsest first and, within a zoom, near ones after
  /// one another. In this order the conversion can let go of heights early.
  late final List<SourceTileId> sources = [
    for (final zoom in _sources.keys.toList()..sort()) ..._sources[zoom]!,
  ];

  late final int groundCount = _ground.values.fold(0, (n, t) => n + t.length);

  /// The ground tiles that are made from the source tiles of [zoom].
  List<GroundTileId> groundFrom(int zoom) => _ground[zoom] ?? const [];

  /// Whether a picture is made of [source]. The tiles read only for the
  /// heights beyond an edge get none.
  bool hasPicture(SourceTileId source) =>
      _pictures[source.z]?.contains(source) ?? false;

  /// Coarsest first.
  Iterable<GroundTileId> _groundTiles() {
    if (part case final part?) {
      return [
        for (var z = FineGroundPart.unitLevel + 1; z <= fullLevel; z++)
          for (final tile in part.tiles) ..._descendants(tile, z),
      ];
    }
    final columns = GroundTileId.columnsAt(cellLevel);
    final rows = GroundTileId.rowsAt(cellLevel);
    final cells = {
      for (var y = cell.y - 1; y <= cell.y + 1; y++)
        if (y >= 0 && y < rows)
          for (var x = cell.x - 1; x <= cell.x + 1; x++)
            GroundTileId(cellLevel, x % columns, y),
    };
    final ancestors = {
      const GroundTileId(0, 0, 0),
      const GroundTileId(0, 1, 0),
    };
    for (var tile in cells) {
      while (tile.z > 0) {
        tile = tile.parent;
        ancestors.add(tile);
      }
    }
    return [
      ...ancestors.toList()..sort((a, b) => a.z.compareTo(b.z)),
      for (var z = cellLevel; z <= surroundingsLevel; z++)
        for (final c in cells) ..._descendants(c, z),
      for (var z = surroundingsLevel + 1; z <= fullLevel; z++)
        ..._descendants(cell, z),
    ];
  }

  static Iterable<GroundTileId> _descendants(GroundTileId tile, int z) sync* {
    final n = 1 << (z - tile.z);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        yield GroundTileId(z, tile.x * n + x, tile.y * n + y);
      }
    }
  }
}
