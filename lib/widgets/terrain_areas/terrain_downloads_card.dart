import 'dart:async';

import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/terrain/areas/ground_wish.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_area_texts.dart';
import 'package:speleoloc/widgets/terrain_areas/terrain_download_dialog.dart';

/// The ground downloads under way, together and one by one. Takes no room
/// when there are none.
class TerrainDownloadsCard extends ConsumerWidget {
  const TerrainDownloadsCard({super.key, this.maxListHeight = 200});

  /// The list of areas scrolls within this height.
  final double maxListHeight;

  /// Each from where it was asked for, one source after another.
  static Future<void> _retry(
    BuildContext context,
    WidgetRef ref,
    List<TerrainAreaDownload> failed,
  ) async {
    final bySource = groupBy(failed, (item) => item.sourceId);
    for (final items in bySource.values) {
      if (!context.mounted) return;
      final ground = items.first.ground;
      await offerTerrainDownload(
        context,
        ref,
        {
          for (final item in items)
            if (item.part == null) item.cell,
        },
        parts: [for (final item in items) ?item.part],
        wish: ground == null ? GroundWish.mapterhorn : GroundWish.silexgis,
        server: ground?.origin.server,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(terrainAreaDownloadsProvider);
    final items = downloads.items;
    if (items.isEmpty) return const SizedBox.shrink();
    final loc = LocServ.inst;
    final pending = items.any((item) => item.isPending);
    final done = items
        .where((item) => item.state == TerrainDownloadState.done)
        .length;
    final failed = [
      for (final item in items)
        if (item.state == TerrainDownloadState.failed) item,
    ];
    return Card(
      margin: const EdgeInsets.all(8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              loc.t(
                pending
                    ? 'terrain_download_progress'
                    : 'terrain_download_finished',
                {'done': '$done', 'count': '${items.length}'},
              ),
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (pending) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: downloads.progress),
            ],
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxListHeight),
              child: ListView(
                shrinkWrap: true,
                primary: false,
                children: [
                  for (final item in items)
                    _DownloadTile(
                      item: item,
                      onCancel: () => downloads.cancel(item),
                    ),
                ],
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                if (pending)
                  TextButton(
                    onPressed: downloads.cancelAll,
                    child: Text(loc.t('terrain_download_cancel_all')),
                  )
                else ...[
                  TextButton(
                    onPressed: downloads.clear,
                    child: Text(loc.t('close')),
                  ),
                  if (failed.isNotEmpty)
                    TextButton(
                      onPressed: () => unawaited(_retry(context, ref, failed)),
                      child: Text(loc.t('retry')),
                    ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadTile extends StatelessWidget {
  const _DownloadTile({required this.item, required this.onCancel});

  final TerrainAreaDownload item;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final loc = LocServ.inst;
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(
        [
          TerrainAreaTexts.place(item.cell, item.part),
          if (item.part != null) loc.t('terrain_fine_name'),
          if (item.ground case final ground?)
            loc.t('terrain_areas_from', {'source': ground.origin.serverName}),
        ].join('\n'),
      ),
      subtitle: switch (item.state) {
        TerrainDownloadState.waiting => Text(loc.t('terrain_download_waiting')),
        TerrainDownloadState.running => LinearProgressIndicator(
          value: item.progress,
        ),
        TerrainDownloadState.done => Text(
          loc.t(
            item.foundNothing ? 'terrain_fine_none' : 'terrain_download_done',
          ),
        ),
        TerrainDownloadState.failed => Text(
          TerrainAreaTexts.problem(item.problem!),
          style: TextStyle(color: scheme.error),
        ),
      },
      trailing: switch (item.state) {
        TerrainDownloadState.waiting ||
        TerrainDownloadState.running => IconButton(
          icon: const Icon(Icons.close),
          tooltip: loc.t('terrain_download_cancel'),
          onPressed: onCancel,
        ),
        TerrainDownloadState.done =>
          item.foundNothing
              ? const Icon(Icons.info_outline)
              : Icon(Icons.check, color: scheme.primary),
        TerrainDownloadState.failed => Icon(
          Icons.error_outline,
          color: scheme.error,
        ),
      },
    );
  }
}
