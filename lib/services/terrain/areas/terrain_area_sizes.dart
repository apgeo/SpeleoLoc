import 'dart:math' as math;

import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';

/// What some ground takes, in megabytes. How steep it is decides, and that is
/// not known beforehand, so only the range can be told.
typedef TerrainSize = ({
  int minDownloadMb,
  int maxDownloadMb,
  int minKeptMb,
  int maxKeptMb,
});

abstract final class TerrainAreaSizes {
  /// The ground of one cell, as measured from the plains to the high
  /// mountains.
  static const TerrainSize cell = (
    minDownloadMb: 7,
    maxDownloadMb: 14,
    minKeptMb: 2,
    maxKeptMb: 17,
  );

  /// The same from an installation of SilexGIS, whose tiles come unpacked.
  /// Its ground is made by other means than the app's own; measured on one.
  static const TerrainSize serverCell = (
    minDownloadMb: 2,
    maxDownloadMb: 15,
    minKeptMb: 1,
    maxKeptMb: 11,
  );

  /// What a server's cell may come to before it is given up. Ground made more
  /// closely than the one measured may take more than the caver was told, but
  /// not as much as a server could send.
  static const int mostServerCellBytes = 45 * 1024 * 1024;

  /// Kilobytes of one height tile fetched, and of what one unit of finer
  /// ground keeps. In high mountains 160 and 620 were measured, which leaves
  /// some room above; the lower ends are judged from the cells of plain.
  static const int _minTileKb = 60, _maxTileKb = 210;
  static const int _minUnitKb = 100, _maxUnitKb = 800;

  /// Finer ground of [part].
  static TerrainSize ofPart(FineGroundPart part) {
    final tiles =
        _sourceTiles(part, FineGroundPart.unitLevel + 1) +
        _sourceTiles(part, FineGroundPart.fullLevel);
    final units = part.columns * part.rows;
    return (
      minDownloadMb: _megabytes(tiles * _minTileKb),
      maxDownloadMb: _megabytes(tiles * _maxTileKb),
      minKeptMb: _megabytes(units * _minUnitKb),
      maxKeptMb: _megabytes(units * _maxUnitKb),
    );
  }

  static TerrainSize sum(Iterable<TerrainSize> sizes) => sizes.fold(
    (minDownloadMb: 0, maxDownloadMb: 0, minKeptMb: 0, maxKeptMb: 0),
    (a, b) => (
      minDownloadMb: a.minDownloadMb + b.minDownloadMb,
      maxDownloadMb: a.maxDownloadMb + b.maxDownloadMb,
      minKeptMb: a.minKeptMb + b.minKeptMb,
      maxKeptMb: a.maxKeptMb + b.maxKeptMb,
    ),
  );

  static int _megabytes(int kilobytes) =>
      math.max(1, (kilobytes / 1000).ceil());

  /// How many height tiles the ground of [level] over [part] is made from:
  /// those under it and, as the slope at its edge needs, those next to it.
  static int _sourceTiles(FineGroundPart part, int level) {
    final zoom = GroundGrid.sourceZoomOf(level);
    // As wide as the unit, or twice that.
    final shift = FineGroundPart.unitLevel + 1 - zoom;
    final columns = (part.endX >> shift) - (part.startX >> shift) + 3;
    const step = 180 / (1 << FineGroundPart.unitLevel);
    double row(int y) {
      final s = math.sin((y * step - 90) * math.pi / 180);
      return (0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi)) * (1 << zoom);
    }

    final rows = row(part.startY).floor() - row(part.endY + 1).floor() + 1;
    return columns * rows;
  }
}

extension TerrainSizeNeeds on TerrainSize {
  /// What must be free before it is begun: what is fetched is kept until the
  /// ground is finished, and a phone needs some room left over.
  int get neededBytes => (maxDownloadMb + maxKeptMb + 30) * 1024 * 1024;
}
