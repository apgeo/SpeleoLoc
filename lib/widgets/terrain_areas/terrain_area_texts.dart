import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/localization.dart';

/// How terrain areas are put into words, the same on every screen.
abstract final class TerrainAreaTexts {
  /// A square has no name of its own, so it is told by where it lies:
  /// `45.35–45.70° N, 22.15–22.50° E`.
  static String cell(GroundTileId cell) => _place(TerrainGrid.boundsOf(cell));

  static String part(FineGroundPart part) =>
      _place(TerrainRectangle.boundsOf(part));

  /// Some of a cell, or all of it.
  static String place(GroundTileId cell, FineGroundPart? part) =>
      part == null ? TerrainAreaTexts.cell(cell) : TerrainAreaTexts.part(part);

  static String _place(GeoBounds b) {
    return '${_range(b.south, b.north, 'N', 'S')}, '
        '${_range(b.west, b.east, 'E', 'W')}';
  }

  static String _range(double from, double to, String above, String below) {
    // No cell crosses the equator or the prime meridian: both are grid lines.
    final negative = from < 0;
    final low = (negative ? -to : from).toStringAsFixed(2);
    final high = (negative ? -from : to).toStringAsFixed(2);
    return '$low–$high° ${negative ? below : above}';
  }

  static String downloadSize(int areas) => download(_cells(areas));

  static String keptSize(int areas) => kept(_cells(areas));

  static TerrainSize _cells(int areas) =>
      TerrainAreaSizes.sum(List.filled(areas, TerrainAreaSizes.cell));

  static String download(TerrainSize size) =>
      _megabytes(size.minDownloadMb, size.maxDownloadMb);

  static String kept(TerrainSize size) =>
      _megabytes(size.minKeptMb, size.maxKeptMb);

  static String _megabytes(int min, int max) =>
      LocServ.inst.t('terrain_size_range', {'min': '$min', 'max': '$max'});

  static String problem(TerrainDownloadProblem problem) =>
      LocServ.inst.t(switch (problem) {
        TerrainDownloadProblem.offline => 'terrain_problem_offline',
        TerrainDownloadProblem.needsWifi => 'terrain_problem_needs_wifi',
        TerrainDownloadProblem.busy => 'terrain_problem_busy',
        TerrainDownloadProblem.service => 'terrain_problem_service',
        TerrainDownloadProblem.damaged => 'terrain_problem_damaged',
        TerrainDownloadProblem.faulty => 'terrain_problem_faulty',
        TerrainDownloadProblem.lessThanKept => 'terrain_problem_less',
        TerrainDownloadProblem.diskFull => 'terrain_problem_disk_full',
        TerrainDownloadProblem.groundGone => 'terrain_problem_ground_gone',
        TerrainDownloadProblem.storage ||
        TerrainDownloadProblem.cancelled => 'terrain_problem_storage',
      });
}
