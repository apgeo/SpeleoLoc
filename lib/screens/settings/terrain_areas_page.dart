import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/screens/terrain/terrain_area_picker_page.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/format_bytes.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/name_order.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_downloads_card.dart';

/// The ground kept on this phone for the 3D terrain view: what there is,
/// what it takes, whose it is, and deleting it. More is chosen on a map.
class TerrainAreasPage extends ConsumerStatefulWidget {
  const TerrainAreasPage({super.key});

  @override
  ConsumerState<TerrainAreasPage> createState() => _TerrainAreasPageState();
}

class _TerrainAreasPageState extends ConsumerState<TerrainAreasPage> {
  static final _log = AppLogger.of('TerrainAreasPage');

  /// Which caves lie in a square, by name: what tells a caver one square
  /// from another.
  Map<GroundTileId, List<String>> _caves = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadCaves());
  }

  Future<void> _loadCaves() async {
    try {
      final (places, caves) = await (
        ref.read(cavePlaceRepositoryProvider).getCavePlacesWithCoordinates(),
        ref.read(caveRepositoryProvider).getCaves(),
      ).wait;
      final titles = {for (final cave in caves) cave.uuid: cave.title};
      final names = <GroundTileId, Set<String>>{};
      for (final place in places) {
        final cell = TerrainGrid.cellAt(place.latitude!, place.longitude!);
        final title = titles[place.caveUuid];
        if (cell != null && title != null) (names[cell] ??= {}).add(title);
      }
      if (!mounted) return;
      setState(() {
        _caves = {
          for (final MapEntry(:key, :value) in names.entries)
            key: value.toList()..sort(compareNames),
        };
      });
    } catch (e, st) {
      // The squares are still told by where they lie.
      _log.warning('The caves of the terrain areas were not read', e, st);
    }
  }

  void _openMap() => unawaited(
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => const TerrainAreaPickerPage()),
    ),
  );

  Future<void> _delete(TerrainArea area) async {
    final loc = LocServ.inst;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.t('terrain_areas_delete_title')),
        content: Text(
          loc.t('terrain_areas_delete_message', {
            'area': TerrainAreaTexts.cell(area.key.cell),
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.t('cancel')),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(loc.t('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    ref.read(terrainAreaDownloadsProvider).cancelCell(area.key.cell);
    try {
      await ref.read(terrainAreaStoreProvider).delete(area.key);
    } catch (e, st) {
      _log.warning('A terrain area was not deleted', e, st);
      SnackBarService.showError(loc.t('terrain_areas_delete_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final stored = ref.watch(terrainAreasProvider);
    final areas = stored.valueOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(loc.t('settings_terrain_areas'))),
      body: areas == null
          ? stored.hasError
                ? LoadErrorView(
                    onRetry: () => ref.invalidate(terrainAreasProvider),
                  )
                : const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                const TerrainDownloadsCard(),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 12,
                    children: [
                      Text(
                        areas.isEmpty
                            ? loc.t('terrain_areas_empty')
                            : loc.plural('terrain_areas_total', areas.length, {
                                'count': '${areas.length}',
                                'size': formatByteSize(
                                  areas.fold(0, (sum, a) => sum + a.sizeBytes),
                                ),
                              }),
                      ),
                      FilledButton.icon(
                        onPressed: _openMap,
                        icon: const Icon(Icons.map_outlined),
                        label: Text(loc.t('terrain_areas_choose')),
                      ),
                    ],
                  ),
                ),
                for (final area in areas)
                  _AreaTile(
                    key: ValueKey(area.key),
                    area: area,
                    caves: _caves[area.key.cell] ?? const [],
                    onDelete: () => unawaited(_delete(area)),
                    onDownloadAgain: () => unawaited(
                      offerTerrainDownload(context, ref, {area.key.cell}),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _AreaTile extends StatelessWidget {
  const _AreaTile({
    required this.area,
    required this.caves,
    required this.onDelete,
    required this.onDownloadAgain,
    super.key,
  });

  /// So many caves are named; of the rest only the number is told.
  static const int _named = 3;

  final TerrainArea area;
  final List<String> caves;
  final VoidCallback onDelete;
  final VoidCallback onDownloadAgain;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final info = area.info;
    final size = formatByteSize(area.sizeBytes);
    final names = caves.take(_named).join(', ');
    return ExpansionTile(
      leading: Icon(
        info == null || info.damaged ? Icons.warning_amber : Icons.terrain,
      ),
      title: Text(TerrainAreaTexts.cell(area.key.cell)),
      subtitle: Text(
        [
          if (caves.length > _named)
            loc.t('terrain_areas_caves_more', {
              'names': names,
              'count': '${caves.length - _named}',
            })
          else if (caves.isNotEmpty)
            loc.t('terrain_areas_caves', {'names': names}),
          if (info == null)
            loc.t('terrain_areas_outdated')
          else
            loc.t('terrain_areas_size_date', {
              'size': size,
              'date': dateFormat.format(info.created.toLocal()),
            }),
          if (info != null && info.damaged) loc.t('terrain_areas_damaged'),
        ].join('\n'),
      ),
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      children: [
        if (info != null) ...[
          Text(
            loc.t('terrain_areas_credits'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final credit in info.credits)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: SelectableText(
                [
                  credit.text,
                  if (credit.licence case final licence?)
                    loc.t('terrain_areas_licence', {'licence': licence}),
                  ?credit.link,
                ].join('\n'),
              ),
            ),
        ],
        Wrap(
          alignment: WrapAlignment.end,
          children: [
            TextButton.icon(
              onPressed: onDownloadAgain,
              icon: const Icon(Icons.refresh),
              label: Text(loc.t('terrain_areas_download_again')),
            ),
            TextButton.icon(
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline),
              label: Text(loc.t('terrain_areas_delete')),
            ),
          ],
        ),
      ],
    );
  }
}
