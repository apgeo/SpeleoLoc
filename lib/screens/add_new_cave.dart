import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/general_data/surface_areas_page.dart';
import 'package:speleoloc/screens/geofeature_documents_page.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/services/documents_controller.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/inline_load_retry.dart';
import 'package:speleoloc/widgets/place_code_batch_ui.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_runner.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

class CaveFormPage extends ConsumerStatefulWidget {
  final Cave? cave; // if provided, we're editing

  const CaveFormPage({super.key, this.cave});

  @override
  ConsumerState<CaveFormPage> createState() => _CaveFormPageState();
}

class _CaveFormPageState extends ConsumerState<CaveFormPage>
    with AppBarMenuMixin<CaveFormPage>, ProductTourMixin<CaveFormPage> {
  @override
  String get tourId => 'add_new_cave';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'title_field',
      titleLocKey: 'tour_add_new_cave_title_field_title',
      bodyLocKey: 'tour_add_new_cave_title_field_body',
    ),
    const TourStepDef(
      keyId: 'desc_field',
      titleLocKey: 'tour_add_new_cave_desc_field_title',
      bodyLocKey: 'tour_add_new_cave_desc_field_body',
    ),
    const TourStepDef(
      keyId: 'area_dropdown',
      titleLocKey: 'tour_add_new_cave_area_dropdown_title',
      bodyLocKey: 'tour_add_new_cave_area_dropdown_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_add_new_cave_menu_title',
      bodyLocKey: 'tour_add_new_cave_menu_body',
    ),
  ];

  @override
  List<AppMenuItem> get screenMenuItems => [
    if (widget.cave != null)
      AppMenuItem(
        value: 'generate_codes',
        icon: Icons.auto_awesome,
        label: LocServ.inst.t('generate_codes'),
      ),
  ];

  @override
  void onScreenMenuItemSelected(String value) async {
    if (value == 'generate_codes' && widget.cave != null) {
      await PlaceCodeBatchUi.run(
        context,
        runner: ref.read(placeCodeBatchRunnerProvider),
        scope: PerCaveScope(widget.cave!.uuid),
        confirmTitle: LocServ.inst.t('generate_codes'),
        confirmBody: LocServ.inst.t('generate_codes_confirm_cave'),
      );
    }
  }

  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _caveLocalIndexController = TextEditingController();
  bool _saving = false;
  Uuid? _createdCaveUuid;

  List<SurfaceArea> _surfaceAreas = [];
  bool _surfaceAreasLoaded = false;
  bool _surfaceAreasFailed = false;
  Uuid? _selectedSurfaceAreaId;

  @override
  void initState() {
    super.initState();
    if (widget.cave != null) {
      _titleController.text = widget.cave!.title;
      _descriptionController.text = widget.cave!.description ?? '';
      _caveLocalIndexController.text = widget.cave!.caveLocalIndex ?? '';
      _selectedSurfaceAreaId = widget.cave!.surfaceAreaUuid;
    }
    unawaited(_loadSurfaceAreas());
  }

  Future<void> _loadSurfaceAreas() async {
    final List<SurfaceArea> areas;
    try {
      areas = await ref.read(caveRepositoryProvider).getSurfaceAreas();
    } catch (e, st) {
      // The cave keeps the area it has: nothing here writes the area until
      // the caver picks one, and a list that failed to load offers none.
      log.warning('reading the surface areas failed', e, st);
      if (mounted) setState(() => _surfaceAreasFailed = true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _surfaceAreas = areas;
      _surfaceAreasLoaded = true;
      _surfaceAreasFailed = false;
    });
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _caveLocalIndexController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final desc = _descriptionController.text.trim().isEmpty
          ? null
          : _descriptionController.text.trim();
      final localIdx = _caveLocalIndexController.text.trim().isEmpty
          ? null
          : _caveLocalIndexController.text.trim();
      if (widget.cave != null) {
        await ref
            .read(caveRepositoryProvider)
            .updateCave(
              widget.cave!.uuid,
              _titleController.text.trim(),
              surfaceAreaUuid: _selectedSurfaceAreaId,
              description: desc,
              caveLocalIndex: localIdx,
            );
        if (mounted) Navigator.pop(context, widget.cave!.uuid);
      } else {
        final caves = ref.read(caveRepositoryProvider);
        var id = _createdCaveUuid;
        if (id == null) {
          id = await caves.addCave(
            _titleController.text.trim(),
            surfaceAreaUuid: _selectedSurfaceAreaId,
            description: desc,
            caveLocalIndex: localIdx,
          );
          _createdCaveUuid = id;
        } else {
          // The cave was written before the entrance place failed. Adding it
          // again would duplicate it or collide with its own title, so the
          // retry carries the form's current values onto the same row.
          await caves.updateCave(
            id,
            _titleController.text.trim(),
            surfaceAreaUuid: _selectedSurfaceAreaId,
            description: desc,
            caveLocalIndex: localIdx,
          );
        }
        // Auto-add entrance cave place if setting is enabled (default: true)
        final autoAdd = await SettingsHelper.loadStringConfig(
          autoAddEntrancePlaceKey,
          'true',
        );
        if (autoAdd == 'true') {
          await ref
              .read(cavePlaceRepositoryProvider)
              .addCavePlace(
                id,
                LocServ.inst.t('entrance'),
                isEntrance: true,
                isMainEntrance: true,
              );
        }
        if (mounted) Navigator.pop(context, id);
      }
    } catch (e, st) {
      log.severe('_save error', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('cave_save_failed'));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.cave != null;
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEditing
                  ? LocServ.inst.t('edit_cave')
                  : LocServ.inst.t('add_new_cave'),
              style: const TextStyle(fontSize: 16),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            if (isEditing)
              Text(
                widget.cave!.title,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        actions: [
          // Documents button – only for existing (saved) caves; an unsaved
          // cave has no uuid to link documentation files against.
          if (isEditing)
            IconButton(
              icon: const Icon(Icons.folder_open),
              tooltip: LocServ.inst.t('open_documents'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GeofeatureDocumentsPage(
                      source: DocumentsSource.cave(
                        caveUuid: widget.cave!.uuid,
                        caveTitle: widget.cave!.title,
                      ),
                    ),
                  ),
                );
              },
            ),
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      // Scrollable because the form is taller than a landscape phone, and
      // than any phone once the keyboard takes half the screen.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              TextFormField(
                key: tourKeys['title_field'],
                controller: _titleController,
                decoration: InputDecoration(
                  labelText: LocServ.inst.t('cave_title'),
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? LocServ.inst.t('title_required')
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: tourKeys['desc_field'],
                controller: _descriptionController,
                decoration: InputDecoration(
                  labelText: LocServ.inst.t('description'),
                ),
                maxLines: 3,
              ),
              const SizedBox(height: 10),
              Row(
                key: tourKeys['area_dropdown'],
                children: [
                  Expanded(
                    child: _surfaceAreasFailed
                        ? InlineLoadRetry(
                            onRetry: () => unawaited(_loadSurfaceAreas()),
                          )
                        : DropdownButtonFormField<Uuid?>(
                            // Until the areas arrive, the cave's own area is not
                            // among the items, which the dropdown asserts
                            // against. It is built again once they are in,
                            // because a form field reads its initial value only
                            // when it is created.
                            key: ValueKey(_surfaceAreasLoaded),
                            initialValue:
                                _surfaceAreas.any(
                                  (a) => a.uuid == _selectedSurfaceAreaId,
                                )
                                ? _selectedSurfaceAreaId
                                : null,
                            decoration: InputDecoration(
                              labelText: LocServ.inst.t('area_title'),
                            ),
                            items: [
                              DropdownMenuItem(
                                value: null,
                                child: Text(LocServ.inst.t('none')),
                              ),
                              ..._surfaceAreas.map(
                                (a) => DropdownMenuItem(
                                  value: a.uuid,
                                  child: Text(a.title),
                                ),
                              ),
                            ],
                            onChanged: (v) =>
                                setState(() => _selectedSurfaceAreaId = v),
                          ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.landscape),
                    tooltip: LocServ.inst.t('manage_surface_areas'),
                    onPressed: () async {
                      final result = await Navigator.push<bool?>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const SurfaceAreasPage(),
                        ),
                      );
                      if (result == true) unawaited(_loadSurfaceAreas());
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _caveLocalIndexController,
                decoration: InputDecoration(
                  labelText: LocServ.inst.t('cave_local_index'),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: _saving ? null : _save,
                      child: Text(
                        _saving
                            ? LocServ.inst.t('saving')
                            : (isEditing
                                  ? LocServ.inst.t('save')
                                  : LocServ.inst.t('add')),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
