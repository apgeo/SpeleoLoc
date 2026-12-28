import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/screens/cave_model/view_in_model_button.dart';
import 'package:speleoloc/providers/providers.dart';
import 'dart:async';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/screens/cave_map/cave_map_pick.dart';
import 'package:speleoloc/screens/cave_place/cave_place_area_row.dart';
import 'package:speleoloc/screens/cave_place/cave_place_beacon_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_confirmation_port.dart';
import 'package:speleoloc/screens/cave_place/cave_place_coordinates_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_entrance_handler.dart';
import 'package:speleoloc/screens/cave_place/cave_place_entrance_toggles.dart';
import 'package:speleoloc/screens/cave_place/cave_place_form_controller.dart';
import 'package:speleoloc/screens/cave_place/cave_place_form_utils.dart';
import 'package:speleoloc/screens/cave_place/cave_place_map_tab.dart';
import 'package:speleoloc/screens/cave_place/cave_place_pci_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_qcri_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_qr_controller.dart';
import 'package:speleoloc/screens/cave_place/cave_place_raster_maps_section.dart';
import 'package:speleoloc/screens/cave_place/cave_place_save_command.dart';
import 'package:speleoloc/screens/cave_place/cave_place_saved_actions.dart';
import 'package:speleoloc/screens/cave_place/cave_place_title_section.dart';
import 'package:speleoloc/screens/gps_recorder_page.dart';
import 'package:speleoloc/screens/general_data/cave_areas_page.dart';
import 'package:speleoloc/screens/documents/editors/camera_capture_page.dart';
import 'package:speleoloc/screens/documents/editors/sound_recorder_page.dart';
import 'package:speleoloc/screens/geofeature_documents_page.dart';
import 'package:speleoloc/services/documents_controller.dart';
import 'package:speleoloc/state/coordinate_format_notifier.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/utils/build_config.dart';

class CavePlacePage extends ConsumerStatefulWidget {
  const CavePlacePage({super.key, required this.caveUuid, this.cavePlaceUuid});

  final Uuid caveUuid;
  final Uuid? cavePlaceUuid;

  @override
  ConsumerState<CavePlacePage> createState() => _CavePlacePageState();
}

