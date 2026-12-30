import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/screens/cave_model/view_in_model_button.dart';
import 'package:speleoloc/providers/providers.dart';
import 'dart:async';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_beacons_page.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/screens/cave_places/past_trips_button.dart';
import 'package:speleoloc/screens/raster_map_place_selector.dart';
import 'package:speleoloc/screens/terrain/terrain_view_button.dart';
import 'package:speleoloc/screens/terrain/terrain_view_page.dart';
import 'package:speleoloc/screens/cave_place_page.dart';
import 'package:speleoloc/screens/generated_qr_code_viewer.dart';
import 'package:speleoloc/screens/geofeature_documents_page.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/screens/cave_trip/cave_trip_history_list.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/documents_controller.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/services/range_code_generator.dart';
import 'package:speleoloc/widgets/icon_action_button.dart';
import 'package:speleoloc/widgets/place_status_indicators.dart';
import 'package:speleoloc/widgets/index_range_dialog.dart';
import 'package:speleoloc/widgets/place_code_batch_ui.dart';
import 'package:speleoloc/widgets/protected_caves/protected_cave_mark.dart';
import 'package:speleoloc/widgets/range_qr_launcher.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_runner.dart';
import 'package:speleoloc/widgets/filterable_list.dart';
import 'package:speleoloc/screens/add_new_cave.dart';
import 'package:speleoloc/screens/general_data/cave_areas_page.dart';
import 'package:speleoloc/screens/csv_cave_place_import_page.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/start_trip/start_trip_dialog.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/coalescing_runner.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/utils/name_order.dart';

class CavePlacesListPage extends ConsumerStatefulWidget {
  const CavePlacesListPage({super.key, required this.caveUuid});

  final Uuid caveUuid;

  @override
  ConsumerState<CavePlacesListPage> createState() => _CavePlacesListPageState();
}

