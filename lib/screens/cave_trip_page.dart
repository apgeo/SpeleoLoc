import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/screens/cave_model/view_in_model_button.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/storage/save_dialog_service.dart';
import 'package:flutter/rendering.dart';
import 'package:intl/intl.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_trip/trip_details_page.dart';
import 'package:speleoloc/screens/cave_trip/trip_log_stale_banner.dart';
import 'package:speleoloc/screens/cave_trip/trip_point_actions.dart';
import 'package:speleoloc/screens/cave_trip/trip_point_pictures_sheet.dart';
import 'package:speleoloc/screens/cave_trip/trip_point_row.dart';
import 'package:speleoloc/screens/cave_trip/trip_restart_dialog.dart';
import 'package:speleoloc/screens/cave_trip/trip_window_dialog.dart';
import 'package:speleoloc/screens/cave_trip/trip_log_update_prompt.dart';
import 'package:speleoloc/services/trip_participants.dart';
import 'package:speleoloc/state/raster_map_reselection.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/coalescing_runner.dart';
import 'package:speleoloc/utils/file_name_text.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/end_trip_dialog.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/widgets/log_points_scanner.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/protected_caves/confirm_protected_export.dart';
import 'package:speleoloc/widgets/raster_map/drawn_places_reporter.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_pins_gate.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_screen_mixin.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/text_prompt_dialog.dart';
import 'package:speleoloc/utils/app_colors.dart';

class CaveTripPage extends ConsumerStatefulWidget {
  const CaveTripPage({super.key, required this.tripUuid});
  final Uuid tripUuid;

  @override
  ConsumerState<CaveTripPage> createState() => _CaveTripPageState();
}

