import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/protected_caves/cave_guard.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_network_gate.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/state/ground_wish_notifier.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_source_dialog.dart';

/// Says what downloading [cells], and the finer ground of [parts], takes and
/// what the site learns, and starts it once the caver agrees. Returns the
/// squares that were started, or null when nothing was.
///
/// Where an installation of the caver offers ground too, one of the sources is
/// taken for all of it, as [wish] says or else the caver's setting; [server]
/// is the installation to look at first. Squares its ground does not reach are
/// left out then.
Future<Set<GroundTileId>?> offerTerrainDownload(
  BuildContext context,
  WidgetRef ref,
  Set<GroundTileId> cells, {
  List<FineGroundPart> parts = const [],
  GroundWish? wish,
  String? server,
}) async {
  final downloads = ref.read(terrainAreaDownloadsProvider);
  final wanted = wish == null
      ? ref.read(groundWishProvider.future)
      : Future.value(wish);
  // Finer ground comes from the open service only, and lies on its ground.
  final asker = parts.isEmpty && wish != GroundWish.mapterhorn
      ? ref.read(silexgisTerrainGroundsProvider.future)
      : null;
  final network = await ref.read(terrainNetworkGateProvider).current();
  if (network == TerrainNetwork.none) {
    SnackBarService.showWarning(LocServ.inst.t('terrain_problem_offline'));
    return null;
  }
  final guard = parts.isEmpty
      ? CaveGuard.none
      : await ref.read(caveGuardCheckProvider).ofEntrancesIn([
          for (final part in parts) TerrainRectangle.boundsOf(part),
        ]);
  final mayCost = network == TerrainNetwork.ask;
  final from = await wanted;
  final asksServers =
      from != GroundWish.mapterhorn &&
      (await (await asker)?.hasServer() ?? false);
  if (!context.mounted) return null;
  if (asksServers) {
    final choice = await showDialog<TerrainSourceChoice>(
      context: context,
      builder: (_) => TerrainSourceDialog(
        cells: cells,
        wish: from,
        server: server,
        mayCost: mayCost,
      ),
    );
    if (choice == null) return null;
    final offer = choice.offer;
    final started = offer?.cells ?? cells;
    downloads.start(
      started,
      ground: offer?.ground,
      replaced: offer?.replaced ?? const {},
      mayCost: mayCost,
    );
    return started;
  }
  final agreed = await showDialog<bool>(
    context: context,
    builder: (_) => TerrainDownloadDialog(
      areas: cells.length,
      parts: parts,
      mayCost: mayCost,
      guard: guard,
    ),
  );
  if (agreed != true) return null;
  downloads.start(cells, parts: parts, mayCost: mayCost);
  return cells;
}

/// What a download takes and tells about the caver, to be agreed to.
class TerrainDownloadDialog extends StatelessWidget {
  const TerrainDownloadDialog({
    required this.areas,
    required this.mayCost,
    this.parts = const [],
    this.ground,
    this.source = const [],
    this.onAgreed,
    this.guard = CaveGuard.none,
    super.key,
  });

  final int areas;

  /// Where finer ground is wanted.
  final List<FineGroundPart> parts;

  /// Of the caves whose entrance lies in [parts].
  final CaveGuard guard;

  /// Whether the network the phone is on may cost money.
  final bool mayCost;

  /// The ready-made ground it is copied from; null for the open service.
  final ServerGround? ground;

  /// On which source it is, before the rest.
  final List<Widget> source;

  /// Instead of closing with true.
  final VoidCallback? onAgreed;

  /// What the site that is asked learns.
  String get _privacy {
    final loc = LocServ.inst;
    return switch (ground) {
      final ground? when ground.isOnServer => loc.t('terrain_server_privacy', {
        'site': ground.siteName,
      }),
      final ground => loc.t('terrain_download_privacy', {
        'site': ground?.siteName ?? TerrainSource.siteName,
      }),
    };
  }

  String get _squareKilometres {
    var area = 0.0;
    for (final part in parts) {
      final km = TerrainRectangle.kilometres(TerrainRectangle.boundsOf(part));
      area += km.width * km.height;
    }
    return area.round().toString();
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final size = TerrainAreaSizes.sum([
      for (var i = 0; i < areas; i++)
        ground == null ? TerrainAreaSizes.cell : TerrainAreaSizes.serverCell,
      ...parts.map(TerrainAreaSizes.ofPart),
    ]);
    return AlertDialog(
      scrollable: true,
      title: Text(
        parts.isEmpty
            ? loc.plural('terrain_download_title', areas, {'count': '$areas'})
            : loc.t('terrain_fine_title'),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          ...source,
          Text(
            loc.t('terrain_download_sizes', {
              'download': TerrainAreaTexts.download(size),
              'kept': TerrainAreaTexts.kept(size),
            }),
          ),
          if (parts.isNotEmpty && areas > 0)
            Text(loc.t('terrain_fine_squares_too')),
          if (mayCost)
            Text(
              loc.t('terrain_download_mobile'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (parts.isEmpty)
            Text(_privacy)
          else ...[
            Text(
              loc.t('terrain_fine_privacy', {
                'site': TerrainSource.siteName,
                'area': _squareKilometres,
              }),
            ),
            Text(
              loc.t('terrain_fine_privacy_cave'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (guard != CaveGuard.none)
              Text(
                loc.t(
                  guard == CaveGuard.protected
                      ? 'terrain_fine_protected'
                      : 'terrain_fine_protection_unknown',
                ),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
          ],
          Text(loc.t('terrain_download_stay_open')),
        ],
      ),
      actions: [
        TextButton(
          // Without a value: what the route gives back is the caller's matter.
          onPressed: () => Navigator.pop(context),
          child: Text(loc.t('cancel')),
        ),
        FilledButton(
          onPressed: onAgreed ?? () => Navigator.pop(context, true),
          child: Text(loc.t('terrain_download')),
        ),
      ],
    );
  }
}
