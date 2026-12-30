import 'dart:math' as math;

import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Tells which tiles there are in few rectangles, as the 3D engine wants it.
abstract final class TileRanges {
  /// For each level from 0, rectangles that together hold exactly [tiles].
  static List<List<GroundTileRange>> of(Set<GroundTileId> tiles) {
    final levels = <Map<int, List<int>>>[];
    for (final tile in tiles) {
      while (levels.length <= tile.z) {
        levels.add({});
      }
      (levels[tile.z][tile.y] ??= []).add(tile.x);
    }
    return [for (final rows in levels) _rectangles(rows)];
  }

  static List<GroundTileRange> _rectangles(Map<int, List<int>> columnsByRow) {
    final done = <GroundTileRange>[];
    // Rectangles that reach the row before, by their first and last column.
    var open = <(int, int), int>{};
    var previous = -1;
    void close(Iterable<MapEntry<(int, int), int>> ended) {
      for (final MapEntry(key: (startX, endX), value: startY) in ended) {
        done.add((startX: startX, startY: startY, endX: endX, endY: previous));
      }
    }

    for (final y in columnsByRow.keys.toList()..sort()) {
      final runs = _runs(columnsByRow[y]!..sort());
      final goesOn = y == previous + 1;
      final next = {for (final run in runs) run: goesOn ? open[run] ?? y : y};
      close(open.entries.where((e) => !goesOn || !next.containsKey(e.key)));
      open = next;
      previous = y;
    }
    close(open.entries);
    return done;
  }

  static List<(int, int)> _runs(List<int> sorted) {
    final runs = <(int, int)>[];
    for (final x in sorted) {
      if (runs.isNotEmpty && x <= runs.last.$2 + 1) {
        runs.last = (runs.last.$1, math.max(x, runs.last.$2));
      } else {
        runs.add((x, x));
      }
    }
    return runs;
  }
}