class _CaveTripPageState extends ConsumerState<CaveTripPage>
    with
        TickerProviderStateMixin,
        AppBarMenuMixin<CaveTripPage>,
        ProductTourMixin<CaveTripPage>,
        RasterMapScreenMixin<CaveTripPage> {
  @override
  String get tourId => 'cave_trip';
  @override
  final tourKeys = TourKeySet(['toolbar', 'map', 'menu']);
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'toolbar',
      titleLocKey: 'tour_cave_trip_toolbar_title',
      bodyLocKey: 'tour_cave_trip_toolbar_body',
    ),
    const TourStepDef(
      keyId: 'map',
      titleLocKey: 'tour_cave_trip_map_title',
      bodyLocKey: 'tour_cave_trip_map_body',
      align: ContentAlign.top,
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_cave_trip_menu_title',
      bodyLocKey: 'tour_cave_trip_menu_body',
    ),
  ];
  CaveTrip? _trip;
  bool _loadFailed = false;
  Cave? _cave;
  List<CaveTripPoint> _points = [];
  Map<Uuid, CavePlace> _placesById = {};

  /// The pictures bound to each point — what the media import attached to
  /// the stop it created. Points with none are absent.
  Map<Uuid, List<DocumentationFile>> _pointDocs = {};

  // Raster map state for the trip map view
  List<RasterMap> _rasterMaps = [];
  RasterMap? _selectedRasterMap;
  List<CavePlaceWithDefinition> _placesWithDefs = [];

  /// The places as the map editor last drew them. On a server's reduced
  /// picture their points sit elsewhere than stored, so centering and fitting
  /// read them here.
  List<CavePlaceWithDefinition> _drawnPlaces = [];
  File? _rasterImageFile;
  final Map<String, ImageProvider> _imageProviderCache = {};
  final GlobalKey<RasterMapNavBarState> _navBarKey =
      GlobalKey<RasterMapNavBarState>();
  bool _navBarShowMaps = true;
  bool _navBarShowPlaces = true;
  Uuid? _selectedPlaceId;
  late final TripPointActions _pointActions = TripPointActions(ref);
  CavePlaceSortOption _cavePlaceSortOption = const CavePlaceSortOption();
  final RasterMapPlacePointEditorController _editorController =
      RasterMapPlacePointEditorController(
        showLegend: false,
        showZoomControls: true,
        gestureZoomEnabled: true,
      );

  /// false = list view, true = map view
  bool _showMapView = false;

  /// When true the AppBar is hidden (full-screen map mode).
  bool _isFullScreen = false;

  // Route playback animation state
  bool _isPlayingRoute = false;

  /// A map image is being saved; the export button waits for it.
  bool _exportingMap = false;
  int _animatedPointCount = 0;
  AnimationController? _playbackController;

  // Export map key
  final GlobalKey _mapRepaintKey = GlobalKey();

  /// The trip shown is the one recording on this device. An open trip is
  /// not necessarily that one: another phone's recording arrives open
  /// through sync, and Stop or Pause on it must not reach the trip this
  /// device is recording.
  bool get _isActive {
    final trip = _trip;
    return trip != null &&
        trip.tripEndedAt == null &&
        trip.uuid == _tripService.activeTripIdNotifier.value;
  }

  /// Open, but not recording here: another phone's recording, or one this
  /// device left open without tracking it.
  bool get _isOpenElsewhere => _trip?.tripEndedAt == null && !_isActive;

  /// Whether an installation handed this trip down as another phone's.
  bool _received = false;

  /// The named caver of each received scan made by someone other than the
  /// recording's own caver.
  Map<Uuid, String> _scannedBy = const <Uuid, String>{};

  /// Not known to be another phone's recording, so ending it here cannot cut
  /// one short: this device recorded it, or no device was stored with it,
  /// and then nobody but the caver here can close it. A recording received
  /// from an installation is stored with no device too, yet is another
  /// phone's: ending it here would be sent up and end it there.
  bool get _notRecordedElsewhere {
    if (_received) return false;
    final device = _trip?.deviceUuid;
    return device == null ||
        device == ref.read(currentUserServiceProvider).deviceUuid.value;
  }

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
    AppMenuItem(
      value: 'media_points',
      icon: Icons.photo_library_outlined,
      label: LocServ.inst.t('trip_media_title'),
    ),
    AppMenuItem(
      value: 'trip_details',
      icon: Icons.group_outlined,
      label: LocServ.inst.t('trip_details_title'),
    ),
    AppMenuItem(
      value: 'edit_trip_times',
      icon: Icons.schedule,
      label: LocServ.inst.t('trip_window_title'),
    ),
    AppMenuItem(
      value: 'rename_trip',
      icon: Icons.edit,
      label: LocServ.inst.t('trip_rename'),
    ),
    AppMenuItem(
      value: 'delete_trip',
      icon: Icons.delete,
      label: LocServ.inst.t('trip_delete'),
    ),
  ];

  @override
  void onScreenMenuItemSelected(String value) async {
    if (value == 'filter_cave_places') {
      _editorController.toggleCavePlaceFilter();
    } else if (value == 'sort_cave_places') {
      _editorController.ensurePlacesListVisible();
      await _showCavePlacesSortDialog();
    } else if (value == 'sort_raster_maps') {
      _editorController.ensureMapsListVisible();
      await _showRasterMapSortDialog();
    } else if (value == 'manage_raster_maps') {
      _editorController.ensureMapsListVisible();
      await _openRasterMapsPage();
    } else if (value == 'media_points') {
      await _openMediaPoints();
    } else if (value == 'trip_details') {
      await _openDetails();
    } else if (value == 'edit_trip_times') {
      await _editTripTimes();
    } else if (value == 'rename_trip') {
      await _renameTrip();
    } else if (value == 'delete_trip') {
      await _deleteTrip();
    }
  }

  // Kept from initState rather than read again in dispose: by the time
  // dispose runs, `ref` can no longer be used, and the read there threw —
  // leaving this page's listener attached to the long-lived service.
  late final CaveTripService _tripService;
  StreamSubscription<void>? _tripChangesSub;

  /// Reloads run one at a time: a burst of writes (a sync, points logged in
  /// quick succession) would otherwise start overlapping reads that can
  /// finish out of order and show the older one.
  late final CoalescingRunner _reloads = CoalescingRunner(_reload);

  /// Set once the page is on its way out because its trip is gone, so a
  /// reload that finds it missing does not pop the route beneath as well.
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _editorController.externalNavBarKey = _navBarKey;
    _sortsLoaded = _loadSortOptions();
    _load();
    _tripService = ref.read(caveTripServiceProvider);
    _tripService.activeTripIdNotifier.addListener(_onTripStateChanged);
    _tripService.isPausedNotifier.addListener(_onTripStateChanged);
    // Points arrive from outside this page too — the status strip, a
    // beacon, a deep link, a sync — so follow every trip write.
    _tripChangesSub = ref
        .read(caveTripRepositoryProvider)
        .watchTripChanges()
        .listen((_) => _onTripStateChanged());
  }

  @override
  void dispose() {
    _tripChangesSub?.cancel();
    _tripService.activeTripIdNotifier.removeListener(_onTripStateChanged);
    _tripService.isPausedNotifier.removeListener(_onTripStateChanged);
    _playbackController?.dispose();
    _editorController.detach();
    _imageProviderCache.clear();
    super.dispose();
  }

  void _onTripStateChanged() {
    if (mounted) unawaited(_load());
  }

  Future<void> _load() => _reloads.request();

  Future<void> _reload() async {
    if (!mounted || _leaving) return;
    try {
      await _readAndShow();
    } catch (e, st) {
      log.warning('loading the trip failed', e, st);
      // A reload that fails leaves the trip on screen as it was; only a
      // first load has nothing to show instead.
      if (mounted && _trip == null) setState(() => _loadFailed = true);
    }
  }

  Future<void> _readAndShow() async {
    final trip = await ref
        .read(caveTripRepositoryProvider)
        .findById(widget.tripUuid);
    if (trip == null) {
      _leaveDeletedTrip();
      return;
    }
    final cave = await ref.read(caveRepositoryProvider).findById(trip.caveUuid);
    final points = await ref
        .read(caveTripRepositoryProvider)
        .getTripPoints(widget.tripUuid);
    final pointDocs = await ref
        .read(caveTripRepositoryProvider)
        .getTripPointDocuments(widget.tripUuid);
    final placeIds = points
        .map((p) => p.cavePlaceUuid)
        .whereType<Uuid>()
        .toSet()
        .toList();
    Map<Uuid, CavePlace> placesById = {};
    if (placeIds.isNotEmpty) {
      final places = await ref
          .read(cavePlaceRepositoryProvider)
          .findByIds(placeIds);
      placesById = {for (var p in places) p.uuid: p};
    }

    final origin = ref.read(silexgisTripOriginServiceProvider);
    final received = await origin.isReceived(trip.uuid);
    final scannedBy = await origin.scannedBy(trip.uuid);

    // Load raster maps for the cave
    List<RasterMap> rasterMaps = [];
    if (cave != null) {
      rasterMaps = await ref
          .read(rasterMapRepositoryProvider)
          .getRasterMaps(cave.uuid);
    }
    await _sortsLoaded;

    if (mounted) {
      final sorted = _editorController.sortOption.apply(
        rasterMaps,
        _placesWithDefs,
      );
      // The map shown may be gone — deleted in "Manage raster maps" or by
      // a sync — and its places would then be drawn over no map at all.
      final selected = reselectRasterMap(sorted, _selectedRasterMap?.uuid);
      final selectionMoved = selected?.uuid != _selectedRasterMap?.uuid;
      setState(() {
        _loadFailed = false;
        _trip = trip;
        _received = received;
        _scannedBy = scannedBy;
        _cave = cave;
        _points = points;
        _placesById = placesById;
        _pointDocs = pointDocs;
        _rasterMaps = sorted;
        _selectedRasterMap = selected;
        if (selected == null) {
          _placesWithDefs = [];
          _rasterImageFile = null;
        }
      });
      if (selectionMoved && selected != null) await _loadRasterMapData();
    }
  }

  /// The trip went — deleted by a sync while the page was open. A dialog
  /// may sit over the page, and popping would close that instead.
  void _leaveDeletedTrip() {
    if (!mounted || _leaving) return;
    _leaving = true;
    final route = ModalRoute.of(context);
    if (route == null || route.isCurrent) {
      Navigator.pop(context);
    } else if (route.isActive) {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> _loadRasterMapData() async {
    final rm = _selectedRasterMap;
    final cave = _cave;
    if (rm == null || cave == null) return;

    final defs = await ref
        .read(rasterMapRepositoryProvider)
        .getCavePlacesWithDefinitionsForRasterMap(cave.uuid, rm.uuid);

    File? imageFile;
    try {
      final path = await getDocumentsFilePath(rm.fileName);
      final f = File(path);
      if (f.existsSync()) imageFile = f;
    } catch (e, st) {
      log.warning('raster image file lookup failed for ${rm.fileName}', e, st);
    }

    if (mounted) {
      setState(() {
        _placesWithDefs = _cavePlaceSortOption.apply(defs, const {}, const {});
        _rasterImageFile = imageFile;
      });
    }
  }

  // --- Playback ---

  void _startPlayback() {
    if (_points.isEmpty) return;
    _playbackController?.dispose();
    final totalPoints = _points.length;
    // ~800ms per point
    final duration = Duration(milliseconds: 800 * totalPoints);
    _playbackController = AnimationController(vsync: this, duration: duration)
      ..addListener(() {
        final count = (_playbackController!.value * totalPoints).ceil().clamp(
          0,
          totalPoints,
        );
        if (count != _animatedPointCount) {
          setState(() => _animatedPointCount = count);
        }
      })
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          setState(() => _isPlayingRoute = false);
        }
      })
      ..forward(from: 0.0);
    setState(() {
      _isPlayingRoute = true;
      _animatedPointCount = 0;
    });
  }

  void _stopPlayback() {
    _playbackController?.stop();
    setState(() {
      _isPlayingRoute = false;
      _animatedPointCount = _points.length;
    });
  }

  // --- Zoom to trip extent ---

  void _zoomToTripExtent() {
    final imagePoints = <Offset>[];
    for (final pt in _points) {
      final cpwd = _drawnPlaces
          .where((c) => c.cavePlace.uuid == pt.cavePlaceUuid)
          .firstOrNull;
      final def = cpwd?.definition;
      if (def != null && def.xCoordinate != null && def.yCoordinate != null) {
        imagePoints.add(
          Offset(def.xCoordinate!.toDouble(), def.yCoordinate!.toDouble()),
        );
      }
    }
    if (imagePoints.isNotEmpty) {
      _editorController.zoomToFitPoints(imagePoints);
    }
  }

  // --- Export map as image ---

  /// Saves the map as a PNG where the caver picks: the app's own documents
  /// folder cannot be reached from outside the app on a phone.
  Future<void> _exportMapImage() async {
    if (_exportingMap) return;
    final boundary =
        _mapRepaintKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    if (!await confirmProtectedExport(
      context,
      ref.read(protectedCavesServiceProvider),
      LeavingTrip(widget.tripUuid),
    )) {
      return;
    }
    if (!mounted) return;
    setState(() => _exportingMap = true);
    try {
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null || !mounted) return;

      final tripTitle = fileNameText(_trip?.title ?? '', fallback: 'trip');
      final ts = DateTime.now().millisecondsSinceEpoch;
      final saved = await const SaveDialogService().save(
        dialogTitle: LocServ.inst.t('trip_export_map'),
        fileName: 'trip_map_${tripTitle}_$ts.png',
        bytes: byteData.buffer.asUint8List(),
      );
      if (saved != null && mounted) {
        SnackBarService.showSuccess(
          '${LocServ.inst.t('trip_map_exported')}: $saved',
        );
      }
    } catch (e, st) {
      AppLogger.of('CaveTripPage').warning('exporting the map failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('trip_map_export_failed'));
      }
    } finally {
      if (mounted) setState(() => _exportingMap = false);
    }
  }

  Future<void> _exportTripReport() async {
    // Read the stored log rather than the one loaded with the page: the log
    // page may have saved a newer one moments ago.
    final trip = await ref
        .read(caveTripRepositoryProvider)
        .findById(widget.tripUuid);
    if (trip == null || !mounted) return;

    final log = trip.log;
    if (log == null || log.trim().isEmpty) {
      if (mounted) {
        SnackBarService.showWarning(LocServ.inst.t('trip_export_no_log'));
      }
      return;
    }

    // Show template selection dialog
    final template = await _showTemplateSelectionDialog();
    if (template == null || !mounted) return;
    if (!await confirmProtectedExport(
      context,
      ref.read(protectedCavesServiceProvider),
      LeavingTrip(widget.tripUuid),
    )) {
      return;
    }
    if (!mounted) return;
    final reports = ref.read(tripReportExportServiceProvider);

    // Ask user where to save the exported file
    final ext = template.format; // 'odt' or 'docx'
    final tripTitle = fileNameText(trip.title, fallback: 'trip');
    final defaultName = 'trip_report_$tripTitle.$ext';

    try {
      // Build document bytes first (required by FilePicker on Android/iOS)
      final docBytes = await reports.buildReportBytes(
        templateFileName: template.fileName,
        text: log,
      );

      final outputPath = await FilePicker.platform.saveFile(
        dialogTitle: LocServ.inst.t('trip_export_report'),
        fileName: defaultName,
        type: FileType.custom,
        allowedExtensions: [ext],
        bytes: Uint8List.fromList(docBytes),
      );
      if (outputPath == null || !mounted) return;

      final finalPath = await reports.savePickedReport(
        pickedPath: outputPath,
        format: ext,
        bytes: docBytes,
      );

      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('trip_export_success'));
      }

      await reports.openWithSystem(finalPath);
    } catch (e, st) {
      AppLogger.of(
        'CaveTripPage',
      ).warning('exporting the trip report failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('trip_export_failed'));
      }
    }
  }

  Future<TripReportTemplate?> _showTemplateSelectionDialog() async {
    final templates = await ref
        .read(tripReportTemplateRepositoryProvider)
        .getTripReportTemplates();

    if (!mounted) return null;

    if (templates.isEmpty) {
      final goToManage = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(LocServ.inst.t('trip_export_select_template')),
          content: Text(LocServ.inst.t('trip_export_no_templates')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(LocServ.inst.t('cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(LocServ.inst.t('manage_templates')),
            ),
          ],
        ),
      );
      if (goToManage == true && mounted) {
        await AppRoutes.pushTripReportTemplates(context);
      }
      return null;
    }

    return showDialog<TripReportTemplate>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('trip_export_select_template')),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: templates.length,
                  itemBuilder: (context, index) {
                    final t = templates[index];
                    return ListTile(
                      leading: Icon(
                        t.format == 'odt' ? Icons.description : Icons.article,
                        color: AppColors.of(context).legible(
                          t.format == 'odt' ? Colors.blue : Colors.indigo,
                        ),
                      ),
                      title: Text(t.title),
                      subtitle: Text(t.format.toUpperCase()),
                      onTap: () => Navigator.pop(ctx, t),
                    );
                  },
                ),
              ),
              const Divider(),
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(ctx, null);
                  AppRoutes.pushTripReportTemplates(context);
                },
                icon: const Icon(Icons.settings),
                label: Text(LocServ.inst.t('manage_templates')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: Text(LocServ.inst.t('cancel')),
          ),
        ],
      ),
    );
  }

  Future<void> _renameTrip() async {
    final trip = _trip;
    if (trip == null) return;
    final newTitle = await showTextPromptDialog(
      context,
      title: LocServ.inst.t('trip_name_rename_dialog_title'),
      label: LocServ.inst.t('trip_title_hint'),
      confirmLabel: LocServ.inst.t('ok'),
      initialText: trip.title,
    );
    if (newTitle == null ||
        newTitle.isEmpty ||
        newTitle == trip.title ||
        !mounted) {
      return;
    }
    await ref
        .read(caveTripRepositoryProvider)
        .renameCaveTrip(trip.uuid, newTitle);
    if (mounted) {
      SnackBarService.showSuccess(LocServ.inst.t('trip_renamed'));
      unawaited(_load());
    }
  }

  Future<void> _stopTrip() async {
    final confirmed = await showEndTripDialog(
      context,
      caveTitle: _cave?.title ?? '',
    );
    if (confirmed) {
      await _tripService.stopTrip(widget.tripUuid);
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('trip_stopped'));
        unawaited(_load());
      }
    }
  }

  Future<void> _deleteTrip() async {
    final installation = await ref
        .read(silexgisServerPresenceProvider)
        .holdingInstallation(widget.tripUuid);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(
          <String>[
            LocServ.inst.t('trip_delete_confirm'),
            if (installation != null)
              LocServ.inst.t('silexgis_delete_travels', <String, String>{
                'server': installation,
              }),
          ].join('\n\n'),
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
    if (confirmed == true) {
      if (_isActive) await _tripService.stopTrip(widget.tripUuid);
      _leaving = true;
      try {
        await ref
            .read(caveTripRepositoryProvider)
            .deleteCaveTrip(widget.tripUuid);
      } catch (_) {
        _leaving = false;
        rethrow;
      }
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('trip_deleted'));
        Navigator.pop(context, true);
      }
    }
  }

  Future<void> _restartTrip() async {
    final trip = _trip;
    if (trip == null) return;
    final running = _tripService.activeTripIdNotifier.value;
    if (running != null && running != trip.uuid) {
      await _warnOtherTripRecording(running);
      return;
    }
    if (!mounted || !await showTripRestartDialog(context, trip)) return;
    try {
      await _tripService.restartTrip(trip.uuid);
    } on TripRestartBlockedException {
      // Another trip started recording while the question was open.
      final other = _tripService.activeTripIdNotifier.value;
      if (other == null) {
        SnackBarService.showError(LocServ.inst.t('error_unexpected'));
      } else {
        await _warnOtherTripRecording(other);
      }
      return;
    }
    if (mounted) {
      SnackBarService.showSuccess(LocServ.inst.t('trip_restarted'));
      unawaited(_load());
    }
  }

  Future<void> _warnOtherTripRecording(Uuid running) async {
    final other = await ref.read(caveTripRepositoryProvider).findById(running);
    SnackBarService.showWarning(
      LocServ.inst.t('trip_restart_other_running', {
        'trip': other?.title ?? '',
      }),
    );
  }

  /// The log page saves the log and may regenerate or accept it, so the
  /// banner and Export must read the trip again on the way back.
  Future<void> _openLog() async {
    await AppRoutes.pushCaveTripLog(context, widget.tripUuid);
    if (mounted) unawaited(_load());
  }

  /// Opens the worksheet that turns the device's photos and videos into
  /// track points at their capture times.
  Future<void> _openMediaPoints() async {
    final changed = await AppRoutes.pushCaveTripMediaPoints(
      context,
      widget.tripUuid,
    );
    if (changed == true && mounted) unawaited(_load());
  }

  Future<void> _openDetails() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TripDetailsPage(tripUuid: widget.tripUuid),
      ),
    );
    if (saved == true && mounted) unawaited(_load());
  }

  /// Participants and details in the summary card — tappable to edit, and
  /// an invitation to add them when there are none yet.
  Widget _buildDetailsSummary(CaveTrip trip) {
    final names = TripParticipants.parse(trip.participants);
    final details = trip.description?.trim() ?? '';
    if (names.isEmpty && details.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          icon: const Icon(Icons.group_add_outlined, size: 18),
          label: Text(LocServ.inst.t('trip_details_add')),
          onPressed: () => unawaited(_openDetails()),
        ),
      );
    }
    return InkWell(
      onTap: () => unawaited(_openDetails()),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (names.isNotEmpty)
              Text(
                '${LocServ.inst.t('trip_participants')}: ${names.join(', ')}',
              ),
            if (details.isNotEmpty)
              Text(
                details,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Corrects when the trip started and ended — chiefly for a trip entered
  /// after the fact. Moving either end changes what the log should say, so
  /// it goes through the same log decision as editing a point.
  Future<void> _editTripTimes() async {
    final trip = _trip;
    if (trip == null) return;
    final ended = trip.tripEndedAt;
    final window = await TripWindowDialog.show(
      context,
      start: DateTime.fromMillisecondsSinceEpoch(trip.tripStartedAt),
      end: ended == null ? null : DateTime.fromMillisecondsSinceEpoch(ended),
      pointTimes: [
        for (final p in _points)
          DateTime.fromMillisecondsSinceEpoch(p.scannedAt),
      ],
    );
    if (window == null || !mounted) return;
    final startChanged =
        window.start.millisecondsSinceEpoch != trip.tripStartedAt;
    final endChanged =
        window.end != null && window.end!.millisecondsSinceEpoch != ended;
    if (!startChanged && !endChanged) return;
    final logUpdate = await TripLogUpdatePrompt.decide(context, ref, trip.uuid);
    if (logUpdate == null || !mounted) return;
    try {
      await ref
          .read(caveTripServiceProvider)
          .updateTripWindow(
            trip.uuid,
            startedAt: startChanged ? window.start : null,
            endedAt: endChanged ? window.end : null,
            logUpdate: logUpdate,
          );
      SnackBarService.showSuccess(LocServ.inst.t('trip_window_saved'));
    } on TripEndOnLiveTripException {
      // The trip was restarted while the dialog was open.
      SnackBarService.showError(LocServ.inst.t('trip_window_end_while_live'));
    } on TripWindowInvertedException {
      // The end moved earlier, or the trip ended, while the dialog was open.
      SnackBarService.showError(LocServ.inst.t('trip_window_inverted'));
    } catch (e, st) {
      log.warning('saving the trip window failed', e, st);
      SnackBarService.showError(LocServ.inst.t('trip_window_save_failed'));
    }
    if (mounted) unawaited(_load());
  }

  Future<void> _logPoints() async {
    final logged = await openLogPointsScanner(context);
    if (logged > 0 && mounted) unawaited(_load());
  }

  Future<void> _addPoint() async {
    final trip = _trip;
    if (trip == null) return;
    if (await _pointActions.addPoint(context, trip) && mounted) {
      unawaited(_load());
    }
  }

  Future<void> _editPointTime(CaveTripPoint point) async {
    final trip = _trip;
    if (trip == null) return;
    if (await _pointActions.editTime(context, trip, point) && mounted) {
      unawaited(_load());
    }
  }

  Future<void> _deletePoint(CaveTripPoint point, String placeTitle) async {
    final deleted = await _pointActions.deletePoint(
      context,
      point,
      placeTitle: placeTitle,
    );
    if (deleted && mounted) unawaited(_load());
  }

  String _formatDuration(int startMs, int? endMs) {
    final end = endMs != null
        ? DateTime.fromMillisecondsSinceEpoch(endMs)
        : DateTime.now();
    final start = DateTime.fromMillisecondsSinceEpoch(startMs);
    final d = end.difference(start);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    return h > 0 ? '${h}h ${m}m' : '${m}m';
  }

  Widget _buildActionToolbar({bool compact = false}) {
    final isPaused = ref.read(caveTripServiceProvider).isPausedNotifier.value;
    final buttons = <_TripToolbarButton>[];

    if (_isActive || (_isOpenElsewhere && _notRecordedElsewhere)) {
      buttons.add(
        _TripToolbarButton(
          icon: Icons.stop_circle,
          label: LocServ.inst.t('trip_stop'),
          color: Colors.red,
          onTap: _stopTrip,
        ),
      );
    }
    if (_isActive) {
      if (isPaused) {
        buttons.add(
          _TripToolbarButton(
            icon: Icons.play_circle,
            label: LocServ.inst.t('trip_resume'),
            color: Colors.green,
            onTap: () {
              _tripService.resumeTrip(widget.tripUuid);
              setState(() {});
            },
          ),
        );
      } else {
        buttons.add(
          _TripToolbarButton(
            icon: Icons.pause_circle,
            label: LocServ.inst.t('trip_pause'),
            color: Colors.orange,
            onTap: () {
              _tripService.pauseTrip(widget.tripUuid);
              setState(() {});
            },
          ),
        );
      }
      buttons.add(
        _TripToolbarButton(
          icon: Icons.qr_code_scanner,
          label: LocServ.inst.t('log_points'),
          color: Colors.teal,
          onTap: _logPoints,
        ),
      );
    } else if (!_isOpenElsewhere) {
      buttons.add(
        _TripToolbarButton(
          icon: Icons.replay,
          label: LocServ.inst.t('trip_restart'),
          color: Colors.blue,
          onTap: _restartTrip,
        ),
      );
    }

    buttons.add(
      _TripToolbarButton(
        icon: Icons.add_location_alt_outlined,
        label: LocServ.inst.t('trip_point_add'),
        color: Colors.teal,
        onTap: _addPoint,
      ),
    );

    buttons.add(
      _TripToolbarButton(
        icon: Icons.photo_library_outlined,
        label: LocServ.inst.t('trip_media_toolbar'),
        color: Colors.indigo,
        onTap: _openMediaPoints,
      ),
    );

    buttons.add(
      _TripToolbarButton(
        icon: Icons.article_outlined,
        label: LocServ.inst.t('trip_log'),
        color: Colors.grey[700]!,
        onTap: _openLog,
      ),
    );

    buttons.add(
      _TripToolbarButton(
        icon: Icons.file_download_outlined,
        label: LocServ.inst.t('trip_export_report'),
        color: Colors.grey[700]!,
        onTap: _exportTripReport,
      ),
    );

    // List/map toggle
    if (_rasterMaps.isNotEmpty) {
      buttons.add(
        _TripToolbarButton(
          icon: _showMapView ? Icons.list : Icons.map,
          label: _showMapView
              ? LocServ.inst.t('trip_list_view')
              : LocServ.inst.t('trip_map_view'),
          color: Colors.grey[700]!,
          onTap: () => setState(() => _showMapView = !_showMapView),
        ),
      );
    }

    // Map-only buttons
    if (_showMapView && _rasterMaps.isNotEmpty) {
      buttons.add(
        _TripToolbarButton(
          icon: _isPlayingRoute ? Icons.stop : Icons.play_arrow,
          label: LocServ.inst.t('trip_play_route'),
          color: _isPlayingRoute ? Colors.red : Colors.deepPurple,
          onTap: _isPlayingRoute ? _stopPlayback : _startPlayback,
        ),
      );
      buttons.add(
        _TripToolbarButton(
          icon: Icons.fit_screen,
          label: LocServ.inst.t('trip_zoom_extent'),
          color: Colors.grey[700]!,
          onTap: _zoomToTripExtent,
        ),
      );
      buttons.add(
        _TripToolbarButton(
          icon: Icons.image_outlined,
          label: LocServ.inst.t('trip_export_map'),
          color: Colors.grey[700]!,
          onTap: _exportMapImage,
        ),
      );
    }

    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: EdgeInsets.symmetric(vertical: compact ? 0 : 4, horizontal: 2),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: buttons
              .map((b) => _buildTripButton(b, compact: compact))
              .toList(),
        ),
      ),
    );
  }

  Widget _buildTripButton(_TripToolbarButton btn, {bool compact = false}) {
    final color = AppColors.of(context).legible(btn.color);
    if (compact) {
      return IconButton(
        icon: Icon(btn.icon, size: 24, color: color),
        tooltip: btn.label,
        visualDensity: VisualDensity.compact,
        onPressed: btn.onTap,
      );
    }
    return InkWell(
      onTap: btn.onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(btn.icon, size: 28, color: color),
            const SizedBox(height: 2),
            Text(btn.label, style: TextStyle(fontSize: 10, color: color)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trip = _trip;
    if (trip == null) {
      return Scaffold(
        key: appMenuScaffoldKey,
        appBar: AppBar(title: Text(LocServ.inst.t('trip_active'))),
        body: _loadFailed
            ? LoadErrorView(
                onRetry: () {
                  setState(() => _loadFailed = false);
                  unawaited(_load());
                },
              )
            : const Center(child: CircularProgressIndicator()),
      );
    }

    final isPaused = ref.read(caveTripServiceProvider).isPausedNotifier.value;
    final dateTimeFormat = DateFormat('yyyy/MM/dd HH:mm');
    final startDt = DateTime.fromMillisecondsSinceEpoch(trip.tripStartedAt);
    final endDt = trip.tripEndedAt != null
        ? DateTime.fromMillisecondsSinceEpoch(trip.tripEndedAt!)
        : null;

    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      extendBody: true,
      appBar: _isFullScreen
          ? null
          : AppBar(
              title: Text(trip.title),
              actions: [
                ViewInModelButton(
                  caveUuid: trip.caveUuid,
                  replayTripUuid: trip.uuid,
                ),
                KeyedSubtree(
                  key: tourKeys['menu'],
                  child: buildAppBarMenuButton(),
                ),
              ],
            ),
      body: Column(
        children: [
          // Landscape phones get an icon-only strip rather than losing the
          // stop/pause/export actions entirely (vertical space is scarce).
          KeyedSubtree(
            key: tourKeys['toolbar'],
            child: _buildActionToolbar(compact: isLandscapePhone),
          ),
          Expanded(
            key: tourKeys['map'],
            child: _showMapView
                ? _buildMapView()
                : _buildListView(
                    trip: trip,
                    isPaused: isPaused,
                    dateTimeFormat: dateTimeFormat,
                    startDt: startDt,
                    endDt: endDt,
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildListView({
    required CaveTrip trip,
    required bool isPaused,
    required DateFormat dateTimeFormat,
    required DateTime startDt,
    required DateTime? endDt,
  }) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_cave != null)
                  Row(
                    children: [
                      const Icon(Icons.location_on, size: 16),
                      const SizedBox(width: 4),
                      Text(
                        _cave!.title,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                const SizedBox(height: 4),
                Text(
                  '${LocServ.inst.t('trip_started')}: ${dateTimeFormat.format(startDt)}',
                ),
                if (endDt != null)
                  Text(
                    '${LocServ.inst.t('trip_ended')}: ${dateTimeFormat.format(endDt)}',
                  ),
                Text(
                  '${LocServ.inst.t('trip_duration')}: ${_formatDuration(trip.tripStartedAt, trip.tripEndedAt)}',
                ),
                Text('${LocServ.inst.t('trip_points')}: ${_points.length}'),
                _buildDetailsSummary(trip),
                if (_isActive) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: isPaused
                              ? Colors.orange.withValues(alpha: 0.15)
                              : Colors.green.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isPaused
                                  ? Icons.pause_circle
                                  : Icons.fiber_manual_record,
                              color: isPaused ? Colors.orange : Colors.green,
                              size: 12,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              isPaused
                                  ? LocServ.inst.t('trip_paused')
                                  : LocServ.inst.t('trip_active'),
                              style: TextStyle(
                                color: isPaused ? Colors.orange : Colors.green,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ] else if (_isOpenElsewhere) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.radio_button_unchecked,
                        size: 12,
                        color: AppColors.of(context).secondaryText,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          LocServ.inst.t('trip_open_not_here'),
                          style: TextStyle(
                            color: AppColors.of(context).secondaryText,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        // Says when edits to the points left the log behind, with the way
        // to regenerate it or accept it, and the setting that decides it.
        if (trip.logStaleSince != null)
          TripLogStaleBanner(
            trip: trip,
            onRegenerated: () => unawaited(_load()),
            onKept: () => unawaited(_load()),
          ),
        const SizedBox(height: 8),
        if (_points.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                LocServ.inst.t('trip_no_points'),
                style: TextStyle(color: AppColors.of(context).mutedText),
              ),
            ),
          )
        else
          ...List.generate(_points.length, (i) {
            final pt = _points[i];
            final place = pt.cavePlaceUuid == null
                ? null
                : _placesById[pt.cavePlaceUuid!];
            final timeLabel = dateTimeFormat.format(
              DateTime.fromMillisecondsSinceEpoch(pt.scannedAt),
            );
            final row = TripPointRow(
              ordinal: i + 1,
              point: pt,
              place: place,
              timeLabel: timeLabel,
              pictureCount: _pointDocs[pt.uuid]?.length ?? 0,
              scannedBy: _scannedBy[pt.uuid],
              onOpenPlace: place == null
                  ? null
                  : () => AppRoutes.pushCavePlace(
                      context,
                      caveUuid: place.caveUuid,
                      cavePlaceUuid: place.uuid,
                    ),
              onShowPictures: () => unawaited(
                TripPointPicturesSheet.show(
                  context,
                  title: place?.title ?? '#${pt.cavePlaceUuid}',
                  subtitle: timeLabel,
                  docs: _pointDocs[pt.uuid] ?? const [],
                ),
              ),
              onEditTime: () => unawaited(_editPointTime(pt)),
              onDelete: () => unawaited(
                _deletePoint(pt, place?.title ?? '#${pt.cavePlaceUuid}'),
              ),
            );
            return row;
          }),
      ],
    );
  }

  Widget _buildMapView() {
    if (_rasterMaps.isEmpty) {
      return Center(child: Text(LocServ.inst.t('no_raster_maps')));
    }

    final imageFile = _rasterImageFile;
    // During playback, show only the first N points
    final visibleIds = _isPlayingRoute
        ? _points
              .take(_animatedPointCount)
              .map((p) => p.cavePlaceUuid)
              .whereType<Uuid>()
              .toList()
        : _points.map((p) => p.cavePlaceUuid).whereType<Uuid>().toList();

    return Column(
      children: [
        // Shared raster-maps + cave-places nav bar.
        // Always present so the external nav bar key is mounted;
        // raster-maps list shows only when there are multiple maps.
        RasterMapNavBar(
          key: _navBarKey,
          rasterMaps: _rasterMaps,
          cavePlacesWithDefinitions: _placesWithDefs,
          selectedRasterMapUuid: _selectedRasterMap?.uuid,
          selectedPlaceId: _selectedPlaceId,
          imageProviderCache: _imageProviderCache,
          showRasterMapsList: _rasterMaps.length > 1 && _navBarShowMaps,
          showCavePlacesList: _navBarShowPlaces,
          style: const RasterMapNavBarStyle.compact().copyWith(
            showRasterMapTitles: false,
          ),
          onVisiblePlaceUuidsChanged: (uuids) =>
              _editorController.setVisiblePlaceUuids(uuids),
          onRasterMapSelected: (rm) async {
            setState(() => _selectedRasterMap = rm);
            await _loadRasterMapData();
          },
          onCavePlaceSelected: (cpwd) {
            final def =
                (_drawnPlaces
                            .where(
                              (p) => p.cavePlace.uuid == cpwd.cavePlace.uuid,
                            )
                            .firstOrNull ??
                        cpwd)
                    .definition;
            setState(() => _selectedPlaceId = cpwd.cavePlace.uuid);
            _editorController.setCavePlaceId(cpwd.cavePlace.uuid);
            if (def != null &&
                def.xCoordinate != null &&
                def.yCoordinate != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _editorController.panToPoint(
                  def.xCoordinate!.toDouble(),
                  def.yCoordinate!.toDouble(),
                );
              });
            }
            WidgetsBinding.instance.addPostFrameCallback((_) {
              _navBarKey.currentState?.ensurePlaceItemVisible(
                cpwd.cavePlace.uuid,
              );
            });
          },
        ),
        // Map editor
        Expanded(
          child: imageFile != null
              ? RasterMapPinsGate(
                  rasterMapUuid: _selectedRasterMap?.uuid,
                  picture: _imageProviderCache[imageFile.path] ??= FileImage(
                    imageFile,
                  ),
                  places: _placesWithDefs,
                  builder: (context, places, _) => DrawnPlacesReporter(
                    places: places,
                    onDrawn: (drawn) => _drawnPlaces = drawn,
                    child: RepaintBoundary(
                      key: _mapRepaintKey,
                      child: RasterMapPlacePointEditor(
                        controller: _editorController,
                        imageFile: imageFile,
                        imageProvider: _imageProviderCache[imageFile.path] ??=
                            FileImage(imageFile),
                        cavePlacesWithDefinitions: places,
                        selectedRasterMapUuid: _selectedRasterMap?.uuid,
                        rasterMaps: _rasterMaps,
                        isReadonly: true,
                        onFullScreenChanged: (isFullScreen) {
                          setState(() => _isFullScreen = isFullScreen);
                        },
                        onSortCavePlacesRequested: _showCavePlacesSortDialog,
                        onSortRasterMapsRequested: _showRasterMapSortDialog,
                        onManageRasterMapsRequested: _openRasterMapsPage,
                        onNavBarShowRasterMapsChanged: (v) =>
                            setState(() => _navBarShowMaps = v),
                        onNavBarShowCavePlacesChanged: (v) =>
                            setState(() => _navBarShowPlaces = v),
                        // The trip is drawn through its places' pins as
                        // shown, so on a reduced picture it follows them, or
                        // is not drawn when they are not.
                        tripOverlay: visibleIds.isNotEmpty
                            ? TripOverlayData(orderedCavePlaceIds: visibleIds)
                            : null,
                      ),
                    ),
                  ),
                )
              : Center(child: Text(LocServ.inst.t('no_raster_maps'))),
        ),
      ],
    );
  }

  Future<void> _showRasterMapSortDialog() async {
    final option = await showRasterMapSortDialog(
      context,
      _editorController.sortOption,
    );
    if (option == null || !mounted) return;
    setState(() {
      _editorController.sortOption = option;
      _rasterMaps = option.apply(_rasterMaps, _placesWithDefs);
    });
    await option.save();
  }

  /// Both saved nav-bar sorts. Every load applies them, so a reload or a
  /// switch to another map keeps the caver's order instead of the
  /// repository's.
  late final Future<void> _sortsLoaded;

  Future<void> _loadSortOptions() async {
    try {
      final places = await CavePlaceSortOption.load();
      final maps = await RasterMapSortOption.load();
      if (!mounted) return;
      _cavePlaceSortOption = places;
      _editorController.sortOption = maps;
    } catch (e, st) {
      // The sorts are a preference: the default order serves, and a trip
      // that cannot be read says so on its own.
      log.warning('reading the saved sorts failed', e, st);
    }
  }

  Future<void> _showCavePlacesSortDialog() async {
    _editorController.ensurePlacesListVisible();
    final option = await showCavePlacesSortDialog(
      context,
      _cavePlaceSortOption,
    );
    if (option == null || !mounted) return;
    await option.save();
    setState(() {
      _cavePlaceSortOption = option;
      _placesWithDefs = option.apply(_placesWithDefs, const {}, const {});
    });
  }

  Future<void> _openRasterMapsPage() async {
    final cave = _cave;
    if (cave == null) return;
    await openRasterMapsPage(
      caveUuid: cave.uuid,
      onChanged: () async {
        await _load();
        await _loadRasterMapData();
      },
    );
  }
}

class _TripToolbarButton {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _TripToolbarButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });
}
