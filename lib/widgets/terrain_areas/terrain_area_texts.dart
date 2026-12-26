import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/localization.dart';

/// How terrain areas are put into words, the same on every screen.
abstract final class TerrainAreaTexts {
  /// A square has no name of its own, so it is told by where it lies:
  /// `45.35–45.70° N, 22.15–22.50° E`.
  static String cell(GroundTileId cell) {
    final b = TerrainGrid.boundsOf(cell);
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

  static String downloadSize(int areas) => _megabytes(
    areas * TerrainAreaSizes.minDownloadMb,
    areas * TerrainAreaSizes.maxDownloadMb,
  );

  static String keptSize(int areas) => _megabytes(
    areas * TerrainAreaSizes.minKeptMb,
    areas * TerrainAreaSizes.maxKeptMb,
  );

  static String _megabytes(int min, int max) =>
      LocServ.inst.t('terrain_size_range', {'min': '$min', 'max': '$max'});

  static String problem(TerrainDownloadProblem problem) =>
      LocServ.inst.t(switch (problem) {
        TerrainDownloadProblem.offline => 'terrain_problem_offline',
        TerrainDownloadProblem.needsWifi => 'terrain_problem_needs_wifi',
        TerrainDownloadProblem.busy => 'terrain_problem_busy',
        TerrainDownloadProblem.service => 'terrain_problem_service',
        TerrainDownloadProblem.damaged => 'terrain_problem_damaged',
        TerrainDownloadProblem.diskFull => 'terrain_problem_disk_full',
        TerrainDownloadProblem.storage ||
        TerrainDownloadProblem.cancelled => 'terrain_problem_storage',
      });
}
