import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/protected_caves/cave_guard.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_network_gate.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';

/// Says what downloading [cells], and the finer ground of [parts], takes and
/// what the site learns, and starts it once the caver agrees. Returns whether
/// it was started.
Future<bool> offerTerrainDownload(
  BuildContext context,
  WidgetRef ref,
  Set<GroundTileId> cells, {
  List<FineGroundPart> parts = const [],
}) async {
  final downloads = ref.read(terrainAreaDownloadsProvider);
  final network = await ref.read(terrainNetworkGateProvider).current();
  if (network == TerrainNetwork.none) {
    SnackBarService.showWarning(LocServ.inst.t('terrain_problem_offline'));
    return false;
  }
  final guard = parts.isEmpty
      ? CaveGuard.none
      : await ref.read(caveGuardCheckProvider).ofEntrancesIn([
          for (final part in parts) TerrainRectangle.boundsOf(part),
        ]);
  if (!context.mounted) return false;
  final mayCost = network == TerrainNetwork.ask;
  final agreed = await showDialog<bool>(
    context: context,
    builder: (_) => TerrainDownloadDialog(
      areas: cells.length,
      parts: parts,
      mayCost: mayCost,
      guard: guard,
    ),
  );
  if (agreed != true) return false;
  downloads.start(cells, parts: parts, mayCost: mayCost);
  return true;
}

class TerrainDownloadDialog extends StatelessWidget {
  const TerrainDownloadDialog({
    required this.areas,
    required this.mayCost,
    this.parts = const [],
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
      for (var i = 0; i < areas; i++) TerrainAreaSizes.cell,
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
            Text(
              loc.t('terrain_download_privacy', {
                'site': TerrainSource.siteName,
              }),
            )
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
          onPressed: () => Navigator.pop(context, false),
          child: Text(loc.t('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(loc.t('terrain_download')),
        ),
      ],
    );
  }
}