class _CavePlacesListPageState extends ConsumerState<CavePlacesListPage>
    with
        AppBarMenuMixin<CavePlacesListPage>,
        ProductTourMixin<CavePlacesListPage> {
  static const bool _pinTopControls = true;
  static const double TOOLBAR_BUTTON_SPACING = 1;
  @override
  String get tourId => 'cave_places_list';
  @override
  final tourKeys = TourKeySet(['add', 'list', 'menu']);
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'add',
      titleLocKey: 'tour_cave_places_list_add_title',
      bodyLocKey: 'tour_cave_places_list_add_body',
    ),
    const TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_cave_places_list_list_title',
      bodyLocKey: 'tour_cave_places_list_list_body',
      align: ContentAlign.top,
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_cave_places_list_menu_title',
      bodyLocKey: 'tour_cave_places_list_menu_body',
    ),
  ];
  @override
  List<AppMenuItem> get screenMenuItems {
    final activeTripId = ref
        .read(caveTripServiceProvider)
        .activeTripIdNotifier
        .value;
    return [
      if (activeTripId == null)
        AppMenuItem(
          value: 'start_trip',
          icon: Icons.play_arrow,
          label: LocServ.inst.t('trip_start'),
          color: Colors.green,
          // color: Colors.green.shade900
        ),
      // else ...[
      //   AppMenuItem(
      //     value: 'view_trip',
      //     icon: Icons.route,
      //     label: LocServ.inst.t('trip_view'),
      //   ),
      //   AppMenuItem(
      //     value: 'stop_trip',
      //     icon: Icons.stop,
      //     label: LocServ.inst.t('trip_stop'),
      //   ),
      // ],
      AppMenuItem(
        value: 'edit_cave',
        icon: Icons.edit_note,
        label: LocServ.inst.t('edit_cave'),
      ),
      AppMenuItem(
        value: 'delete',
        icon: Icons.delete,
        label: LocServ.inst.t('delete_cave'),
      ),
      AppMenuItem(
        value: 'csv_import',
        icon: Icons.upload_file,
        label: LocServ.inst.t('csv_import_places'),
      ),
      AppMenuItem(
        value: 'generate_codes',
        icon: Icons.auto_awesome,
        label: LocServ.inst.t('generate_codes'),
      ),
      AppMenuItem(
        value: 'raster_map_place_selector',
        icon: Icons.push_pin,
        label: LocServ.inst.t('raster_map_place_selector'),
      ),
    ];
  }

  @override
  void onScreenMenuItemSelected(String value) async {
    if (value == 'edit_cave') {
      final result = await Navigator.push<Uuid?>(
        context,
        MaterialPageRoute(builder: (_) => CaveFormPage(cave: _cave)),
      );
      if (result != null) {
        await _loadCave();
        await _loadSurfaceAreas();
        if (mounted) setState(() {});
      }
    } else if (value == 'csv_import') {
      final result = await Navigator.push<bool?>(
        context,
        MaterialPageRoute(
          builder: (_) => CSVCavePlacesImportPage(caveUuid: widget.caveUuid),
        ),
      );
      if (result == true) {
        unawaited(_loadCavePlaces());
      }
    } else if (value == 'beacons') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => CaveBeaconsPage(caveUuid: widget.caveUuid),
        ),
      );
    } else if (value == 'delete') {
      final installation = await ref
          .read(silexgisServerPresenceProvider)
          .holdingInstallation(widget.caveUuid);
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(LocServ.inst.t('confirm')),
          content: Text(
            _withDeleteTravels(
              LocServ.inst.t('delete_cave_confirm'),
              installation,
            ),
          ),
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
        await ref.read(caveRepositoryProvider).deleteCave(widget.caveUuid);
        // A trip running in this cave went with it.
        await ref.read(caveTripServiceProvider).reconcileActiveTrip();
        if (!mounted) return;
        Navigator.pop(context, true);
      }
    } else if (value == 'start_trip') {
      await _startTrip();
    } else if (value == 'stop_trip') {
      await _stopTrip();
    } else if (value == 'view_trip') {
      _viewActiveTrip();
    } else if (value == 'generate_codes') {
      await PlaceCodeBatchUi.run(
        context,
        runner: ref.read(placeCodeBatchRunnerProvider),
        scope: PerCaveScope(widget.caveUuid),
        confirmTitle: LocServ.inst.t('generate_codes'),
        confirmBody: LocServ.inst.t('generate_codes_confirm_cave'),
      );
    } else if (value == 'raster_map_place_selector') {
      await _openRasterMapPlaceSelector();
    }
  }

  /// Pre-generate QR codes for a range of place indices under this cave that
  /// have no recorded cave place yet.
  Future<void> _generatePlaceQrRange() async {
    final cave = _cave;
    if (cave == null) return;
    final range = await showIndexRangeDialog(
      context,
      title: LocServ.inst.t('generate_place_qr_range'),
      maxSize: RangeCodeGenerator.maxRangeSize,
    );
    if (range == null || !mounted) return;
    final result = await ref
        .read(rangeCodeGeneratorProvider)
        .generateCavePlaceCodes(cave: cave, start: range.start, end: range.end);
    if (!mounted) return;
    await presentRangeCodeResult(context, result);
  }

  Cave? _cave;
  bool _caveFailed = false;
  bool _placesFailed = false;
  List<CavePlace> _cavePlaces = [];
  final _qrCodeController = TextEditingController();
  bool _showManualQrSection = false;
  final FilterableListController<CavePlace> _listController =
      FilterableListController<CavePlace>();

  // Long-press on the scan toolbar button → manual QR search dialog.
  Timer? _qrScanLongPressTimer;
  final TextEditingController _manualQrSearchController =
      TextEditingController();
  Map<Uuid, String> _areaTitles = {};
  Map<Uuid, String> _surfaceAreaTitles = {};
  int _pastTripsCount = 0;

  // Per-place definitions info and scroll handling
  Map<Uuid, int> _definitionCountByPlace = {};
  int _rasterMapsCountForCave = 0;
  late ScrollController _scrollController;
  bool _showDownArrow = false;
  StreamSubscription<List<CavePlace>>? _cavePlacesSub;
  StreamSubscription<void>? _tripChangesSub;

  // Every write to this cave's places asks for a reload. A sync or a batch
  // of edits writes many times in a row; those requests fold into one
  // reload behind the running one, so reloads neither pile up nor finish
  // out of order and leave an older list on screen.
  late final CoalescingRunner _placesReload = CoalescingRunner(
    _fetchCavePlaces,
  );

  // Kept from initState rather than read again in dispose: by the time
  // dispose runs, `ref` can no longer be used, and the read there threw —
  // leaving this page's listener attached to the long-lived service.
  late final CaveTripService _tripService;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController()..addListener(_onScroll);
    _tripService = ref.read(caveTripServiceProvider);
    _tripService.activeTripIdNotifier.addListener(_onTripStateChanged);
    _loadCave();
    _loadSurfaceAreas();
    _loadCavePlaces();
    _loadTripCount();
    // Live-refresh when cave_places table changes from any source (this
    // screen's mutations, other screens, imports, DB merges).
    _cavePlacesSub = ref
        .read(cavePlaceRepositoryProvider)
        .watchCavePlaces(widget.caveUuid)
        .skip(1) // initial load is handled by explicit _loadCavePlaces above
        .listen((_) {
          if (!mounted) return;
          unawaited(_loadCavePlaces());
        });
    _tripChangesSub = ref
        .read(caveTripRepositoryProvider)
        .watchTripChanges()
        .listen((_) {
          if (mounted) _loadTripCount();
        });
  }

  Future<void> _loadSurfaceAreas() async {
    try {
      final areas = await ref.read(caveRepositoryProvider).getSurfaceAreas();
      _surfaceAreaTitles = {for (var a in areas) a.uuid: a.title};
    } catch (e, st) {
      AppLogger.of(
        'CavePlacesListPage',
      ).warning('_loadSurfaceAreas failed', e, st);
      _surfaceAreaTitles = {};
    }
  }

  void _onTripStateChanged() {
    if (mounted) {
      setState(() {});
      _loadTripCount();
    }
  }

  /// The trips the trips page shows for this cave: those its list holds,
  /// and the one recording here. Counting ended trips only left the button
  /// hidden while a cave's first trip was still open.
  Future<void> _loadTripCount() async {
    final int count;
    try {
      count = await _countTrips();
    } catch (e, st) {
      // Only the trips button depends on this, and it stays as it was.
      AppLogger.of(
        'CavePlacesListPage',
      ).warning('counting the trips failed', e, st);
      return;
    }
    if (mounted) setState(() => _pastTripsCount = count);
  }

  Future<int> _countTrips() async {
    final trips = await ref
        .read(caveTripRepositoryProvider)
        .getCaveTrips(widget.caveUuid);
    final received = await ref
        .read(silexgisTripOriginServiceProvider)
        .received();
    final active = _tripService.activeTripIdNotifier.value;
    final shown = <Uuid>{
      for (final trip in CaveTripHistoryList.listed(trips, received)) trip.uuid,
      for (final trip in trips)
        if (trip.uuid == active && trip.tripEndedAt == null) trip.uuid,
    };
    return shown.length;
  }

  Future<void> _startTrip() async {
    final defaultTitle =
        '${_cave?.title ?? ''} ${dateFormat.format(DateTime.now())}';
    final existingTitles = await ref
        .read(caveTripRepositoryProvider)
        .getCaveTripTitles(widget.caveUuid);
    final suggestedTitle = CaveTripService.uniqueTripTitle(
      defaultTitle,
      existingTitles,
    );
    if (!mounted) return;
    final title = await showStartTripDialog(
      context,
      caveTitle: _cave?.title ?? '',
      suggestedTitle: suggestedTitle,
    );
    if (title != null && mounted) {
      try {
        await ref
            .read(caveTripServiceProvider)
            .startTrip(widget.caveUuid, title);
      } on ValidationException {
        SnackBarService.showWarning(LocServ.inst.t('trip_start_other_running'));
        return;
      }
      if (mounted) {
        await AppRoutes.pushCaveTripList(context, widget.caveUuid);
        setState(() {});
      }
    }
  }

  /// Stops the active trip immediately (no confirmation dialog).
  Future<void> _performStopTrip() async {
    await ref.read(caveTripServiceProvider).stopTrip();
    if (mounted) {
      SnackBarService.showSuccess(LocServ.inst.t('trip_stopped'));
      setState(() {});
    }
  }

  Future<void> _stopTrip() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(LocServ.inst.t('trip_stop_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(LocServ.inst.t('yes')),
          ),
        ],
      ),
    );
    if (confirmed == true) await _performStopTrip();
  }

  void _viewActiveTrip() {
    final id = ref.read(caveTripServiceProvider).activeTripIdNotifier.value;
    if (id == null) return;
    AppRoutes.pushCaveTrip(context, id);
  }

  Future<void> _deleteSelectedPlaces(List<CavePlace> selected) async {
    // The list has already asked; a second question only when the deletion
    // also travels to the server, so the caver knows before it does.
    final held = await ref
        .read(silexgisServerPresenceProvider)
        .holdingInstallationOfAny(selected.map((cp) => cp.uuid));
    if (!mounted) return;
    if (held != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(LocServ.inst.t('confirm')),
          content: Text(
            LocServ.inst.plural(
              'silexgis_delete_travels_some',
              held.count,
              <String, String>{
                'server': held.installation,
                'count': '${held.count}',
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(LocServ.inst.t('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(LocServ.inst.t('yes')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    // One transaction: the list's watch hears of it once, and a failure
    // leaves every selected place in place rather than some of them.
    await ref.read(cavePlaceRepositoryProvider).deleteCavePlaces([
      for (final cp in selected) cp.uuid,
    ]);
    if (mounted) await _loadCavePlaces();
  }

  Future<void> _printQRCodes() async {
    if (!mounted) return;
    final selectedFromController = _listController.selectedItems;
    if (_listController.selectionMode && selectedFromController.isNotEmpty) {
      unawaited(
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                GeneratedQRCodeViewer(cavePlaces: selectedFromController),
          ),
        ),
      );
    } else {
      unawaited(
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => GeneratedQRCodeViewer(caveUuid: widget.caveUuid),
          ),
        ),
      );
    }
  }

  /// Opens the surface map with this cave's places highlighted among the
  /// places of all other caves. In selection mode only the checked places
  /// are highlighted, otherwise the ones left visible by the filter.
  void _openCaveMap() {
    final targetPlaces = _listController.selectionMode
        ? _listController.selectedItems
        : _listController.filteredItems;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CaveMapPage(
          focusPlaceUuids: {for (final place in targetPlaces) place.uuid},
          highlightFocus: true,
        ),
      ),
    );
  }

  Future<void> _openRasterMapPlaceSelector() async {
    final rasterMaps = await ref
        .read(rasterMapRepositoryProvider)
        .getRasterMaps(widget.caveUuid);
    if (rasterMaps.isEmpty) {
      if (mounted)
        SnackBarService.showWarning(LocServ.inst.t('no_raster_maps_for_cave'));
      return;
    }
    if (_cavePlaces.isEmpty) {
      if (mounted)
        SnackBarService.showWarning(LocServ.inst.t('no_cave_places'));
      return;
    }
    final rm = rasterMaps.first;
    final cavePlacesWithDefs = await ref
        .read(definitionRepositoryProvider)
        .getCavePlacesWithDefinitionsForRasterMap(widget.caveUuid, rm.uuid);
    final firstPlaceId = _cavePlaces.first.uuid;
    final existing = await ref
        .read(definitionRepositoryProvider)
        .findDefinition(firstPlaceId, rm.uuid);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RasterMapPlaceSelectorPage(
          rasterMap: rm,
          cavePlaceUuid: firstPlaceId,
          cavePlacesWithDefinitions: cavePlacesWithDefs,
          existingDefinition: existing,
          initialTapDefinesNewPoint: false,
        ),
      ),
    );
    if (mounted) await _loadCavePlaces();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final show = _scrollController.position.maxScrollExtent > 0;
    if (show != _showDownArrow) setState(() => _showDownArrow = show);
  }

  @override
  void dispose() {
    _qrCodeController.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _cavePlacesSub?.cancel();
    _tripChangesSub?.cancel();
    _listController.dispose();
    _qrScanLongPressTimer?.cancel();
    _manualQrSearchController.dispose();
    _tripService.activeTripIdNotifier.removeListener(_onTripStateChanged);
    super.dispose();
  }

  void _startQrScanLongPress() {
    _qrScanLongPressTimer?.cancel();
    _qrScanLongPressTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) _showManualQrSearchDialog();
    });
  }

  void _cancelQrScanLongPress() {
    _qrScanLongPressTimer?.cancel();
    _qrScanLongPressTimer = null;
  }

  Future<void> _showManualQrSearchDialog() async {
    _manualQrSearchController.clear();
    final confirmed = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('manual_qr_search')),
        content: TextField(
          controller: _manualQrSearchController,
          autofocus: true,
          decoration: InputDecoration(
            labelText: LocServ.inst.t('qr_code_identifier'),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(LocServ.inst.t('cancel')),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.pop(ctx, _manualQrSearchController.text.trim()),
            child: Text(
              LocServ.inst.t('search_place_by_qr_code_by_identifier'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != null && confirmed.isNotEmpty && mounted) {
      await _onScan(confirmed);
    }
  }

  Future<void> _loadCave() async {
    // An ambiguous scanned or linked code prefers the last open cave.
    unawaited(_rememberOpenCave());
    try {
      _cave = await ref.read(caveRepositoryProvider).findById(widget.caveUuid);
    } catch (e, st) {
      AppLogger.of(
        'CavePlacesListPage',
      ).warning('reading the cave failed', e, st);
      if (mounted) setState(() => _caveFailed = true);
      return;
    }
    if (!mounted) return;
    setState(() => _caveFailed = false);
  }

  Future<void> _rememberOpenCave() async {
    try {
      await ref
          .read(configurationRepositoryProvider)
          .writeString(lastOpenCaveKey, widget.caveUuid.toString());
    } catch (e, st) {
      AppLogger.of(
        'CavePlacesListPage',
      ).warning('remembering the open cave failed', e, st);
    }
  }

  Future<void> _loadCavePlaces() => _placesReload.request();

  Future<void> _fetchCavePlaces() async {
    try {
      await _readCavePlaces();
    } catch (e, st) {
      // Keeping the old list would show places that may no longer be there,
      // and an empty one would say there are none.
      AppLogger.of(
        'CavePlacesListPage',
      ).warning('reading the cave places failed', e, st);
      if (mounted) setState(() => _placesFailed = true);
    }
  }

  Future<void> _readCavePlaces() async {
    // A reload queued behind one that was running can start after the page
    // has gone, when `ref` can no longer be read.
    if (!mounted) return;
    AppLogger.of(
      'CavePlacesListPage',
    ).fine('_loadCavePlaces() for caveUuid=${widget.caveUuid}');
    final rasterMapRepository = ref.read(rasterMapRepositoryProvider);
    final definitionRepository = ref.read(definitionRepositoryProvider);

    final cavePlaces = await ref
        .read(cavePlaceRepositoryProvider)
        .getCavePlaces(widget.caveUuid);
    if (!mounted) return;
    await _loadCaveAreas();

    // Compute raster maps count and how many raster maps have definitions for each cave place
    final rasterMaps = await rasterMapRepository.getRasterMaps(widget.caveUuid);
    final rasterMapIds = rasterMaps.map((r) => r.uuid).toList();

    Map<Uuid, Set<Uuid>> placeToRasters = {};
    if (rasterMapIds.isNotEmpty) {
      final defs = await definitionRepository.getDefinitionsForRasterMaps(
        rasterMapIds,
      );
      for (final d in defs) {
        final cpId = d.cavePlaceUuid;
        final rmId = d.rasterMapUuid;
        placeToRasters.putIfAbsent(cpId, () => <Uuid>{}).add(rmId);
      }
    }

    if (!mounted) return;
    setState(() {
      _placesFailed = false;
      _cavePlaces = cavePlaces;
      _rasterMapsCountForCave = rasterMapIds.length;
      _definitionCountByPlace = {
        for (var cp in cavePlaces)
          cp.uuid: (placeToRasters[cp.uuid]?.length ?? 0),
      };
    });

    // Update arrow visibility after layout
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollController.hasClients) {
        final canScroll = _scrollController.position.maxScrollExtent > 0;
        if (_showDownArrow != canScroll) {
          setState(() {
            _showDownArrow = canScroll;
          });
        }
      }
    });
  }

  Future<void> _loadCaveAreas() async {
    try {
      final areas = await ref
          .read(caveRepositoryProvider)
          .getCaveAreas(widget.caveUuid);
      _areaTitles = {for (var a in areas) a.uuid: a.title};
    } catch (e, st) {
      AppLogger.of(
        'CavePlacesListPage',
      ).warning('_loadCaveAreas failed', e, st);
      _areaTitles = {};
    }
  }

  Future<void> _showDefinitionsReport(Uuid cavePlaceUuid) async {
    // Load raster maps for cave and check if definition exists for each
    final rasterMaps = await ref
        .read(rasterMapRepositoryProvider)
        .getRasterMaps(widget.caveUuid);
    final pinned = await ref
        .read(definitionRepositoryProvider)
        .mapUuidsPinning(cavePlaceUuid);
    final List<Map<String, dynamic>> rows = [
      for (final rm in rasterMaps)
        {'rasterMap': rm, 'defined': pinned.contains(rm.uuid)},
    ];

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(LocServ.inst.t('definitions_report_title')),
        content: SizedBox(
          width: double.maxFinite,
          height: ((rows.length * 72).clamp(120, 400)).toDouble(),
          child: rows.isEmpty
              ? Center(child: Text(LocServ.inst.t('no_raster_maps_for_cave')))
              : ListView.separated(
                  itemCount: rows.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final rm = rows[index]['rasterMap'] as RasterMap;
                    final defined = rows[index]['defined'] as bool;
                    return InkWell(
                      onTap: () async {
                        Navigator.pop(context);
                        final existing = await ref
                            .read(definitionRepositoryProvider)
                            .findDefinition(cavePlaceUuid, rm.uuid);
                        final cavePlacesWithDefs = await ref
                            .read(definitionRepositoryProvider)
                            .getCavePlacesWithDefinitionsForRasterMap(
                              widget.caveUuid,
                              rm.uuid,
                            );
                        if (!context.mounted) return;
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => RasterMapPlaceSelectorPage(
                              rasterMap: rm,
                              cavePlaceUuid: cavePlaceUuid,
                              cavePlacesWithDefinitions: cavePlacesWithDefs,
                              existingDefinition: existing,
                              initialTapDefinesNewPoint: false,
                            ),
                          ),
                        );
                        if (mounted) await _loadCavePlaces();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: 6,
                          horizontal: 4,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  defined
                                      ? Icons.check_circle
                                      : Icons.remove_circle_outline,
                                  color: defined ? Colors.green : Colors.red,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Icon(
                                  Icons.open_in_new,
                                  size: 18,
                                  color: AppColors.of(context).mutedText,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              rm.title,
                              style: const TextStyle(fontSize: 14),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(LocServ.inst.t('close')),
          ),
        ],
      ),
    );
  }

  Future<void> _deleteCavePlace(Uuid id) async {
    try {
      await ref.read(cavePlaceRepositoryProvider).deleteCavePlace(id);
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('cave_place_deleted'));
      }
    } catch (e, st) {
      AppLogger.of('CavePlacesList').warning('place not deleted', e, st);
      SnackBarService.showError(LocServ.inst.t('cave_place_delete_failed'));
    } finally {
      unawaited(_loadCavePlaces());
    }
  }

  /// Adds the warning that a deletion travels to the installation holding
  /// the item, so the caver is told before rather than after.
  static String _withDeleteTravels(String question, String? installation) =>
      <String>[
        question,
        if (installation != null)
          LocServ.inst.t('silexgis_delete_travels', <String, String>{
            'server': installation,
          }),
      ].join('\n\n');

  Future<void> _confirmDeleteCavePlace(Uuid id) async {
    final installation = await ref
        .read(silexgisServerPresenceProvider)
        .holdingInstallation(id);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(
          _withDeleteTravels(
            LocServ.inst.t('delete_place_confirm'),
            installation,
          ),
        ),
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
      await _deleteCavePlace(id);
    }
  }

  Future<void> _onScan(String code) async {
    final result = await ref
        .read(qrCodeLookupHandlerProvider)
        .handleScannedCode(context, code, currentCaveId: widget.caveUuid);
    if (result != null && mounted) unawaited(_loadCavePlaces());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_cave?.title ?? LocServ.inst.t('loading')),
            // One line for both: the bar has no room for a third.
            ProtectedCaveMark(
              caveUuid: widget.caveUuid,
              beside: switch (_surfaceAreaTitles[_cave?.surfaceAreaUuid]) {
                final area? => Text(
                  area,
                  style: const TextStyle(fontSize: 12, color: Colors.grey),
                  overflow: TextOverflow.ellipsis,
                ),
                null => null,
              },
            ),
          ],
        ),
        actions: [
          ViewInModelButton(caveUuid: widget.caveUuid),
          // Documents linked to the cave itself (not to any individual place).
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
                      caveUuid: widget.caveUuid,
                      caveTitle: _cave?.title ?? '',
                    ),
                  ),
                ),
              );
            },
          ),
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: Stack(
        children: [
          _pinTopControls
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: _buildTopControls(),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: _buildPlacesBody(),
                      ),
                    ),
                  ],
                )
              : SingleChildScrollView(
                  controller: _scrollController,
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [_buildTopControls(), _buildPlacesBody()],
                    ),
                  ),
                ),
          // overlay down-arrow (bottom-center) — visible while content is scrollable
          if (_showDownArrow)
            Positioned(
              left: 0,
              right: 0,
              bottom: 12,
              child: IgnorePointer(
                ignoring: true,
                child: Center(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: _showDownArrow ? 1.0 : 0.0,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(
                        color: Colors.black45,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.arrow_downward,
                        size: 18,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTopControls() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // toolbarsection (icon-only)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Listener(
                onPointerDown: enableQrManualInput
                    ? (_) => _startQrScanLongPress()
                    : null,
                onPointerUp: enableQrManualInput
                    ? (_) => _cancelQrScanLongPress()
                    : null,
                onPointerCancel: enableQrManualInput
                    ? (_) => _cancelQrScanLongPress()
                    : null,
                child: IconActionButton(
                  onPressed: () async {
                    final result = await ref
                        .read(qrCodeLookupHandlerProvider)
                        .openAndHandle(context, currentCaveId: widget.caveUuid);
                    if (result != null && mounted) unawaited(_loadCavePlaces());
                  },
                  icon: Icons.qr_code_scanner,
                  tooltip: LocServ.inst.t('scan_qr'),
                ),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                key: tourKeys['add'],
                onPressed: () async {
                  final result = await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CavePlacePage(caveUuid: widget.caveUuid),
                    ),
                  );
                  if (result == true) unawaited(_loadCavePlaces());
                },
                icon: Icons.add,
                tooltip: LocServ.inst.t('add_cave_place'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: () async {
                  final result = await AppRoutes.pushRasterMaps(
                    context,
                    widget.caveUuid,
                  );
                  if (result == true) unawaited(_loadCavePlaces());
                },
                icon: Icons.map,
                tooltip: LocServ.inst.t('view_raster_maps'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: _openCaveMap,
                icon: Icons.travel_explore,
                tooltip: LocServ.inst.t('open_cave_map'),
              ),
              TerrainViewButton(
                page: () => TerrainViewPage(
                  title: _cave?.title,
                  caveUuid: widget.caveUuid,
                ),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: _printQRCodes,
                icon: Icons.print,
                tooltip: LocServ.inst.t('print_qr_codes'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: () {
                  setState(() {
                    _showManualQrSection = !_showManualQrSection;
                  });
                },
                icon: Icons.qr_code_rounded,
                tooltip: LocServ.inst.t('manual_qr_search'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconButton(
                icon: const Icon(Icons.layers),
                tooltip: LocServ.inst.t('manage_cave_areas'),
                onPressed: () async {
                  final result = await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CaveAreasPage(caveUuid: widget.caveUuid),
                    ),
                  );
                  if (result == true) unawaited(_loadCavePlaces());
                },
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: _openRasterMapPlaceSelector,
                icon: Icons.push_pin,
                tooltip: LocServ.inst.t('raster_map_place_selector'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: () async {
                  final result = await Navigator.push<bool?>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          CSVCavePlacesImportPage(caveUuid: widget.caveUuid),
                    ),
                  );
                  if (result == true) unawaited(_loadCavePlaces());
                },
                icon: Icons.upload_file,
                tooltip: LocServ.inst.t('csv_import_places'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: () async {
                  await PlaceCodeBatchUi.run(
                    context,
                    runner: ref.read(placeCodeBatchRunnerProvider),
                    scope: PerCaveScope(widget.caveUuid),
                    confirmTitle: LocServ.inst.t('generate_codes'),
                    confirmBody: LocServ.inst.t('generate_codes_confirm_cave'),
                  );
                },
                icon: Icons.auto_awesome,
                tooltip: LocServ.inst.t('generate_codes'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              IconActionButton(
                onPressed: _generatePlaceQrRange,
                icon: Icons.qr_code_2,
                tooltip: LocServ.inst.t('generate_place_qr_range'),
              ),
              const SizedBox(width: TOOLBAR_BUTTON_SPACING),
              PopupMenuButton<String>(
                icon: const Icon(Icons.home_filled),
                tooltip: LocServ.inst.t('cave_management'),
                padding: EdgeInsets.zero,
                onSelected: (value) => onScreenMenuItemSelected(value),
                itemBuilder: (context) => [
                  PopupMenuItem<String>(
                    value: 'edit_cave',
                    child: Row(
                      children: [
                        const Icon(Icons.edit_note, size: 20),
                        const SizedBox(width: 8),
                        Text(LocServ.inst.t('edit_cave')),
                      ],
                    ),
                  ),
                  if (BuildConfig.beaconsEnabled)
                    PopupMenuItem<String>(
                      value: 'beacons',
                      child: Row(
                        children: [
                          const Icon(Icons.bluetooth, size: 20),
                          const SizedBox(width: 8),
                          Text(LocServ.inst.t('cave_beacons_title')),
                        ],
                      ),
                    ),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete,
                          size: 20,
                          color: AppColors.of(
                            context,
                          ).legible(Colors.red.shade700),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          LocServ.inst.t('delete_cave'),
                          style: TextStyle(
                            color: AppColors.of(
                              context,
                            ).legible(Colors.red.shade700),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 4),

        if (_pastTripsCount > 0)
          PastTripsButton(
            pastTripsCount: _pastTripsCount,
            onPressed: () async {
              await AppRoutes.pushCaveTripList(context, widget.caveUuid);
              unawaited(_loadTripCount());
            },
          ),

        if (_showManualQrSection)
          Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _qrCodeController,
                      decoration: InputDecoration(
                        labelText: LocServ.inst.t('qr_code_identifier'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: () {
                      final code = _qrCodeController.text.trim();
                      if (code.isNotEmpty) {
                        _onScan(code);
                      }
                    },
                    child: Text(
                      LocServ.inst.t('search_place_by_qr_code_by_identifier'),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
          ),
        const SizedBox(height: 2),
      ],
    );
  }

  Widget _buildPlacesBody() => _caveFailed || _placesFailed
      ? LoadErrorView(
          onRetry: () {
            setState(() {
              _caveFailed = false;
              _placesFailed = false;
            });
            unawaited(_loadCave());
            unawaited(_loadCavePlaces());
          },
        )
      : _buildPlacesList();

  Widget _buildPlacesList() {
    return FilterableList<CavePlace>(
      headerKey: tourKeys['list'],
      headerLabelText: '${LocServ.inst.t('cave_place')}:',
      items: _cavePlaces,
      keyOf: (cp) => cp.uuid,
      controller: _listController,
      scrollController: _scrollController,
      filterHintText: LocServ.inst.t('filter_cave_places'),
      persistKey: 'cave_places_list_sort',
      initialSort: const FilterableListSortSpec(
        primaryFieldId: 'last_modified',
        primaryAscending: false,
      ),
      sortFields: [
        FilterableListSortField<CavePlace>(
          id: 'last_modified',
          label: LocServ.inst.t('sort_last_modified'),
          compare: (a, b) => (a.updatedAt ?? 0).compareTo(b.updatedAt ?? 0),
        ),
        FilterableListSortField<CavePlace>(
          id: 'title',
          label: LocServ.inst.t('title'),
          compare: (a, b) => compareNames(a.title, b.title),
          groupKeyOf: (cp) => nameGroupKey(cp.title),
        ),
        FilterableListSortField<CavePlace>(
          id: 'cave_area',
          label: LocServ.inst.t('cave_area'),
          compare: (a, b) {
            final at = a.caveAreaUuid != null
                ? (_areaTitles[a.caveAreaUuid] ?? '')
                : '';
            final bt = b.caveAreaUuid != null
                ? (_areaTitles[b.caveAreaUuid] ?? '')
                : '';
            return compareNames(at, bt);
          },
          groupKeyOf: (cp) => cp.caveAreaUuid != null
              ? (_areaTitles[cp.caveAreaUuid] ?? '')
              : '',
        ),
        FilterableListSortField<CavePlace>(
          id: 'depth',
          label: LocServ.inst.t('sort_depth'),
          // Treat null depth as +infinity so unspecified entries sort last
          // when ascending.
          compare: (a, b) => (a.depthInCave ?? double.infinity).compareTo(
            b.depthInCave ?? double.infinity,
          ),
        ),
        FilterableListSortField<CavePlace>(
          id: 'qr_code_identifier',
          label: LocServ.inst.t('qr_code_identifier'),
          // Null PCIs sort last on ascending.
          compare: (a, b) {
            final av = a.placeCodeIdentifier;
            final bv = b.placeCodeIdentifier;
            if (av == null && bv == null) return 0;
            if (av == null) return 1;
            if (bv == null) return -1;
            return av.compareTo(bv);
          },
        ),
        FilterableListSortField<CavePlace>(
          id: 'is_entrance',
          label: LocServ.inst.t('sort_is_entrance'),
          // Main entrance > entrance > non-entrance, so ascending puts
          // non-entrances first; descending puts main entrances first.
          compare: (a, b) {
            int rank(CavePlace p) =>
                p.isMainEntrance == 1 ? 2 : (p.isEntrance == 1 ? 1 : 0);
            return rank(a).compareTo(rank(b));
          },
          groupKeyOf: (cp) {
            if (cp.isMainEntrance == 1) return LocServ.inst.t('main_entrance');
            if (cp.isEntrance == 1) return LocServ.inst.t('entrance');
            return LocServ.inst.t('sort_non_entrance');
          },
        ),
        FilterableListSortField<CavePlace>(
          id: 'has_qr_code',
          label: LocServ.inst.t('sort_has_qr_code'),
          compare: (a, b) {
            final av = a.placeCodeIdentifier != null ? 1 : 0;
            final bv = b.placeCodeIdentifier != null ? 1 : 0;
            return av.compareTo(bv);
          },
          groupKeyOf: (cp) => cp.placeCodeIdentifier != null
              ? LocServ.inst.t('sort_has_qr_code_yes')
              : LocServ.inst.t('sort_has_qr_code_no'),
        ),
        FilterableListSortField<CavePlace>(
          id: 'definitions_count',
          label: LocServ.inst.t('sort_definitions_count'),
          compare: (a, b) => (_definitionCountByPlace[a.uuid] ?? 0).compareTo(
            _definitionCountByPlace[b.uuid] ?? 0,
          ),
        ),
      ],
      filter: (cp, qLower) {
        if (cp.title.toLowerCase().contains(qLower)) return true;
        if (cp.placeCodeIdentifier?.toLowerCase().contains(qLower) ?? false) {
          return true;
        }
        final areaTitle = (cp.caveAreaUuid != null)
            ? (_areaTitles[cp.caveAreaUuid] ?? '')
            : '';
        return areaTitle.toLowerCase().contains(qLower);
      },
      onBulkDelete: _deleteSelectedPlaces,
      onItemTap: (cp) async {
        final result = await AppRoutes.pushCavePlace(
          context,
          caveUuid: widget.caveUuid,
          cavePlaceUuid: cp.uuid,
        );
        if (result == true) unawaited(_loadCavePlaces());
      },
      itemDecoration: (context, cp, child) {
        final bool isMainEntrance = cp.isMainEntrance == 1;
        final bool isEntrance = isMainEntrance || cp.isEntrance == 1;
        return ColoredBox(
          color: isEntrance
              ? AppColors.of(context).highlightedRowBackground
              : const Color(0x00000000),
          child: child,
        );
      },
      itemBuilder: (context, cp, _) {
        final bool isMainEntrance = cp.isMainEntrance == 1;
        final bool isEntrance = isMainEntrance || cp.isEntrance == 1;
        return Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (isMainEntrance) ...[
                        const Icon(
                          Icons.door_front_door,
                          size: 15,
                          color: Colors.blue,
                        ),
                        const SizedBox(width: 4),
                      ] else if (isEntrance) ...[
                        Icon(
                          Icons.door_front_door_outlined,
                          size: 15,
                          color: AppColors.of(context).mutedText,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          cp.title,
                          style: const TextStyle(fontSize: 16),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  if (isMainEntrance)
                    Text(
                      LocServ.inst.t('main_entrance'),
                      style: const TextStyle(fontSize: 11, color: Colors.blue),
                    )
                  else if (isEntrance)
                    Text(
                      LocServ.inst.t('entrance'),
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.of(context).mutedText,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 4.0, right: 2.0),
              child: PlaceQrStatusIcon(hasCode: cp.placeCodeIdentifier != null),
            ),
            PlaceMapStatusChip(
              count: _definitionCountByPlace[cp.uuid] ?? 0,
              totalMaps: _rasterMapsCountForCave,
              onTap: () => _showDefinitionsReport(cp.uuid),
            ),
            IconActionButton(
              onPressed: () => _confirmDeleteCavePlace(cp.uuid),
              icon: Icons.delete,
              tooltip: LocServ.inst.t('delete_cave_place'),
            ),
          ],
        );
      },
    );
  }
}
