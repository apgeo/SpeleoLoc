import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Ground of an installation that covers some of the squares asked for.
class GroundOffer {
  const GroundOffer(this.ground, this.cells, {this.replaced = const {}});

  final ServerGround ground;

  /// Those of the squares it has anything of.
  final Set<GroundTileId> cells;

  /// Copies of [cells] from other versions of the same ground. This takes
  /// their place. Those of the installation's other grounds stay, also when it
  /// has them no longer: nothing says that this one came in their stead, and
  /// they cannot be had again.
  final Set<TerrainAreaKey> replaced;

  static final _log = AppLogger.of('GroundOffer');

  /// What the grounds have of [cells], the best first: that of the
  /// installation [server], if one is named; then the one with the most of
  /// the squares; then the one the installation itself draws. A ground that
  /// cannot be asked is left out.
  static Future<List<GroundOffer>> find(
    OfferedGrounds grounds,
    Set<GroundTileId> cells, {
    required ServerGroundDownloader downloader,
    required Iterable<TerrainArea> held,
    required DownloadCancel cancel,
    String? server,
  }) async {
    Future<GroundOffer?> offerOf(ServerGround ground) async {
      try {
        final covered = await downloader.covered(ground, cells, cancel);
        if (covered.isEmpty) return null;
        return GroundOffer(
          ground,
          covered,
          replaced: {
            for (final area in held)
              if (covered.contains(area.key.cell))
                if (area.info?.origin case final origin?
                    when origin.server == ground.origin.server &&
                        origin.groundId == ground.origin.groundId &&
                        origin.version != ground.origin.version)
                  area.key,
          },
        );
      } on TerrainDownloadException catch (e) {
        _log.info('the tiles of a ground could not be listed: $e');
        return null;
      }
    }

    final offers = [
      ...(await Future.wait(grounds.offered.map(offerOf))).nonNulls,
    ];
    final order = {for (final (i, offer) in offers.indexed) offer: i};
    int rank(GroundOffer a, GroundOffer b, bool Function(GroundOffer) first) =>
        (first(b) ? 1 : 0) - (first(a) ? 1 : 0);
    return offers..sort((a, b) {
      for (final by in [
        rank(a, b, (offer) => offer.ground.origin.server == server),
        b.cells.length - a.cells.length,
        rank(a, b, (offer) => offer.ground.isDrawn),
      ]) {
        if (by != 0) return by;
      }
      // The sort need not keep equals in order.
      return order[a]! - order[b]!;
    });
  }
}
