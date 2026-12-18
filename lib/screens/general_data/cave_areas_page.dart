import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_area_title_clash_exception.dart';
import 'package:speleoloc/screens/general_data/cave_area_dialog.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

class CaveAreasPage extends ConsumerStatefulWidget {
  const CaveAreasPage({super.key, required this.caveUuid});

  final Uuid caveUuid;

  @override
  ConsumerState<CaveAreasPage> createState() => _CaveAreasPageState();
}

class _CaveAreasPageState extends ConsumerState<CaveAreasPage>
    with AppBarMenuMixin<CaveAreasPage>, ProductTourMixin<CaveAreasPage> {
  @override
  String get tourId => 'cave_areas';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'add',
      titleLocKey: 'tour_cave_areas_add_title',
      bodyLocKey: 'tour_cave_areas_add_body',
    ),
    const TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_cave_areas_list_title',
      bodyLocKey: 'tour_cave_areas_list_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_cave_areas_menu_title',
      bodyLocKey: 'tour_cave_areas_menu_body',
    ),
  ];

  List<CaveArea> _areas = [];
  bool _changed = false;
  bool _loaded = false;
  bool _loadFailed = false;

  static final _log = AppLogger.of('CaveAreasPage');

  @override
  void initState() {
    super.initState();
    unawaited(_loadAreas());
  }

  Future<void> _loadAreas() async {
    final List<CaveArea> areas;
    try {
      areas = await ref
          .read(caveRepositoryProvider)
          .getCaveAreas(widget.caveUuid);
    } catch (e, st) {
      // An empty list would read as "no areas", which a failed read does
      // not know.
      _log.warning('reading the cave areas failed', e, st);
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loaded = true;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _areas = areas;
      _loadFailed = false;
      _loaded = true;
    });
  }

  Future<void> _showAddEditDialog({CaveArea? existing}) async {
    final result = await CaveAreaDialog.show(
      context,
      caveUuid: widget.caveUuid,
      existing: existing,
    );

    if (result == true) {
      _changed = true;
      unawaited(_loadAreas());
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(LocServ.inst.t('area_saved'))));
    }
  }

  Future<void> _confirmDelete(CaveArea area) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(LocServ.inst.t('delete_area_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(LocServ.inst.t('yes')),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        await ref.read(caveRepositoryProvider).deleteCaveArea(area);
      } on CaveAreaTitleClashException catch (e) {
        SnackBarService.showError(
          LocServ.inst.t('delete_area_place_title_taken', {
            'title': e.placeTitle,
          }),
        );
        return;
      } on Exception {
        SnackBarService.showError(LocServ.inst.t('delete_area_failed'));
        return;
      }
      _changed = true;
      unawaited(_loadAreas());
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(LocServ.inst.t('area_deleted'))));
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
          title: Text(LocServ.inst.t('manage_cave_areas')),
          actions: [
            IconButton(
              key: tourKeys['add'],
              onPressed: _loaded && !_loadFailed
                  ? () => _showAddEditDialog()
                  : null,
              icon: const Icon(Icons.add),
            ),
            KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
          ],
        ),
        body: !_loaded
            ? const Center(child: CircularProgressIndicator())
            : _loadFailed
            ? LoadErrorView(onRetry: () => unawaited(_loadAreas()))
            : ListView.separated(
                key: tourKeys['list'],
                itemCount: _areas.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final area = _areas[index];
                  return ListTile(
                    title: Text(area.title),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: () => _showAddEditDialog(existing: area),
                          icon: const Icon(Icons.edit),
                          tooltip: LocServ.inst.t('edit'),
                        ),
                        IconButton(
                          onPressed: () => _confirmDelete(area),
                          icon: const Icon(Icons.delete),
                          tooltip: LocServ.inst.t('delete'),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