class _CavePlacePageState extends ConsumerState<CavePlacePage>
    with
        TickerProviderStateMixin,
        AppBarMenuMixin<CavePlacePage>,
        ProductTourMixin<CavePlacePage> {
  @override
  String get tourId => 'cave_place';
  @override
  final tourKeys = TourKeySet([
    'title_field',
    'desc_field',
    'depth_field',
    'qr_field',
    'tabs',
    'menu',
  ]);
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'title_field',
      titleLocKey: 'tour_cave_place_title_field_title',
      bodyLocKey: 'tour_cave_place_title_field_body',
    ),
    const TourStepDef(
      keyId: 'desc_field',
      titleLocKey: 'tour_cave_place_desc_field_title',
      bodyLocKey: 'tour_cave_place_desc_field_body',
    ),
    const TourStepDef(
      keyId: 'depth_field',
      titleLocKey: 'tour_cave_place_depth_field_title',
      bodyLocKey: 'tour_cave_place_depth_field_body',
    ),
    const TourStepDef(
      keyId: 'qr_field',
      titleLocKey: 'tour_cave_place_qr_field_title',
      bodyLocKey: 'tour_cave_place_qr_field_body',
    ),
    const TourStepDef(
      keyId: 'tabs',
      titleLocKey: 'tour_cave_place_tabs_title',
      bodyLocKey: 'tour_cave_place_tabs_body',
      align: ContentAlign.top,
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_cave_place_menu_title',
      bodyLocKey: 'tour_cave_place_menu_body',
    ),
  ];
  @override
  List<AppMenuItem> get screenMenuItems => [
    AppMenuItem(
      value: 'toggle_gps',
      icon: _coordinatesVisible
          ? Icons.check_box
          : Icons.check_box_outline_blank,
      label: LocServ.inst.t('show_hide_gps'),
    ),
  ];

  @override
  void onScreenMenuItemSelected(String value) {
    if (value == 'toggle_gps') {
      setState(() {
        _latLngUserChoice = !_coordinatesVisible;
      });
    }
  }

  CavePlace? _cavePlace;
  Uuid? _currentCavePlaceId;
  Cave? _cave;
  List<RasterMap> _rasterMaps = [];
  List<CaveArea> _caveAreas = [];

  /// All form-field state (text controllers, dirty flags, toggle states)
  /// lives on this controller. See [CavePlaceFormController].
  final _form = CavePlaceFormController();

  bool _qrEditable = false;
  bool _qcriEditable = false;

  TabController? _tabController;

  /// The ⋮ menu's show/hide choice for the coordinates row; null until the
  /// user makes one, when the row follows [shouldShowCoordinates]'s default.
  bool? _latLngUserChoice;

  /// Whether the cave already has an entrance with a position, which makes a
  /// GPS fix on its other places worth offering by default.
  bool _caveHasCoordinates = false;

  /// True right after a new place was saved: the page stays open, offering
  /// photo, audio and Done.
  bool _justCreated = false;

  /// Whether anything was saved here, so the list that opened the page
  /// reloads when the page is left by Back instead of Done.
  bool _savedSomething = false;

  /// A save is running; Save is disabled until it ends.
  bool _saving = false;

  /// The initial read failed; the form is replaced by an error view.
  bool _loadFailed = false;

  /// The read completed. Until it has, the form holds no stored values, so
  /// Save and the map picker stay disabled: a save would write that empty
  /// form over the stored place, and a picked position would be replaced
  /// when the read lands.
  bool _loaded = false;

  bool get _formReady => _loaded && !_loadFailed;

  bool get _coordinatesVisible => shouldShowCoordinates(
    userChoice: _latLngUserChoice,
    isEntrance: _form.isEntrance,
    caveHasCoordinates: _caveHasCoordinates,
  );
  int _currentTabIndex = 0;
  int _descriptionLines = 1;

  /// When true, hide the PCI row (it's identical to QCRI in mirror mode).
  /// User can press the "show" button on the area row to reveal it.
  bool _pciRowHidden = false;

  /// Handles all QR-scan and place-code-generation interactions.
  late CavePlaceQrController _qrController;

  @override
  void initState() {
    super.initState();
    _currentCavePlaceId = widget.cavePlaceUuid;
    AppLogger.of('CavePlacePage').fine('initState caveUuid=${widget.caveUuid}');
    _qrController = CavePlaceQrController(
      state: this,
      form: _form,
      cavePlaceRepository: ref.read(cavePlaceRepositoryProvider),
      placeCodeService: ref.read(placeCodeServiceProvider),
      caveUuid: widget.caveUuid,
      cavePlaceId: () => _currentCavePlaceId,
      cavePlace: () => _cavePlace,
      rebuild: setState,
      setQrEditable: (v) => _qrEditable = v,
      setQcriEditable: (v) => _qcriEditable = v,
    );
    _loadData();

    _form.attachTextListeners(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _form.dispose();

    _tabController?.removeListener(_onTabChanged);
    _tabController?.dispose();
    _qrController.dispose();
    super.dispose();
  }

  /// Reads everything the form needs. A failed read leaves the page on an
  /// error view with a retry instead of an empty form that looks like a new
  /// place and would save over the stored one.
  Future<void> _loadData() async {
    try {
      await _readData();
    } catch (e, st) {
      log.warning('loading the cave place page failed', e, st);
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  void _retryLoad() {
    setState(() => _loadFailed = false);
    unawaited(_loadData());
  }

  Future<void> _readData() async {
    // The four independent repository reads start together: run one after
    // another they dominated the page-open latency on a cold database cache.
    // The mirror-mode check still runs afterwards because it needs the form
    // text populated from _cavePlace.
    final caveFuture = ref
        .read(caveRepositoryProvider)
        .findById(widget.caveUuid);
    final cavePlaceFuture = _currentCavePlaceId != null
        ? ref.read(cavePlaceRepositoryProvider).findById(_currentCavePlaceId!)
        : Future<CavePlace?>.value(null);
    final rasterMapsFuture = ref
        .read(rasterMapRepositoryProvider)
        .getRasterMaps(widget.caveUuid);
    final caveAreasFuture = ref
        .read(caveRepositoryProvider)
        .getCaveAreas(widget.caveUuid);

    // Waits for all four, so one failing read cannot leave another's error
    // unobserved.
    await Future.wait<Object?>([
      caveFuture,
      cavePlaceFuture,
      rasterMapsFuture,
      caveAreasFuture,
    ]);

    _cave = await caveFuture;
    if (_currentCavePlaceId != null) {
      _cavePlace = await cavePlaceFuture;
      if (_cavePlace == null) {
        if (mounted) Navigator.pop(context);
        return;
      }
      // Populate form controllers + reset dirty flags.
      // Note: the cave-area selection is assigned below after _caveAreas
      // is loaded, to avoid a DropdownButtonFormField assertion when
      // setState fires from text controller listeners before the areas
      // list is available.
      _form.loadFrom(_cavePlace);
      _descriptionLines = _computeDescriptionLines(_form.description.text);
    } else {
      _form.loadFrom(null);
      _descriptionLines = 1;
    }
    // Hide PCI row by default when mirror mode is active AND PCI equals
    // QCRI — the user is unlikely to want to edit a field that mirrors
    // another. They can reveal it with a button on the area row.
    try {
      final mirror = await ref.read(placeCodeServiceProvider).isMirrorMode();
      final pci = _form.qr.text.trim();
      final qcri = _form.qcri.text.trim();
      _pciRowHidden = mirror && pci.isNotEmpty && pci == qcri;
    } catch (e, st) {
      log.warning('PCI mirror-mode check failed; showing PCI row', e, st);
      _pciRowHidden = false;
    }
    _rasterMaps = await rasterMapsFuture;
    try {
      final entrances = await ref
          .read(cavePlaceRepositoryProvider)
          .findEntrances(widget.caveUuid);
      _caveHasCoordinates = entrances.any(
        (e) => e.latitude != null && e.longitude != null,
      );
    } catch (e, st) {
      log.warning('Cave coordinates check failed; hiding the row', e, st);
      _caveHasCoordinates = false;
    }

    // Load cave areas for the cave (used in the dropdown)
    final loadedAreas = await caveAreasFuture;
    // Deduplicate by UUID to prevent DropdownButtonFormField assertion errors
    final seenUuids = <dynamic>{};
    final deduplicatedAreas = loadedAreas
        .where((a) => seenUuids.add(a.uuid))
        .toList();
    // Determine the selected area: use the value from the loaded place only if
    // it exists in the areas list; otherwise fall back to null.
    final initialAreaId = _cavePlace?.caveAreaUuid;
    final resolvedAreaId =
        (initialAreaId != null &&
            deduplicatedAreas.any((a) => a.uuid == initialAreaId))
        ? initialAreaId
        : null;

    if (!mounted) return;
    setState(() {
      _caveAreas = deduplicatedAreas;
      _form.selectedCaveAreaId = resolvedAreaId;
      _tabController = TabController(length: _rasterMaps.length, vsync: this);
      _tabController!.addListener(_onTabChanged);
      _loaded = true;
    });
  }

  void _onTabChanged() {
    if (mounted) {
      setState(() {
        _currentTabIndex = _tabController!.index;
      });
    }
  }

  Future<Uuid?> _save({bool closeAfterSave = true}) async {
    // A second Save before a new place's id is known would insert the
    // place a second time.
    if (_saving) return null;
    if (!_formReady) return null;
    setState(() => _saving = true);
    try {
      return await _runSave(closeAfterSave: closeAfterSave);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<Uuid?> _runSave({required bool closeAfterSave}) async {
    final isNewPlace = _currentCavePlaceId == null;
    final command = CavePlaceSaveCommand(
      caveUuid: widget.caveUuid,
      currentCavePlaceId: _currentCavePlaceId,
      form: _form,
      repository: ref.read(cavePlaceRepositoryProvider),
      placeCodeService: ref.read(placeCodeServiceProvider),
      confirmations: PageCavePlaceConfirmationPort(this),
    );
    final SaveOutcome result;
    try {
      result = await command.execute();
    } catch (e, st) {
      // Without a message the page only sits there, which reads as saved to
      // someone who leaves it next.
      log.warning('saving the cave place failed', e, st);
      SnackBarService.showError(LocServ.inst.t('cave_place_save_failed'));
      return null;
    }
    switch (result) {
      case SaveValidationFailed(:final messageKey):
        SnackBarService.showWarning(LocServ.inst.t(messageKey));
        return null;
      case SaveCancelled():
        return null;
      case SaveOk(:final uuid):
        if (!mounted) return uuid;
        _currentCavePlaceId = uuid;
        _savedSomething = true;
        // Only a new place stays open: it has nothing attached yet, and the
        // next thing to do underground is a photo or a note on it. Saving an
        // existing place still ends the edit.
        if (closeAfterSave && !isNewPlace) {
          Navigator.pop(context, true);
        } else {
          await _refreshCavePlaceState(uuid);
          if (mounted && closeAfterSave) setState(() => _justCreated = true);
        }
        return uuid;
    }
  }

  Future<void> _refreshCavePlaceState(Uuid cavePlaceUuid) async {
    final refreshed = await ref
        .read(cavePlaceRepositoryProvider)
        .findById(cavePlaceUuid);

    if (!mounted || refreshed == null) return;
    _cavePlace = refreshed;
    setState(() {
      _currentCavePlaceId = cavePlaceUuid;
      _form.adoptAsBaseline(refreshed);
    });
  }

  /// Opens a capture page linked to the new place. The page keeps its
  /// confirmation up afterwards so several shots can be taken in a row.
  void _openCapture(Widget Function(Uuid cavePlaceUuid) page) {
    final id = _currentCavePlaceId;
    if (id == null) return;
    unawaited(
      Navigator.push(context, MaterialPageRoute(builder: (_) => page(id))),
    );
  }

  Future<void> _onEntranceToggleRequested(bool enabled) async {
    if (enabled == _form.isEntrance) return;
    // if/else (rather than a ternary) so each awaited call is the first
    // await in its branch — the context argument is used before any async
    // gap, which the analyzer can see.
    final bool apply;
    if (enabled) {
      apply = await CavePlaceEntranceHandler.confirmEnableEntrance(
        context,
        repository: ref.read(cavePlaceRepositoryProvider),
        caveUuid: widget.caveUuid,
        excludeUuid: _currentCavePlaceId,
      );
    } else {
      apply = await CavePlaceEntranceHandler.confirmDisableEntrance(context);
    }
    if (!apply || !mounted) return;
    setState(() {
      _form.setEntrance(enabled);
      if (!enabled) _form.setMainEntrance(false);
    });
  }

  Future<void> _onMainEntranceToggleRequested(bool enabled) async {
    if (!_form.isEntrance || enabled == _form.isMainEntrance) return;
    final bool apply;
    if (enabled) {
      apply = await CavePlaceEntranceHandler.confirmEnableMainEntrance(
        context,
        repository: ref.read(cavePlaceRepositoryProvider),
        caveUuid: widget.caveUuid,
        excludeUuid: _currentCavePlaceId,
      );
    } else {
      apply = await CavePlaceEntranceHandler.confirmDisableMainEntrance(
        context,
      );
    }
    if (!apply || !mounted) return;
    setState(() => _form.setMainEntrance(enabled));
  }

  int _computeDescriptionLines(String text) => computeDescriptionLines(text);

  Future<bool> _onWillPop() async {
    if (!_form.hasUnsavedChanges) return true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(LocServ.inst.t('discard_changes')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(LocServ.inst.t('cancel_no_dont_discard')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(LocServ.inst.t('yes_discard_changes')),
          ),
        ],
      ),
    );

    return confirmed == true;
  }

  Future<void> _openGpsRecorder() async {
    final result = await Navigator.push<GpsRecorderResult>(
      context,
      MaterialPageRoute(builder: (_) => const GpsRecorderPage()),
    );
    if (!mounted || result == null) return;
    setState(() {
      _form.lat.text = result.latitude.toStringAsFixed(7);
      _form.long.text = result.longitude.toStringAsFixed(7);
      if (result.altitude != null) {
        _form.alt.text = result.altitude!.toStringAsFixed(1);
      }
    });
  }

  /// Opens the surface map as a coordinate picker. Like the GPS recorder,
  /// the result only fills the form fields — nothing is persisted until
  /// the place is saved.
  Future<void> _openMapPicker() async {
    if (!_formReady) return;
    final lat = parseCoordinateValue(_form.lat.text);
    final lng = parseCoordinateValue(_form.long.text);
    final hasPosition = lat != null && lng != null;
    final title = _form.title.text.trim();
    final result = await Navigator.push<CaveMapPickResult>(
      context,
      MaterialPageRoute(
        builder: (_) => CaveMapPage(
          focusCaveUuids: {widget.caveUuid},
          pickRequest: CaveMapPickRequest(
            placeTitle: title.isNotEmpty ? title : LocServ.inst.t('cave_place'),
            caveTitle: _cave?.title ?? '',
            initialLatitude: hasPosition ? lat : null,
            initialLongitude: hasPosition ? lng : null,
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _latLngUserChoice = true;
      _form.lat.text = result.latitude.toStringAsFixed(7);
      _form.long.text = result.longitude.toStringAsFixed(7);
    });
  }

  Widget _buildMapTab(RasterMap rm) {
    return CavePlaceMapTab(
      caveUuid: widget.caveUuid,
      cavePlaceUuid: _currentCavePlaceId,
      rasterMap: rm,
      useInteractiveEditor: false,
      onSaveRequired: () => _save(closeAfterSave: false),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _onWillPop()) {
          if (context.mounted) {
            Navigator.of(context).pop(_savedSomething ? true : null);
          }
        }
      },
      child: Scaffold(
        key: appMenuScaffoldKey,
        endDrawer: buildAppMenuEndDrawer(),
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _currentCavePlaceId == null
                    ? LocServ.inst.t('add_new_cave_place')
                    : (_cavePlace?.title ?? LocServ.inst.t('edit_cave_place')),
                style: const TextStyle(fontSize: 16),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (_cave != null)
                Text(
                  _cave!.title,
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
            ],
          ),
          actions: [
            // Documents button – only for existing (saved) cave places.
            if (_currentCavePlaceId != null)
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
                        source: DocumentsSource.cavePlace(
                          cavePlaceUuid: _currentCavePlaceId!,
                          cavePlaceTitle: _cavePlace?.title ?? '',
                          caveTitle: _cave?.title,
                        ),
                      ),
                    ),
                  );
                },
              ),
            if (_currentCavePlaceId != null)
              ViewInModelButton(
                caveUuid: widget.caveUuid,
                cavePlaceUuid: _currentCavePlaceId,
              ),
            IconButton(
              icon: const Icon(Icons.travel_explore),
              tooltip: LocServ.inst.t('map_pick_coordinates'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              onPressed: _formReady ? _openMapPicker : null,
            ),
            IconButton(
              icon: const Icon(Icons.save),
              tooltip: LocServ.inst.t('save'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              onPressed: _saving || !_formReady ? null : () => _save(),
            ),
            KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
          ],
        ),
        body: _loadFailed
            ? LoadErrorView(onRetry: _retryLoad)
            : Column(
                children: [
                  if (_justCreated && _currentCavePlaceId != null)
                    CavePlaceSavedActions(
                      onTakePhoto: () => _openCapture(
                        (id) => CameraCapturePage(cavePlaceUuid: id),
                      ),
                      onRecordAudio: () => _openCapture(
                        (id) => SoundRecorderPage(cavePlaceUuid: id),
                      ),
                      // Through the page's own pop handling, so edits made after the save
                      // still get the discard question.
                      onDone: () => unawaited(Navigator.maybePop(context)),
                    ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          children: [
                            CavePlaceTitleSection(
                              form: _form,
                              descriptionLines: _descriptionLines,
                              onExpandDescription: () {
                                setState(() {
                                  if (_descriptionLines < 5) {
                                    _descriptionLines += 1;
                                  }
                                });
                              },
                              titleFieldKey: tourKeys['title_field'],
                              descFieldKey: tourKeys['desc_field'],
                            ),
                            const SizedBox(height: 8),
                            // Cave area dropdown, manage-areas button, depth field, and
                            // optional PCI-row visibility toggle.
                            CavePlaceAreaRow(
                              form: _form,
                              caveAreas: _caveAreas,
                              depthFieldKey: tourKeys['depth_field'],
                              pciRowHidden: _pciRowHidden,
                              onAreaChanged: (v) =>
                                  setState(() => _form.setArea(v)),
                              onManageAreas: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => CaveAreasPage(
                                      caveUuid: widget.caveUuid,
                                    ),
                                  ),
                                );
                                // Reload areas after returning from CaveAreasPage.
                                final reloadedAreas = await ref
                                    .read(caveRepositoryProvider)
                                    .getCaveAreas(widget.caveUuid);
                                // Deduplicate by UUID to prevent DropdownButtonFormField
                                // assertion errors.
                                final seen = <dynamic>{};
                                final deduped = reloadedAreas
                                    .where((a) => seen.add(a.uuid))
                                    .toList();
                                if (!mounted) return;
                                setState(() {
                                  _caveAreas = deduped;
                                  // Clear selected area if it was deleted.
                                  if (_form.selectedCaveAreaId != null &&
                                      !_caveAreas.any(
                                        (a) =>
                                            a.uuid == _form.selectedCaveAreaId,
                                      )) {
                                    _form.selectedCaveAreaId = null;
                                  }
                                });
                              },
                              onShowPciRow: () =>
                                  setState(() => _pciRowHidden = false),
                            ),
                            const SizedBox(height: 8),
                            // Place code identifier with edit toggle.
                            // Hidden when QCRI mirrors PCI (mode=mirror) and the
                            // two values are equal — the user can reveal it with
                            // the eye-button on the area row above.
                            CavePlacePciSection(
                              visible: !_pciRowHidden,
                              form: _form,
                              editable: _qrEditable,
                              onEditableToggled: () =>
                                  setState(() => _qrEditable = !_qrEditable),
                              onAutoGenerate: _qrController.autoGeneratePci,
                              rowKey: tourKeys['qr_field'],
                            ),
                            const SizedBox(height: 8),
                            // QR code resource identifier row
                            CavePlaceQcriSection(
                              form: _form,
                              editable: _qcriEditable,
                              onEditableToggled: () => setState(
                                () => _qcriEditable = !_qcriEditable,
                              ),
                              onAutoGenerate: _qrController.autoGenerateQcri,
                              onOpenScanner: _qrController.openScanner,
                              onScanLongPressStart:
                                  _qrController.startLongPress,
                              onScanLongPressEnd: _qrController.cancelLongPress,
                              cavePlace: _cavePlace,
                              currentCavePlaceId: _currentCavePlaceId,
                            ),
                            const SizedBox(height: 8),
                            // BLE beacon registrations (persisted places only).
                            if (BuildConfig.beaconsEnabled &&
                                _currentCavePlaceId != null) ...[
                              CavePlaceBeaconSection(
                                key: ValueKey('beacons-$_currentCavePlaceId'),
                                cavePlaceUuid: _currentCavePlaceId!,
                                caveUuid: widget.caveUuid,
                              ),
                              const SizedBox(height: 8),
                            ],
                            CavePlaceCoordinatesSection(
                              visible: _coordinatesVisible,
                              form: _form,
                              onOpenGpsRecorder: _openGpsRecorder,
                              onOpenMapPicker: _openMapPicker,
                              coordinateFormat: watchCoordinateFormat(ref),
                            ),

                            /// Raster maps section
                            if (_rasterMaps.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              CavePlaceRasterMapsSection(
                                rasterMaps: _rasterMaps,
                                tabController: _tabController,
                                currentTabIndex: _currentTabIndex,
                                buildMapTab: _buildMapTab,
                                tabsKey: tourKeys['tabs'],
                              ),
                            ],

                            const SizedBox(height: 4),
                            CavePlaceEntranceToggles(
                              form: _form,
                              onEntranceChanged: _onEntranceToggleRequested,
                              onMainEntranceChanged:
                                  _onMainEntranceToggleRequested,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
