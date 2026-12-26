import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/terrain/areas/terrain_network_gate.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';

/// Says what downloading [cells] takes and what the site learns, and starts
/// it once the caver agrees. Returns whether it was started.
Future<bool> offerTerrainDownload(
  BuildContext context,
  WidgetRef ref,
  Set<GroundTileId> cells,
) async {
  final downloads = ref.read(terrainAreaDownloadsProvider);
  final network = await ref.read(terrainNetworkGateProvider).current();
  if (network == TerrainNetwork.none) {
    SnackBarService.showWarning(LocServ.inst.t('terrain_problem_offline'));
    return false;
  }
  if (!context.mounted) return false;
  final mayCost = network == TerrainNetwork.ask;
  final agreed = await showDialog<bool>(
    context: context,
    builder: (_) =>
        TerrainDownloadDialog(areas: cells.length, mayCost: mayCost),
  );
  if (agreed != true) return false;
  downloads.start(cells, mayCost: mayCost);
  return true;
}

class TerrainDownloadDialog extends StatelessWidget {
  const TerrainDownloadDialog({
    required this.areas,
    required this.mayCost,
    super.key,
  });

  final int areas;

  /// Whether the network the phone is on may cost money.
  final bool mayCost;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    return AlertDialog(
      scrollable: true,
      title: Text(
        loc.plural('terrain_download_title', areas, {'count': '$areas'}),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Text(
            loc.t('terrain_download_sizes', {
              'download': TerrainAreaTexts.downloadSize(areas),
              'kept': TerrainAreaTexts.keptSize(areas),
            }),
          ),
          if (mayCost)
            Text(
              loc.t('terrain_download_mobile'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          Text(
            loc.t('terrain_download_privacy', {'site': TerrainSource.siteName}),
          ),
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
