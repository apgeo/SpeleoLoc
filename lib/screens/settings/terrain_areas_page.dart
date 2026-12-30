import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/screens/terrain/terrain_area_picker_page.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/format_bytes.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/name_order.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/terrain_areas/ground_wish_setting.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_credits_list.dart';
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

  Future<void> _delete(TerrainArea area, {required bool hasFiner}) async {
    final loc = LocServ.inst;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.t('terrain_areas_delete_title')),
        content: Text(
          [
            loc.t('terrain_areas_delete_message', {
              'area': TerrainAreaTexts.place(area.key.cell, area.key.part),
            }),
            if (hasFiner) loc.t('terrain_areas_delete_finer'),
          ].join('\n\n'),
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
    final downloads = ref.read(terrainAreaDownloadsProvider);
    if (area.key.part case final part?) {
      downloads.cancelPart(part);
    } else {
      downloads.cancelCell(area.key.cell, sourceId: area.key.sourceId);
    }
    try {
      await ref.read(terrainAreaStoreProvider).delete(area.key);
    } catch (e, st) {
      _log.warning('A terrain area was not deleted', e, st);
      SnackBarService.showError(loc.t('terrain_areas_delete_failed'));
    }
  }

  /// From where it came the first time, as far as that still has it.
  Future<void> _downloadAgain(TerrainArea area) => switch (area.key.part) {
    null => offerTerrainDownload(
      context,
      ref,
      {area.key.cell},
      wish: area.key.isFromService
          ? GroundWish.mapterhorn
          : GroundWish.silexgis,
      server: area.info?.origin?.server,
    ),
    final part => offerTerrainDownload(context, ref, const {}, parts: [part]),
  };

  /// Square by square, the finer ground after the square it lies in.
  static List<TerrainArea>? _inOrder(List<TerrainArea>? areas) {
    if (areas == null) return null;
    int rank(TerrainArea a) => a.key.part == null ? 0 : 1;
    return [...areas]..sort((a, b) {
      final (one, two) = (a.key.cell, b.key.cell);
      final by = one.x != two.x
          ? one.x - two.x
          : one.y != two.y
          ? one.y - two.y
          : rank(a) - rank(b);
      return by != 0 ? by : a.key.fileName.compareTo(b.key.fileName);
    });
  }

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final stored = ref.watch(terrainAreasProvider);
    final areas = _inOrder(stored.valueOrNull);
    final grounds =
        ref.watch(offeredGroundsProvider).valueOrNull ?? OfferedGrounds.unknown;
    final fromServer = areas?.any((a) => !a.key.isFromService) ?? false;
    final squares = areas?.where((a) => a.key.part == null).length ?? 0;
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
                            : loc.plural('terrain_areas_total', squares, {
                                'count': '$squares',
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
                      if (grounds.offered.isNotEmpty) const GroundWishSetting(),
                    ],
                  ),
                ),
                for (final area in areas)
                  _AreaTile(
                    key: ValueKey(area.key),
                    area: area,
                    // Named with their square, not with a part of it.
                    caves: area.key.part == null
                        ? _caves[area.key.cell] ?? const []
                        : const [],
                    source: area.key.isFromService
                        ? (fromServer ? TerrainSource.name : null)
                        : area.info?.origin?.serverName,
                    isOutOfDate: switch (area.info?.origin) {
                      null => false,
                      final origin => grounds.isOutOfDate(origin),
                    },
                    onDelete: () => unawaited(
                      _delete(
                        area,
                        hasFiner:
                            area.key.part == null &&
                            areas.any(
                              (a) =>
                                  a.key.part != null &&
                                  a.key.cell == area.key.cell &&
                                  a.key.sourceId == area.key.sourceId,
                            ),
                      ),
                    ),
                    onDownloadAgain: () => unawaited(_downloadAgain(area)),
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
    required this.source,
    required this.isOutOfDate,
    required this.onDelete,
    required this.onDownloadAgain,
    super.key,
  });

  /// So many caves are named; of the rest only the number is told.
  static const int _named = 3;

  final TerrainArea area;
  final List<String> caves;

  /// Where it was downloaded from, where that needs telling.
  final String? source;

  /// Its installation has other ground by now. It stays as good as it was.
  final bool isOutOfDate;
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
        info == null || info.damaged
            ? Icons.warning_amber
            : isOutOfDate
            ? Icons.update
            : area.key.part == null
            ? Icons.terrain
            : Icons.zoom_in,
      ),
      title: Text(TerrainAreaTexts.place(area.key.cell, area.key.part)),
      subtitle: Text(
        [
          if (area.key.part != null) loc.t('terrain_fine_name'),
          if (caves.length > _named)
            loc.t('terrain_areas_caves_more', {
              'names': names,
              'count': '${caves.length - _named}',
            })
          else if (caves.isNotEmpty)
            loc.t('terrain_areas_caves', {'names': names}),
          if (info == null)
            loc.t('terrain_areas_outdated')
          else if (area.isKnownEmpty)
            loc.t('terrain_fine_none_since', {
              'date': dateFormat.format(info.created.toLocal()),
            })
          else
            loc.t('terrain_areas_size_date', {
              'size': size,
              'date': dateFormat.format(info.created.toLocal()),
            }),
          if (source case final source?)
            loc.t('terrain_areas_from', {'source': source}),
          if (isOutOfDate) loc.t('terrain_areas_out_of_date'),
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
          TerrainCreditsList(credits: info.credits),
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
