import 'dart:math' as math;

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_files.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Ground of an installation that covers some of the squares asked for, or
/// may do so.
class GroundOffer {
  const GroundOffer(
    this.ground,
    this.cells, {
    this.replaced = const {},
    this.isChecked = true,
  });

  final ServerGround ground;

  /// Those of the squares it has anything of, once [isChecked]; until then
  /// all that were asked for.
  final Set<GroundTileId> cells;

  /// Copies of [cells] from other versions of the same ground. This takes
  /// their place. Those of the installation's other grounds stay, also when it
  /// has them no longer: nothing says that this one came in their stead, and
  /// they cannot be had again.
  final Set<TerrainAreaKey> replaced;

  /// Whether it is known which squares the ground has. If not, [check] finds
  /// out, once the caver has agreed to it.
  final bool isChecked;

  static final _log = AppLogger.of('GroundOffer');

  /// What the lists of tiles may take together before the caver has agreed to
  /// anything. A usual one has a few kilobytes.
  static const int _mostUnasked = 512 * 1024;
  static const int _mostUnaskedMobile = 64 * 1024;

  /// What the grounds have of [cells], the best first: that of the
  /// installation [server], if one is named; then those known to have some;
  /// then the one with the most of the squares; then the one the installation
  /// itself draws. A ground that cannot be asked is left out.
  ///
  /// Only installations are asked, which the caver signed in to. A ground
  /// that lies on another host stays unchecked: that host is to learn nothing
  /// before the caver has read its name. So does one whose list is too long
  /// to be fetched unasked, all the more where that costs money, as
  /// [mayCost] says.
  static Future<List<GroundOffer>> find(
    OfferedGrounds grounds,
    Set<GroundTileId> cells, {
    required ServerGroundDownloader downloader,
    required Iterable<TerrainArea> held,
    required DownloadCancel cancel,
    required bool mayCost,
    String? server,
  }) async {
    final asked = grounds.offered.where((ground) => ground.isOnServer).length;
    final mostBytes =
        (mayCost ? _mostUnaskedMobile : _mostUnasked) ~/ math.max(asked, 1);
    GroundOffer unchecked(ServerGround ground) => GroundOffer(
      ground,
      cells,
      replaced: _replacedBy(ground, cells, held),
      isChecked: false,
    );
    Future<GroundOffer?> offerOf(ServerGround ground) async {
      if (!ground.isOnServer) return unchecked(ground);
      try {
        return await check(
          ground,
          cells,
          downloader: downloader,
          held: held,
          cancel: cancel,
          mostBytes: mostBytes,
        );
      } on TerrainDownloadException catch (e) {
        if (e.problem == TerrainDownloadProblem.faulty) {
          return unchecked(ground);
        }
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
        rank(a, b, (offer) => offer.isChecked),
        b.cells.length - a.cells.length,
        rank(a, b, (offer) => offer.ground.isDrawn),
      ]) {
        if (by != 0) return by;
      }
      // The sort need not keep equals in order.
      return order[a]! - order[b]!;
    });
  }

  /// What [ground] has of [cells], as its host says now; null when that is
  /// nothing. Throws a [TerrainDownloadException] when it cannot be asked, a
  /// faulty one when its list of tiles is larger than [mostBytes].
  static Future<GroundOffer?> check(
    ServerGround ground,
    Set<GroundTileId> cells, {
    required ServerGroundDownloader downloader,
    required Iterable<TerrainArea> held,
    required DownloadCancel cancel,
    int mostBytes = ServerGroundFiles.mostManifestBytes,
  }) async {
    final covered = await downloader.covered(
      ground,
      cells,
      cancel,
      mostBytes: mostBytes,
    );
    if (covered.isEmpty) return null;
    return GroundOffer(
      ground,
      covered,
      replaced: _replacedBy(ground, covered, held),
    );
  }

  static Set<TerrainAreaKey> _replacedBy(
    ServerGround ground,
    Set<GroundTileId> cells,
    Iterable<TerrainArea> held,
  ) => {
    for (final area in held)
      if (cells.contains(area.key.cell))
        if (area.info?.origin case final origin?
            when origin.server == ground.origin.server &&
                origin.groundId == ground.origin.groundId &&
                origin.version != ground.origin.version)
          area.key,
  };
}
