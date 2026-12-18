import 'dart:async';
import 'dart:io';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/state/raster_map_reselection.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_editor_constants.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_pins_gate.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_screen_mixin.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';

class RasterMapPlaceSelectorPage extends ConsumerStatefulWidget {
  const RasterMapPlaceSelectorPage({
    super.key,
    required this.rasterMap,
    required this.cavePlaceUuid,
    required this.cavePlacesWithDefinitions,
    this.existingDefinition,
    this.isReadonly = false,
    this.initialTapDefinesNewPoint = true,
  });

  final RasterMap rasterMap;
  final Uuid cavePlaceUuid;
  final List<CavePlaceWithDefinition> cavePlacesWithDefinitions;
  final CavePlaceToRasterMapDefinition? existingDefinition;
  final bool isReadonly;
  final bool initialTapDefinesNewPoint;

  @override
  ConsumerState<RasterMapPlaceSelectorPage> createState() =>
      _RasterMapPlaceSelectorPageState();
}

class _RasterMapPlaceSelectorPageState
    extends ConsumerState<RasterMapPlaceSelectorPage>
    with
        AppBarMenuMixin<RasterMapPlaceSelectorPage>,
        ProductTourMixin<RasterMapPlaceSelectorPage>,
        RasterMapScreenMixin<RasterMapPlaceSelectorPage> {
  @override
  String get tourId => 'raster_map_place_selector';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'map',
      titleLocKey: 'tour_raster_map_selector_map_title',
      bodyLocKey: 'tour_raster_map_selector_map_body',
    ),
    const TourStepDef(
      keyId: 'navbar',
      titleLocKey: 'tour_raster_map_selector_navbar_title',
      bodyLocKey: 'tour_raster_map_selector_navbar_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_raster_map_selector_menu_title',
      bodyLocKey: 'tour_raster_map_selector_menu_body',
    ),
  ];

  // Selected image-space coordinates received from the editor widget
  double? _imageSelectedX;
  double? _imageSelectedY;

  // Controller for programmatic editor actions (widget-internal legend/controls hidden — placed at bottom)
  final RasterMapPlacePointEditorController
  _editorController = RasterMapPlacePointEditorController(
    showLegend: false,
    showZoomControls: true,
    showNavBar: true,
    showTapModeCheckbox: true,
    initialTapDefinesNewPoint: true,

    autoZoomToPoints: true,
    keepZoomOnNavigation: true,

    //todo: check/fix - label color not working in most cases, maybe something to do with the source of calculation and moment
    useImageTextColor: true,
    //todo: check - seems like when enabled, the zoom is constrained to a max level, jumping back if zoomed too far on point switch
    animatePointTransitions: true,

    // gestureZoomEnabled: !true,
  );

  static const bool DEBUG_UI = false;

  // Compact nav bar mode toggle
  bool _compactNavBar = false;

  /// When true the AppBar is hidden (full-screen map mode).
  bool _isFullScreen = false;

  List<RasterMap> _rasterMaps = [];
  late RasterMap _selectedRasterMap;
  late Uuid _selectedCavePlaceId;
  List<CavePlaceWithDefinition> _placesWithDefinitions = [];
  CavePlaceToRasterMapDefinition? _selectedDefinition;

  // Resolved image file for selected raster map; null while loading or not found.
  File? _imageFile;
  bool _imageLoaded = false;
  bool _loadFailed = false;

  static final _log = AppLogger.of('RasterMapPlaceSelector');

  Map<Uuid, String> _caveAreaTitles = {};

  // Cave-places nav bar sort
  CavePlaceSortOption _cavePlaceSortOption = const CavePlaceSortOption();

  // Definitions count across all raster maps (for sort by definitions_count)
  Map<Uuid, int> _definitionCountByPlace = {};

  // Kept from initState rather than read when saving: the point editor
  // saves a moved point from its own dispose, which runs while this page is
  // being taken down too, and `ref` can no longer be used by then.
  late final IDefinitionRepository _definitions;

  @override
  void initState() {
    super.initState();
    _definitions = ref.read(definitionRepositoryProvider);
    _selectedRasterMap = widget.rasterMap;
    _selectedCavePlaceId = widget.cavePlaceUuid;
    _placesWithDefinitions = widget.cavePlacesWithDefinitions;
    _selectedDefinition = widget.existingDefinition;
    _loadRasterMaps();
    _loadDefinitionsForSelected();
    _loadCaveAreas();
    _loadCompactNavState();
    _loadCavePlaceSortOption();

    // Seed selected image coordinates from existing definition (so save uses them if unchanged)
    if (_selectedDefinition != null) {
      _imageSelectedX = _selectedDefinition!.xCoordinate?.toDouble();
      _imageSelectedY = _selectedDefinition!.yCoordinate?.toDouble();
    }

    // inform the editor controller which cavePlace should be highlighted by default
    _editorController.setCavePlaceId(_selectedCavePlaceId);

    // propagate widget-level tap-mode preference to the controller
    _editorController.initialTapDefinesNewPoint =
        widget.initialTapDefinesNewPoint;

    // In view-only mode, don't auto-zoom to points when not already zoomed
    if (widget.isReadonly) {
      _editorController.autoZoomToPoints = false;
    }
  }

  Future<void> _loadCompactNavState() async {
    final String val;
    try {
      val = await SettingsHelper.loadStringConfig(compactNavBarKey, 'false');
    } catch (e, st) {
      // A display preference: the default layout serves.
      _log.warning('reading the compact nav bar choice failed', e, st);
      return;
    }
    if (mounted) setState(() => _compactNavBar = val == 'true');
  }

  Future<void> _loadCavePlaceSortOption() async {
    final CavePlaceSortOption option;
    try {
      option = await CavePlaceSortOption.load();
    } catch (e, st) {
      // A display preference: the default order serves.
      _log.warning('reading the saved place sort failed', e, st);
      return;
    }
    if (mounted) {
      setState(() {
        _cavePlaceSortOption = option;
        _placesWithDefinitions = _sortPlaces(_placesWithDefinitions);
      });
    }
  }

  /// Applies the current [_cavePlaceSortOption] to [places] and returns the
  /// sorted copy.
  List<CavePlaceWithDefinition> _sortPlaces(
    List<CavePlaceWithDefinition> places,
  ) => _cavePlaceSortOption.apply(
    places,
    _caveAreaTitles,
    _definitionCountByPlace,
  );

  Future<void> _loadCaveAreas() async {
    final List<CaveArea> areas;
    try {
      areas = await ref
          .read(caveRepositoryProvider)
          .getCaveAreas(widget.rasterMap.caveUuid);
    } catch (e, st) {
      // Only the area names beside the places are missing.
      _log.warning('reading the cave areas failed', e, st);
      return;
    }
    if (mounted) {
      setState(() {
        _caveAreaTitles = {for (final a in areas) a.uuid: a.title};
        // Re-sort with updated area titles (needed for cave_area sort field)
        _placesWithDefinitions = _sortPlaces(_placesWithDefinitions);
      });
    }
  }

  Future<void> _loadRasterMaps() async {
    try {
      await _readRasterMaps();
    } catch (e, st) {
      // The map being edited is already known; what is missing is the list
      // to switch to another map.
      _log.warning("reading the cave's raster maps failed", e, st);
    }
  }

  Future<void> _readRasterMaps() async {
    // The caver's saved order, shared with the other map lists, rather than
    // the default one.
    final savedSort = await RasterMapSortOption.load();
    if (!mounted) return;
    _editorController.sortOption = savedSort;
    final maps = await ref
        .read(rasterMapRepositoryProvider)
        .getRasterMaps(widget.rasterMap.caveUuid);

    // Collect definition counts across all raster maps for the definitions_count sort.
    if (maps.isNotEmpty) {
      final rasterMapIds = maps.map((r) => r.uuid).toList();
      try {
        final allDefs = await _definitions.getDefinitionsForRasterMaps(
          rasterMapIds,
        );
        final placeToRasters = <Uuid, Set<Uuid>>{};
        for (final d in allDefs) {
          placeToRasters
              .putIfAbsent(d.cavePlaceUuid, () => <Uuid>{})
              .add(d.rasterMapUuid);
        }
        _definitionCountByPlace = {
          for (final e in placeToRasters.entries) e.key: e.value.length,
        };
      } catch (e, st) {
        AppLogger.of(
          'RasterMapPlaceSelector',
        ).warning('_loadRasterMaps: failed to load all defs', e, st);
        _definitionCountByPlace = {};
      }
    }

    if (mounted) {
      setState(() {
        _rasterMaps = _editorController.sortOption.apply(
          maps,
          _placesWithDefinitions,
        );
        _placesWithDefinitions = _sortPlaces(_placesWithDefinitions);
      });
    }
  }

  Future<void> _loadDefinitionsForSelected() async {
    final List<CavePlaceWithDefinition> defs;
    final File? file;
    try {
      defs = await _definitions.getCavePlacesWithDefinitionsForRasterMap(
        _selectedRasterMap.caveUuid,
        _selectedRasterMap.uuid,
      );
      file = await getDocumentsFile(_selectedRasterMap.fileName);
    } catch (e, st) {
      // The editor would otherwise open on the places the caller passed in,
      // which may be older than the stored definitions.
      _log.warning("reading the map's place definitions failed", e, st);
      if (mounted) setState(() => _loadFailed = true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _loadFailed = false;
      _placesWithDefinitions = _sortPlaces(defs);
      _selectedDefinition = _findDefinition(
        _selectedCavePlaceId,
        _placesWithDefinitions,
      );
      _imageSelectedX = _selectedDefinition?.xCoordinate?.toDouble();
      _imageSelectedY = _selectedDefinition?.yCoordinate?.toDouble();
      _imageFile = file;
      _imageLoaded = true;
    });
    try {
      _editorController.setCavePlaceId(_selectedCavePlaceId);
    } catch (e, st) {
      AppLogger.of(
        'RasterMapPlaceSelector',
      ).fine('setCavePlaceId after load failed', e, st);
    }
  }

  CavePlaceToRasterMapDefinition? _findDefinition(
    Uuid cavePlaceUuid,
    List<CavePlaceWithDefinition> list,
  ) {
    return list
        .where((c) => c.cavePlace.uuid == cavePlaceUuid)
        .firstOrNull
        ?.definition;
  }

  Future<bool> _confirmAutoSaveIfNeeded() async {
    final sessionPrefs = ref.read(sessionPrefsProvider);
    if (sessionPrefs.autoSaveConfirmed) return true;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(LocServ.inst.t('auto_save_on_switch')),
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
    if (result == true) {
      sessionPrefs.autoSaveConfirmed = true;
      return true;
    }
    return false;
  }

  /// False when the point could not be stored; the caver has been told.
  /// The pending point stays on the map so they can retry or move on.
  Future<bool> _saveDefinition(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
    double imageX,
    double imageY,
  ) async {
    final CavePlaceToRasterMapDefinition saved;
    try {
      saved = await _definitions.saveDefinition(
        cavePlaceUuid,
        rasterMapUuid,
        imageX,
        imageY,
      );
    } catch (e, st) {
      AppLogger.of(
        'RasterMapPlaceSelector',
      ).warning('saving the point on the map failed', e, st);
      SnackBarService.showError(LocServ.inst.t('map_point_save_failed'));
      return false;
    }
    // keep local list in sync so subsequent navigation reflects the persisted state
    final idx = _placesWithDefinitions.indexWhere(
      (c) => c.cavePlace.uuid == cavePlaceUuid,
    );
    if (idx >= 0) {
      _placesWithDefinitions[idx] = CavePlaceWithDefinition(
        _placesWithDefinitions[idx].cavePlace,
        saved,
      );
    }
    return true;
  }

  Future<bool> _handleAutoSaveRequested(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
    double imageX,
    double imageY,
  ) async {
    final shouldSave = await _confirmAutoSaveIfNeeded();
    if (!shouldSave) return false;
    return _saveDefinition(cavePlaceUuid, rasterMapUuid, imageX, imageY);
  }

  Future<bool> _handleRemoveDefinition(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
  ) async {
    final removed = await _definitions.deleteDefinition(
      cavePlaceUuid,
      rasterMapUuid,
    );
    if (removed) {
      // Update local list so the UI reflects the deletion immediately.
      final idx = _placesWithDefinitions.indexWhere(
        (c) => c.cavePlace.uuid == cavePlaceUuid,
      );
      if (idx >= 0) {
        _placesWithDefinitions[idx] = CavePlaceWithDefinition(
          _placesWithDefinitions[idx].cavePlace,
          null,
        );
      }
      if (mounted) {
        setState(() {
          _selectedDefinition = null;
          _imageSelectedX = null;
          _imageSelectedY = null;
        });
      }
    }
    return removed;
  }

  Future<void> _onRasterMapSelected(RasterMap rm) async {
    if (rm.uuid == _selectedRasterMap.uuid) return;
    setState(() {
      _selectedRasterMap = rm;
      _imageFile = null;
      _imageLoaded = false;
    });
    await _loadDefinitionsForSelected();
  }

  void _onCavePlaceSelected(CavePlaceWithDefinition cpwd) {
    if (_selectedCavePlaceId == cpwd.cavePlace.uuid) return;
    setState(() {
      _selectedCavePlaceId = cpwd.cavePlace.uuid;
      _selectedDefinition = cpwd.definition;
      _imageSelectedX = _selectedDefinition?.xCoordinate?.toDouble();
      _imageSelectedY = _selectedDefinition?.yCoordinate?.toDouble();
    });
  }

  @override
  void dispose() {
    _editorController.detach();
    super.dispose();
  }

  // ── Sort menu ────────────────────────────────────────────────────────────

  @override
  List<AppMenuItem> get screenMenuItems => [
    AppMenuItem(
      value: 'filter_cave_places',
      icon: Icons.search,
      label: LocServ.inst.t('filter_cave_places'),
    ),
    AppMenuItem(
      value: 'sort_cave_places',
      icon: Icons.sort_by_alpha,
      label: LocServ.inst.t('sort_cave_places_navbar'),
    ),
    AppMenuItem(
      value: 'sort_raster_maps',
      icon: Icons.sort,
      label: LocServ.inst.t('sort_raster_maps'),
    ),
    AppMenuItem(
      value: 'manage_raster_maps',
      icon: Icons.map,
      label: LocServ.inst.t('manage_raster_maps'),
    ),
  ];

  @override
  void onScreenMenuItemSelected(String value) {
    if (value == 'filter_cave_places') {
      // toggleCavePlaceFilter already calls ensurePlacesListVisible internally
      _editorController.toggleCavePlaceFilter();
    } else if (value == 'sort_cave_places') {
      _editorController.ensurePlacesListVisible();
      _showCavePlacesSortDialog();
    } else if (value == 'sort_raster_maps') {
      _editorController.ensureMapsListVisible();
      _showSortDialog();
    } else if (value == 'manage_raster_maps') {
      _editorController.ensureMapsListVisible();
      _openRasterMapsPage();
    }
  }

  Future<void> _showCavePlacesSortDialog() async {
    final option = await showCavePlacesSortDialog(
      context,
      _cavePlaceSortOption,
    );
    if (option == null || !mounted) return;
    await option.save();
    setState(() {
      _cavePlaceSortOption = option;
      _placesWithDefinitions = _sortPlaces(_placesWithDefinitions);
    });
  }

  Future<void> _showSortDialog() async {
    final option = await showRasterMapSortDialog(
      context,
      _editorController.sortOption,
    );
    if (option == null || !mounted) return;
    setState(() {
      _editorController.sortOption = option;
      _rasterMaps = option.apply(_rasterMaps, _placesWithDefinitions);
    });
    await option.save();
  }

  Future<void> _openRasterMapsPage() async {
    // The maps page can delete or replace the map a pending point was
    // tapped on, so the point is settled first, from either menu.
    if (!await _editorController.settlePendingPoint()) return;
    if (!mounted) return;
    await openRasterMapsPage(
      caveUuid: widget.rasterMap.caveUuid,
      onChanged: () async {
        await _loadRasterMaps();
        if (!mounted) return;
        // The map on screen may have been deleted there; a point saved
        // against it would reference a map row that no longer exists.
        final map = reselectRasterMap(_rasterMaps, _selectedRasterMap.uuid);
        if (map == null) {
          if (ModalRoute.of(context)?.isCurrent ?? false) {
            Navigator.pop(context);
          }
          return;
        }
        setState(() => _selectedRasterMap = map);
        await _loadDefinitionsForSelected();
      },
    );
  }

  /// Public function to zoom and pan to a specific cave place point
  void zoomToPoint(
    double imageX,
    double imageY, {
    double zoomLevel = RasterMapEditorConstants.defaultZoomToPointLevel,
  }) {
    // Use the typed controller to programmatically pan/zoom the editor.
    try {
      _editorController.zoomToPoint(imageX, imageY, zoomLevel: zoomLevel);
    } catch (e, st) {
      AppLogger.of('RasterMapPlaceSelector').fine('zoomToPoint failed', e, st);
    }
  }

  void _definePlace() async {
    if (_imageSelectedX == null || _imageSelectedY == null) {
      SnackBarService.showWarning(LocServ.inst.t('no_point_defined'));
      return;
    }

    // Use image-space coordinates (calculated from tap + controller).
    final saveX = _imageSelectedX!;
    final saveY = _imageSelectedY!;

    final saved = await _saveDefinition(
      _selectedCavePlaceId,
      _selectedRasterMap.uuid,
      saveX,
      saveY,
    );

    if (saved && mounted) {
      SnackBarService.showSuccess(
        LocServ.inst.t('define_place_on_map'),
        duration: RasterMapEditorConstants.shortSnackbarDuration,
      );
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final String? cavePlaceTitle = _placesWithDefinitions
        .where((c) => c.cavePlace.uuid == _selectedCavePlaceId)
        .map((c) => c.cavePlace.title)
        .firstOrNull;

    final selectedCp = _placesWithDefinitions
        .where((c) => c.cavePlace.uuid == _selectedCavePlaceId)
        .map((c) => c.cavePlace)
        .firstOrNull;
    final caveAreaSuffix =
        (selectedCp?.caveAreaUuid != null &&
            _caveAreaTitles.containsKey(selectedCp!.caveAreaUuid))
        ? ' (${_caveAreaTitles[selectedCp.caveAreaUuid!]})'
        : '';

    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      extendBody: true,
      appBar: _isFullScreen
          ? null
          : AppBar(
              titleSpacing: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _selectedRasterMap.title,
                    style: const TextStyle(fontSize: 16),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (cavePlaceTitle != null)
                    Text(
                      '$cavePlaceTitle$caveAreaSuffix',
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).hintColor,
                      ),
                    ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: LocServ.inst.t('compact_nav'),
                  icon: Icon(
                    _compactNavBar
                        ? Icons.view_compact
                        : Icons.view_comfortable,
                  ),
                  onPressed: () {
                    setState(() {
                      _compactNavBar = !_compactNavBar;
                    });
                    // Switching format — make both lists visible so neither is
                    // unexpectedly hidden after the format change.
                    _editorController.ensureBothListsVisible();
                    SettingsHelper.saveStringConfig(
                      compactNavBarKey,
                      _compactNavBar.toString(),
                    );
                  },
                ),
                KeyedSubtree(
                  key: tourKeys['menu'],
                  child: buildAppBarMenuButton(),
                ),
              ],
            ),
      body: _loadFailed
          ? LoadErrorView(
              onRetry: () {
                setState(() => _loadFailed = false);
                unawaited(_loadDefinitionsForSelected());
              },
            )
          : !_imageLoaded
          ? const Center(child: CircularProgressIndicator())
          : _imageFile == null
          ? Center(child: Text(LocServ.inst.t('image_not_found')))
          : Column(
              children: [
                // Editor handles image display, taps, overlays and zoom controls.
                Expanded(
                  key: tourKeys['map'],
                  child: ClipRect(
                    child: RasterMapPinsGate(
                      rasterMapUuid: _selectedRasterMap.uuid,
                      picture: FileImage(_imageFile!),
                      places: _placesWithDefinitions,
                      builder: (context, places, pinsEditable) => _buildEditor(
                        places,
                        readonly: widget.isReadonly || !pinsEditable,
                        // On a reduced picture the selected point is shown
                        // away from where it is stored.
                        selected: pinsEditable
                            ? _selectedDefinition
                            : _shownDefinition(places),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  CavePlaceToRasterMapDefinition? _shownDefinition(
    List<CavePlaceWithDefinition> places,
  ) {
    final uuid = _selectedDefinition?.uuid;
    if (uuid == null) return null;
    for (final place in places) {
      if (place.definition?.uuid == uuid) return place.definition;
    }
    return null;
  }

  Widget _buildEditor(
    List<CavePlaceWithDefinition> places, {
    required bool readonly,
    required CavePlaceToRasterMapDefinition? selected,
  }) => RasterMapPlacePointEditor(
    controller: _editorController,
    imageFile: _imageFile!,
    cavePlacesWithDefinitions: places,
    initialImageX: selected?.xCoordinate?.toDouble(),
    initialImageY: selected?.yCoordinate?.toDouble(),
    isReadonly: readonly,
    debugUi: DEBUG_UI,
    rasterMaps: _rasterMaps,
    selectedRasterMapUuid: _selectedRasterMap.uuid,
    navBarStyle: _compactNavBar
        ? const RasterMapNavBarStyle.compact()
        : const RasterMapNavBarStyle(),
    onRasterMapSelected: _onRasterMapSelected,
    onCavePlaceSelected: _onCavePlaceSelected,
    onAutoSaveRequested: readonly ? null : _handleAutoSaveRequested,
    onRemoveDefinitionRequested: readonly ? null : _handleRemoveDefinition,
    onSaveDefinitionRequested: readonly ? null : _definePlace,
    onSavePointRequested: readonly ? null : _saveDefinition,
    caveUuid: widget.rasterMap.caveUuid,
    caveAreaTitles: _caveAreaTitles,
    groupPlacesByCaveArea: _cavePlaceSortOption.groupByCaveArea,
    onCavePlaceAdded: () {
      _loadDefinitionsForSelected();
    },
    onSortCavePlacesRequested: _showCavePlacesSortDialog,
    onSortRasterMapsRequested: _showSortDialog,
    onManageRasterMapsRequested: _openRasterMapsPage,
    onFullScreenChanged: (isFullScreen) {
      setState(() => _isFullScreen = isFullScreen);
    },
    onImagePointChanged: (x, y) {
      setState(() {
        _imageSelectedX = x;
        _imageSelectedY = y;
      });
    },
  );
}
