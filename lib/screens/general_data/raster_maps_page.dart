import 'dart:async';
import 'dart:io';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
// fix import as bellow
// import 'package:speleoloc/screens/general_data/raster_map_form.dart';
import 'raster_map_form.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/icon_action_button.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/full_screen_image_viewer.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_thumbnail.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/utils/app_colors.dart';

class RasterMapsPage extends ConsumerStatefulWidget {
  const RasterMapsPage({super.key, required this.caveUuid});

  final Uuid caveUuid;

  @override
  ConsumerState<RasterMapsPage> createState() => _RasterMapsPageState();
}

class _RasterMapsPageState extends ConsumerState<RasterMapsPage>
    with AppBarMenuMixin<RasterMapsPage>, ProductTourMixin<RasterMapsPage> {
  @override
  String get tourId => 'raster_maps';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'add',
      titleLocKey: 'tour_raster_maps_add_title',
      bodyLocKey: 'tour_raster_maps_add_body',
    ),
    const TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_raster_maps_list_title',
      bodyLocKey: 'tour_raster_maps_list_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_raster_maps_menu_title',
      bodyLocKey: 'tour_raster_maps_menu_body',
    ),
  ];

  static final _log = AppLogger.of('RasterMapsPage');

  List<RasterMap> _rasterMaps = [];

  /// Where map pictures are stored, resolved once with the first load.
  String? _picturesDir;

  bool _changed = false;
  bool _reorderMode = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRasterMaps());
  }

  Future<void> _loadRasterMaps() async {
    final List<RasterMap> maps;
    try {
      maps = await ref
          .read(rasterMapRepositoryProvider)
          .getRasterMaps(widget.caveUuid);
      _picturesDir ??= (await getApplicationDocumentsDirectory()).path;
    } catch (e, st) {
      // An empty list would read as "no maps", which a failed read does
      // not know.
      _log.warning('reading the raster maps failed', e, st);
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _rasterMaps = maps;
      _loadFailed = false;
    });
  }

  Future<void> _deleteRasterMap(Uuid id) async {
    try {
      await ref.read(rasterMapRepositoryProvider).deleteRasterMap(id);
    } catch (e, st) {
      await _deleteFailed(e, st);
      return;
    }
    _changed = true;
    unawaited(_loadRasterMaps());
    if (mounted) {
      SnackBarService.showSuccess(LocServ.inst.t('raster_map_deleted'));
    }
  }

  Future<void> _forceDeleteRasterMap(Uuid id) async {
    try {
      await ref
          .read(definitionRepositoryProvider)
          .deleteAllDefinitionsForRasterMap(id);
      await ref.read(rasterMapRepositoryProvider).deleteRasterMap(id);
    } catch (e, st) {
      await _deleteFailed(e, st);
      return;
    }
    _changed = true;
    unawaited(_loadRasterMaps());
    if (mounted) {
      SnackBarService.showSuccess(LocServ.inst.t('raster_map_deleted'));
    }
  }

  /// The pins may already be gone when the map itself could not be deleted,
  /// so the list is read again rather than trusted.
  Future<void> _deleteFailed(Object e, StackTrace st) async {
    _log.warning('deleting the raster map failed', e, st);
    SnackBarService.showError(LocServ.inst.t('raster_map_delete_failed'));
    _changed = true;
    await _loadRasterMaps();
  }

  Future<void> _confirmDeleteRasterMap(Uuid id) async {
    final loc = LocServ.inst;
    final count = await ref
        .read(definitionRepositoryProvider)
        .countDefinitionsForRasterMap(id);
    final installation = await ref
        .read(silexgisServerPresenceProvider)
        .holdingInstallation(id);
    if (!mounted) return;
    final travels = installation == null
        ? ''
        : '\n\n${loc.t('silexgis_delete_travels', <String, String>{'server': installation})}';
    if (count > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(loc.t('confirm')),
          content: Text(
            loc.plural('raster_map_has_definitions', count, {
                  'count': '$count',
                }) +
                travels,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(loc.t('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: Text(loc.t('delete')),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        unawaited(_forceDeleteRasterMap(id));
      }
    } else {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(loc.t('confirm')),
          content: Text('${loc.t('delete')}?$travels'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(loc.t('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(loc.t('yes')),
            ),
          ],
        ),
      );
      if (confirmed == true) {
        unawaited(_deleteRasterMap(id));
      }
    }
  }

  Widget _thumbnail(RasterMap rm) {
    final dir = _picturesDir;
    if (dir == null) return const Icon(Icons.image);
    return RasterMapThumbnail(file: File('$dir/${rm.fileName}'));
  }

  void _viewImage(RasterMap rm) async {
    final directory = await getApplicationDocumentsDirectory();
    final filePath = '${directory.path}/${rm.fileName}';
    final file = File(filePath);
    if (!await file.exists()) {
      if (!mounted) return;
      _editRasterMap(rm);
      return;
    }
    if (!mounted) return;
    await FullScreenImageViewer.show(context, file, title: rm.title);
  }

  void _editRasterMap(RasterMap rm) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RasterMapForm(caveUuid: widget.caveUuid, rasterMap: rm),
      ),
    );
    if (result == true) {
      _changed = true;
      unawaited(_loadRasterMaps());
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        key: appMenuScaffoldKey,
        endDrawer: buildAppMenuEndDrawer(),
        appBar: AppBar(
          title: Text(LocServ.inst.t('raster_maps')),
          actions: [
            IconButton(
              key: tourKeys['add'],
              icon: const Icon(Icons.add),
              tooltip: LocServ.inst.t('add_raster_map'),
              onPressed: _reorderMode
                  ? null
                  : () async {
                      final result = await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) =>
                              RasterMapForm(caveUuid: widget.caveUuid),
                        ),
                      );
                      if (result == true) {
                        _changed = true;
                        unawaited(_loadRasterMaps());
                      }
                    },
            ),
            KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
          ],
        ),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── Compact toolbar ──────────────────────────────────────────
            Material(
              elevation: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: Row(
                  children: [
                    Text(
                      _reorderMode ? LocServ.inst.t('reorder_maps_hint') : '',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const Spacer(),
                    IconButton(
                      icon: Icon(
                        Icons.sort,
                        color: _reorderMode
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                      tooltip: _reorderMode
                          ? LocServ.inst.t('reorder_maps_done')
                          : LocServ.inst.t('reorder_maps'),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      onPressed: () =>
                          setState(() => _reorderMode = !_reorderMode),
                    ),
                  ],
                ),
              ),
            ),
            // ── List ─────────────────────────────────────────────────────
            Expanded(
              child: _loadFailed
                  ? LoadErrorView(onRetry: () => unawaited(_loadRasterMaps()))
                  : _reorderMode
                  ? _buildReorderableList()
                  : _buildNormalList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNormalList() {
    // Built lazily: only the rows on screen decode their thumbnails.
    return ListView.builder(
      key: tourKeys['list'],
      padding: const EdgeInsets.all(16.0),
      itemCount: _rasterMaps.length,
      itemBuilder: (context, index) {
        final rm = _rasterMaps[index];
        return Column(
          children: [
            ListTile(
              leading: SizedBox(width: 50, height: 50, child: _thumbnail(rm)),
              title: Text(rm.title),
              onTap: () => _viewImage(rm),
              hoverColor: AppColors.of(context).subtleFill,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconActionButton(
                    onPressed: () => _editRasterMap(rm),
                    icon: Icons.edit,
                    tooltip: LocServ.inst.t('edit_raster_map'),
                  ),
                  const SizedBox(width: 8),
                  IconActionButton(
                    onPressed: () => _confirmDeleteRasterMap(rm.uuid),
                    icon: Icons.delete,
                    tooltip: LocServ.inst.t('delete_raster_map'),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: AppColors.of(context).hairline),
          ],
        );
      },
    );
  }

  Widget _buildReorderableList() {
    return ReorderableListView.builder(
      key: tourKeys['list'],
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _rasterMaps.length,
      buildDefaultDragHandles: false,
      onReorderItem: (oldIndex, newIndex) async {
        setState(() {
          final item = _rasterMaps.removeAt(oldIndex);
          _rasterMaps.insert(newIndex, item);
        });
        _changed = true;
        try {
          await ref
              .read(rasterMapRepositoryProvider)
              .updateRasterMapOrder(_rasterMaps.map((rm) => rm.uuid).toList());
        } catch (e, st) {
          // The screen must not keep an order that was not stored.
          _log.warning('saving the raster map order failed', e, st);
          SnackBarService.showError(LocServ.inst.t('raster_map_order_failed'));
          await _loadRasterMaps();
        }
      },
      itemBuilder: (context, index) {
        final rm = _rasterMaps[index];
        return ReorderableDragStartListener(
          key: ValueKey(rm.uuid),
          index: index,
          child: Column(
            children: [
              ListTile(
                leading: SizedBox(width: 50, height: 50, child: _thumbnail(rm)),
                title: Text(rm.title),
                trailing: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Drag handle
                    Icon(Icons.drag_handle, color: Colors.grey),
                  ],
                ),
              ),
              Divider(height: 1, color: AppColors.of(context).hairline),
            ],
          ),
        );
      },
    );
  }
}
