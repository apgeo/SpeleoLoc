import 'dart:async';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/database_swap_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/add_new_cave.dart';
import 'package:speleoloc/screens/cave_map/cave_map_page.dart';
import 'package:speleoloc/screens/general_data/surface_areas_page.dart';
import 'package:speleoloc/screens/search/search_page.dart';
import 'package:speleoloc/screens/settings/settings_main_page.dart';
import 'package:speleoloc/screens/settings/settings_helper.dart';
import 'package:speleoloc/screens/settings/sync_dashboard_page.dart';
import 'package:speleoloc/screens/user_setup/ensure_current_user.dart';
import 'package:speleoloc/screens/settings/ftp_sync_progress_page.dart';
import 'package:speleoloc/screens/general_data/documentation_files_page.dart';
import 'package:speleoloc/screens/generated_qr_code_viewer.dart';
import 'package:speleoloc/services/test_archive_import_service.dart';
import 'package:speleoloc/utils/app_start_counter.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/widgets/load_error_view.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/cave_place_flags.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/services/database_restore_helper.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/icon_action_button.dart';
import 'package:speleoloc/widgets/filterable_list.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/screens/csv_caves_import_page.dart';
import 'package:speleoloc/screens/cave_document_import_page.dart';
import 'package:speleoloc/screens/place_transfer/place_transfer_flows.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/utils/app_colors.dart';
import 'package:speleoloc/utils/name_order.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key, required this.title});

  final String title;

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage>
    with AppBarMenuMixin<HomePage>, ProductTourMixin<HomePage> {
  static const bool _pinTopControls = true;
  @override
  String get tourId => 'home';
  @override
  final tourKeys = TourKeySet([
    'scan_qr',
    'add_cave',
    'docs',
    'cave_list',
    'menu',
  ]);
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'scan_qr',
      titleLocKey: 'tour_home_scan_qr_title',
      bodyLocKey: 'tour_home_scan_qr_body',
    ),
    const TourStepDef(
      keyId: 'add_cave',
      titleLocKey: 'tour_home_add_cave_title',
      bodyLocKey: 'tour_home_add_cave_body',
    ),
    const TourStepDef(
      keyId: 'docs',
      titleLocKey: 'tour_home_docs_title',
      bodyLocKey: 'tour_home_docs_body',
    ),
    const TourStepDef(
      keyId: 'cave_list',
      titleLocKey: 'tour_home_cave_list_title',
      bodyLocKey: 'tour_home_cave_list_body',
      align: ContentAlign.top,
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_home_menu_title',
      bodyLocKey: 'tour_home_menu_body',
    ),
  ];
  @override
  List<AppMenuItem> get screenMenuItems => [
    AppMenuItem(
      value: 'add_cave',
      icon: Icons.add,
      label: LocServ.inst.t('add_new_cave'),
    ),
    AppMenuItem(
      value: 'documents',
      icon: Icons.description,
      label: LocServ.inst.t('documentation'),
    ),
    AppMenuItem(
      value: 'surface_areas',
      icon: Icons.landscape,
      label: LocServ.inst.t('manage_surface_areas'),
    ),
    AppMenuItem(
      value: 'csv_import_caves',
      icon: Icons.upload_file,
      label: LocServ.inst.t('csv_import_caves'),
    ),
    AppMenuItem(
      value: 'import_cave_docs',
      icon: Icons.drive_folder_upload,
      label: LocServ.inst.t('import_cave_documents'),
    ),
    AppMenuItem(
      value: 'cave_map',
      icon: Icons.travel_explore,
      label: LocServ.inst.t('open_cave_map'),
    ),
    AppMenuItem(
      value: 'export_places',
      icon: Icons.file_download,
      label: LocServ.inst.t('transfer_export_places'),
    ),
    AppMenuItem(
      value: 'import_places',
      icon: Icons.file_open,
      label: LocServ.inst.t('transfer_import_places'),
    ),
  ];

  @override
  void onScreenMenuItemSelected(String value) async {
    switch (value) {
      case 'add_cave':
        _addNewCave();
        break;
      case 'documents':
        await _openDocumentationFiles();
        break;
      case 'surface_areas':
        final result = await Navigator.push<bool?>(
          context,
          MaterialPageRoute(builder: (_) => const SurfaceAreasPage()),
        );
        if (result == true) unawaited(_loadCaves());
        break;
      case 'csv_import_caves':
        final result = await Navigator.push<bool?>(
          context,
          MaterialPageRoute(builder: (_) => const CSVCavesImportPage()),
        );
        if (result == true) unawaited(_loadCaves());
        break;
      case 'cave_map':
        _openCaveMap();
        break;
      case 'import_cave_docs':
        await _importCaveDocuments();
        break;
      case 'export_places':
        await exportPlacesFlow(
          context,
          ref,
          caveUuids: {for (final cave in _scopedCaves) cave.uuid},
        );
        break;
      case 'import_places':
        if (await importPlacesFlow(context, ref)) {
          unawaited(_loadCaves());
        }
        break;
    }
  }

  List<Cave> _caves = [];
  bool _cavesFailed = false;
  final FilterableListController<Cave> _caveListController =
      FilterableListController<Cave>();
  Map<Uuid, int> _cavePlaceCounts = {};
  Map<Uuid, int> _caveRasterMapCounts = {};
  Map<Uuid, String?> _surfaceAreaTitles = {}; // surface_area_id -> title
  bool _showMainToolbar = false;
  bool _allowMainObjectBulkDeletes = true;

  // Start-up prompts run once and in this order: the sample-data offer,
  // which replaces the dataset and restarts, then the choice of user against
  // whatever dataset is loaded. The tour waits for both.
  bool _startupPromptsStarted = false;
  final Completer<void> _startupPromptsDone = Completer<void>();

  // --- Long-press QR manual input (enabled by [enableQrManualInput]) ---
  Timer? _qrScanLongPressTimer;

  void _startQrScanLongPress() {
    _qrScanLongPressTimer?.cancel();
    _qrScanLongPressTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) _showManualQrInputDialog();
    });
  }

  void _cancelQrScanLongPress() {
    _qrScanLongPressTimer?.cancel();
    _qrScanLongPressTimer = null;
  }

  int _titleTapCount = 0;
  DateTime _lastTitleTap = DateTime(0);

  void _onTitleTap() {
    final now = DateTime.now();
    if (now.difference(_lastTitleTap).inSeconds > 3) {
      _titleTapCount = 0;
    }
    _lastTitleTap = now;
    _titleTapCount++;
    final isDebugOn = debugModeNotifier.value;
    final threshold = isDebugOn ? 20 : 9;
    if (_titleTapCount >= threshold) {
      _titleTapCount = 0;
      final newValue = !isDebugOn;
      debugModeNotifier.value = newValue;
      // Reset counter when activating so it doesn't carry over to deactivation.
      if (newValue) _titleTapCount = 0;
      SnackBarService.showInfo(
        newValue ? 'Debug mode activated' : 'Debug mode deactivated',
      );
    }
  }

  // Subscription to Drift's live cave stream — replaces manual post-mutation
  // _loadCaves() calls. Derived data (counts, surface area titles) is still
  // pulled imperatively on each emission.
  StreamSubscription<List<Cave>>? _cavesSub;

  @override
  void initState() {
    super.initState();
    homePageRefreshNotifier.addListener(_onHomePageRefreshRequested);
    unawaited(_loadUiSettings());
    _cavesSub = ref.read(caveRepositoryProvider).watchCaves().listen((_) {
      if (!mounted) return;
      _loadCaves();
    });
  }

  @override
  void dispose() {
    _qrScanLongPressTimer?.cancel();
    _cavesSub?.cancel();
    _caveListController.dispose();
    homePageRefreshNotifier.removeListener(_onHomePageRefreshRequested);
    super.dispose();
  }

  void _onHomePageRefreshRequested() {
    if (!mounted) return;
    // Full refresh path used after destructive operations (e.g. DB restore)
    // where the underlying sqlite file was swapped and stream subscriptions
    // on the previous connection no longer emit.
    _loadUiSettings();
    _loadCaves();
    setState(() {});
  }

  Future<void> _loadUiSettings() async {
    final String showToolbar;
    final String allowBulkDeletes;
    try {
      showToolbar = await SettingsHelper.loadStringConfig(
        showHomeToolbarKey,
        showHomeToolbarDefault,
      );
      allowBulkDeletes = await SettingsHelper.loadStringConfig(
        allowMainObjectBulkDeletesKey,
        allowMainObjectBulkDeletesDefault,
      );
    } catch (e, st) {
      // Display preferences: the defaults serve until the next refresh.
      log.warning('reading the home page settings failed', e, st);
      return;
    }
    if (!mounted) return;
    setState(() {
      _showMainToolbar = showToolbar == 'true';
      _allowMainObjectBulkDeletes = allowBulkDeletes == 'true';
    });
  }

  Future<void> _toggleMainToolbar() async {
    final newValue = !_showMainToolbar;
    setState(() => _showMainToolbar = newValue);
    await SettingsHelper.saveStringConfig(
      showHomeToolbarKey,
      newValue.toString(),
    );
  }

  @override
  Future<void> beforeAutoTour() => _startupPromptsDone.future;

  Future<void> _loadCaves() async {
    try {
      _caves = await ref.read(caveRepositoryProvider).getCaves();
      // compute place counts
      _cavePlaceCounts = await ref
          .read(cavePlaceRepositoryProvider)
          .getCavePlaceCountsByCave();
      // compute raster map counts
      _caveRasterMapCounts = await ref
          .read(rasterMapRepositoryProvider)
          .getRasterMapCountsByCave();

      // load surface area titles for display on the cave list
      final areas = await ref.read(caveRepositoryProvider).getSurfaceAreas();
      _surfaceAreaTitles = {for (var a in areas) a.uuid: a.title};

      if (!mounted) return;
      setState(() => _cavesFailed = false);

      if (!_startupPromptsStarted) {
        _startupPromptsStarted = true;
        // On the first 4 starts, if no caves exist, offer to populate sample
        // data. Builds without SAMPLE_DATA (or without an archive URL) never
        // show the prompt.
        final offerSampleData =
            BuildConfig.sampleDataEnabled &&
            testArchiveUrl.trim().isNotEmpty &&
            _caves.isEmpty &&
            AppStartCounter.count <= 4;
        unawaited(
          _runStartupPrompts(
            offerSampleData: offerSampleData,
          ).whenComplete(_startupPromptsDone.complete),
        );
      }
    } catch (e, st) {
      // The list says so itself: an empty one would read as "no caves",
      // and the sample-data offer below depends on that being true.
      log.warning('loading the caves failed', e, st);
      if (!mounted) return;
      setState(() => _cavesFailed = true);
    }
  }

  Future<void> _runStartupPrompts({required bool offerSampleData}) async {
    if (offerSampleData) await _offerTestDataPopulation();
    if (!mounted) return;
    await ensureCurrentUser(context, ref.read(currentUserResolverProvider));
  }

  Future<void> _offerTestDataPopulation() async {
    if (!mounted) return;

    // Build the prompt content; when there is leftover data that the import
    // would wipe (raster maps or documentation files — caves are already
    // known to be empty here, that's the trigger condition), append a
    // destructive-action warning so the user understands the impact.
    final hasResidualData = await _hasResidualUserData();
    if (!mounted) return;

    final messageBuffer = StringBuffer(
      LocServ.inst.t('populate_test_data_message'),
    );
    if (hasResidualData) {
      messageBuffer
        ..write('\n\n')
        ..write(LocServ.inst.t('populate_test_data_overwrite_warning'));
    }

    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(LocServ.inst.t('populate_test_data_title')),
        content: Text(messageBuffer.toString()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(LocServ.inst.t('no')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(LocServ.inst.t('yes')),
          ),
        ],
      ),
    );
    if (accepted != true) return;
    if (!mounted) return;

    // Branch between the legacy (build-embedded sqlite + loose resource
    // files) loader and the new archive-download importer. The legacy path
    // is gated behind [useLegacyTestDataLoad] so it can still be re-enabled
    // for debugging by flipping the flag in `lib/utils/constants.dart`.
    await _runArchiveTestDataLoad();
  }

  /// New test data loader: downloads (or loads from bundled assets) the zip
  /// archive defined by [testArchiveUrl] and replaces the local DB+files
  /// via [DataArchiveService.importArchiveReplace].
  Future<void> _runArchiveTestDataLoad() async {
    if (ref.read(liveDatabaseSwapProvider).isSyncRunning) {
      SnackBarService.showWarning(LocServ.inst.t('database_swap_sync_running'));
      return;
    }
    if (testArchiveUrl.trim().isEmpty) {
      SnackBarService.showError(
        LocServ.inst.t('test_archive_url_not_configured'),
      );
      return;
    }

    final messageNotifier = ValueNotifier<String>(
      LocServ.inst.t('downloading_test_archive'),
    );
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              ValueListenableBuilder<String>(
                valueListenable: messageNotifier,
                builder: (_, msg, __) => Text(msg),
              ),
            ],
          ),
        ),
      ),
    );

    try {
      await TestArchiveImportService.importFrom(
        urlOrPath: testArchiveUrl,
        silexgisTokens: ref.read(silexgisTokenStoreProvider),
        databaseSwap: ref.read(liveDatabaseSwapProvider),
        silexgisSignIns: ref.read(silexgisAuthRegistryProvider),
        onProgress: (msg) => messageNotifier.value = msg,
      );
      if (mounted) Navigator.pop(context); // close progress
      await DatabaseRestoreHelper.restartApplication();
    } catch (e, st) {
      log.warning('loading the test archive failed', e, st);
      if (mounted) {
        Navigator.pop(context);
        SnackBarService.showError(
          LocServ.inst.t('error_downloading_test_archive'),
        );
      }
    } finally {
      messageNotifier.dispose();
    }
  }

  /// Returns `true` if there are any raster maps or documentation files
  /// already in the local DB that would be wiped by a replace-import.
  Future<bool> _hasResidualUserData() async {
    try {
      if (await ref.read(rasterMapRepositoryProvider).hasAnyRasterMaps())
        return true;
      return await ref
          .read(documentationRepositoryProvider)
          .hasAnyDocumentationFiles();
    } catch (e, st) {
      // Failing open would let a replace-import wipe maps and documents
      // without the warning, so an unanswerable check counts as "has data".
      log.warning(
        '_hasResidualUserData query failed; warning as if data exists',
        e,
        st,
      );
      return true;
    }
  }

  void _addNewCave() async {
    // Open AddNewCave screen to let user enter title and area
    try {
      final result = await Navigator.push<Uuid?>(
        context,
        MaterialPageRoute(builder: (_) => const CaveFormPage()),
      );
      if (result != null) {
        // Stream subscription refreshes the list; just show the snackbar.
        if (mounted) {
          SnackBarService.showSuccess(LocServ.inst.t('new_cave_added'));
        }
      }
    } catch (e, st) {
      log.warning('adding a cave failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('error_adding_cave'));
      }
    }
  }

  /// The caves currently in scope for bulk actions (map, QR, export): the
  /// checked caves in selection mode, otherwise all caves left visible by
  /// the active filter.
  List<Cave> get _scopedCaves => _caveListController.selectionMode
      ? _caveListController.selectedItems
      : _caveListController.filteredItems;

  /// Opens the surface map for the caves currently in scope.
  void _openCaveMap() {
    final targetCaves = _scopedCaves;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CaveMapPage(
          focusCaveUuids: {for (final cave in targetCaves) cave.uuid},
        ),
      ),
    );
  }

  void _openSearch() => Navigator.push(
    context,
    MaterialPageRoute<void>(builder: (_) => const SearchPage()),
  );

  Future<void> _openDocumentationFiles() async {
    final result = await Navigator.push<bool?>(
      context,
      MaterialPageRoute(builder: (_) => const DocumentationFilesPage()),
    );
    if (result == true) unawaited(_loadCaves());
  }

  /// Bulk-imports documents into the caves currently in scope (checked ones in
  /// selection mode, otherwise all caves left visible by the filter), matching
  /// each cave to a subdirectory of a user-chosen folder.
  Future<void> _importCaveDocuments() async {
    final targetCaves = _scopedCaves;
    if (targetCaves.isEmpty) {
      SnackBarService.showWarning(LocServ.inst.t('no_caves_for_import'));
      return;
    }
    final result = await Navigator.push<bool?>(
      context,
      MaterialPageRoute(
        builder: (_) => CaveDocumentImportPage(caves: targetCaves.toList()),
      ),
    );
    if (result == true) unawaited(_loadCaves());
  }

  Future<void> _openSettings() async {
    await Navigator.push<bool?>(
      context,
      MaterialPageRoute(builder: (_) => const SettingsMainPage()),
    );
    await _loadUiSettings();
    unawaited(_loadCaves());
    if (mounted) setState(() {});
  }

  void _deleteCave(Uuid caveUuid) async {
    // Deleting a cave cascades over places/maps/trips — always confirm,
    // even though the per-row button is currently feature-flagged off.
    final installation = await ref
        .read(silexgisServerPresenceProvider)
        .holdingInstallation(caveUuid);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('confirm')),
        content: Text(
          <String>[
            LocServ.inst.t('delete_cave_confirm'),
            // The deletion travels to the installation holding the cave.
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
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(caveRepositoryProvider).deleteCave(caveUuid);
      // A trip running in this cave went with it.
      await ref.read(caveTripServiceProvider).reconcileActiveTrip();
      // Stream subscription auto-refreshes _caves.
      if (mounted) {
        SnackBarService.showSuccess(LocServ.inst.t('cave_deleted'));
      }
    } catch (e, st) {
      log.warning('deleting a cave failed', e, st);
      if (mounted) {
        SnackBarService.showError(LocServ.inst.t('error_deleting_cave'));
      }
    }
  }

  Future<void> _deleteSelectedCaves(List<Cave> selected) async {
    final loc = LocServ.inst;
    final count = selected.length;
    final held = await ref
        .read(silexgisServerPresenceProvider)
        .holdingInstallationOfAny(selected.map((c) => c.uuid));
    if (!mounted) return;
    // First confirmation — Cancel left, Delete right (standard order)
    final first = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.t('confirm')),
        content: Text(
          <String>[
            loc.plural('delete_selected_caves_confirm', count, {
              'count': '$count',
            }),
            if (held != null)
              loc.plural(
                'silexgis_delete_travels_some',
                held.count,
                <String, String>{
                  'server': held.installation,
                  'count': '${held.count}',
                },
              ),
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(loc.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text(loc.t('delete')),
          ),
        ],
      ),
    );
    if (first != true || !mounted) return;
    // Second confirmation — Delete left, Cancel right (reversed order)
    final second = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.t('confirm')),
        content: Text(
          loc.plural('delete_selected_caves_confirm2', count, {
            'count': '$count',
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: Text(loc.t('delete')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(loc.t('cancel')),
          ),
        ],
      ),
    );
    if (second != true || !mounted) return;
    try {
      for (final c in selected) {
        await ref.read(caveRepositoryProvider).deleteCave(c.uuid);
      }
    } finally {
      // A failure midway leaves the earlier caves deleted, and a trip
      // running in one of them went with it.
      await ref.read(caveTripServiceProvider).reconcileActiveTrip();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: GestureDetector(
          onTap: _onTitleTap,
          child: Text(
            widget.title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),
        ),
        actions: [
          if (!_showMainToolbar)
            IconButton(
              icon: const Icon(Icons.search),
              tooltip: LocServ.inst.t('search'),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              visualDensity: VisualDensity.compact,
              onPressed: _openSearch,
            ),
          if (!_showMainToolbar)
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
              child: IconButton(
                key: tourKeys['scan_qr'],
                icon: const Icon(Icons.qr_code_scanner),
                tooltip: LocServ.inst.t('scan_qr'),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                visualDensity: VisualDensity.compact,
                onPressed: _scanAndLookupQr,
              ),
            ),
          if (!_showMainToolbar)
            IconButton(
              key: tourKeys['add_cave'],
              icon: const Icon(Icons.add),
              tooltip: LocServ.inst.t('add_new_cave'),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              visualDensity: VisualDensity.compact,
              onPressed: _addNewCave,
            ),
          if (!_showMainToolbar)
            Consumer(
              builder: (context, ref, _) => IconButton(
                icon: const Icon(Icons.cloud_sync),
                tooltip: LocServ.inst.t('ftp_sync_title'),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  unawaited(ref.read(ftpSyncControllerProvider).startDefault());
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const FtpSyncProgressPage(),
                    ),
                  );
                },
              ),
            ),
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: _pinTopControls
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_showMainToolbar) _buildMainToolbar(),
                if (_showMainToolbar) const SizedBox(height: 6),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: _buildCaveListOrError(),
                  ),
                ),
              ],
            )
          : SingleChildScrollView(
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_showMainToolbar) _buildMainToolbar(),
                    if (_showMainToolbar) const SizedBox(height: 10),
                    SizedBox(
                      height: 600,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: _buildCaveListOrError(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Future<void> _showManualQrInputDialog() async {
    final result = await ref
        .read(qrCodeLookupHandlerProvider)
        .manualInputAndHandle(context);
    if (result != null) unawaited(_loadCaves());
  }

  Future<void> _scanAndLookupQr() async {
    final result = await ref
        .read(qrCodeLookupHandlerProvider)
        .openAndHandle(context);
    if (result != null) unawaited(_loadCaves());
  }

  Future<dynamic> _navigateToCavePage(BuildContext context, Cave cave) async {
    final result = await AppRoutes.pushCave(context, cave.uuid);
    // Always refresh cave list summary after returning: cave places/areas/maps/definitions may have changed.
    unawaited(_loadCaves());
    return result;
  }

  bool _isEntrance(CavePlace place) => place.isAnyEntrance;

  /// Generates QR codes for the cave places of every cave in the list. When
  /// the list is in checkbox selection mode, only the checked caves are used;
  /// otherwise the caves currently visible (after any active filter) are used.
  ///
  /// Reuses the standard [GeneratedQRCodeViewer] workflow — only the input set
  /// of places differs. When any target cave holds non-entrance places, the
  /// user is asked whether to include only entrances or all places.
  Future<void> _generateQrForCaves() async {
    final targetCaves = _scopedCaves;
    if (targetCaves.isEmpty) {
      SnackBarService.showWarning(LocServ.inst.t('no_caves_for_qr'));
      return;
    }

    final repo = ref.read(cavePlaceRepositoryProvider);
    final placesByCave = <Uuid, List<CavePlace>>{};
    var anyNonEntrance = false;
    try {
      for (final cave in targetCaves) {
        final places = await repo.getCavePlaces(cave.uuid);
        placesByCave[cave.uuid] = places;
        if (!anyNonEntrance && places.any((p) => !_isEntrance(p))) {
          anyNonEntrance = true;
        }
      }
    } catch (e, st) {
      log.warning('reading the places for the QR codes failed', e, st);
      if (!mounted) return;
      SnackBarService.showError(LocServ.inst.t('error_loading_places'));
      return;
    }
    if (!mounted) return;

    // Only prompt about the entrance/all split when there is actually a
    // distinction to make (i.e. at least one non-entrance place exists).
    var entrancesOnly = false;
    if (anyNonEntrance) {
      final scope = await _askQrPlaceScope();
      if (scope == null || !mounted) return;
      entrancesOnly = scope == _CaveQrScope.entrancesOnly;
    }

    final places = <CavePlace>[];
    for (final cave in targetCaves) {
      final cavePlaces = placesByCave[cave.uuid] ?? const <CavePlace>[];
      places.addAll(entrancesOnly ? cavePlaces.where(_isEntrance) : cavePlaces);
    }
    if (places.isEmpty) {
      SnackBarService.showWarning(LocServ.inst.t('no_places_for_qr'));
      return;
    }

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GeneratedQRCodeViewer(cavePlaces: places),
      ),
    );
  }

  Future<_CaveQrScope?> _askQrPlaceScope() {
    final loc = LocServ.inst;
    return showDialog<_CaveQrScope>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc.t('generate_qr_scope_title')),
        content: Text(loc.t('generate_qr_scope_message')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(loc.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _CaveQrScope.entrancesOnly),
            child: Text(loc.t('generate_qr_entrances_only')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, _CaveQrScope.allPlaces),
            child: Text(loc.t('generate_qr_all_places')),
          ),
        ],
      ),
    );
  }

  Widget _buildMainToolbar() {
    final buttons = <_HomeToolbarBtn>[
      _HomeToolbarBtn(
        icon: Icons.qr_code_scanner,
        tooltip: LocServ.inst.t('scan_qr'),
        onTap: _scanAndLookupQr,
      ),
      _HomeToolbarBtn(
        icon: Icons.search,
        tooltip: LocServ.inst.t('search'),
        onTap: _openSearch,
      ),
      _HomeToolbarBtn(
        icon: Icons.add_circle,
        tooltip: LocServ.inst.t('add_new_cave'),
        onTap: _addNewCave,
      ),
      _HomeToolbarBtn(
        icon: Icons.description,
        tooltip: LocServ.inst.t('documentation'),
        onTap: _openDocumentationFiles,
      ),
      _HomeToolbarBtn(
        icon: Icons.travel_explore,
        tooltip: LocServ.inst.t('open_cave_map'),
        onTap: _openCaveMap,
      ),
      _HomeToolbarBtn(
        icon: Icons.landscape,
        tooltip: LocServ.inst.t('manage_surface_areas'),
        onTap: () async {
          final result = await Navigator.push<bool?>(
            context,
            MaterialPageRoute(builder: (_) => const SurfaceAreasPage()),
          );
          if (result == true) unawaited(_loadCaves());
        },
      ),
      _HomeToolbarBtn(
        icon: Icons.upload_file,
        tooltip: LocServ.inst.t('csv_import_caves'),
        onTap: () async {
          final result = await Navigator.push<bool?>(
            context,
            MaterialPageRoute(builder: (_) => const CSVCavesImportPage()),
          );
          if (result == true) unawaited(_loadCaves());
        },
      ),
      _HomeToolbarBtn(
        icon: Icons.drive_folder_upload,
        tooltip: LocServ.inst.t('import_cave_documents'),
        onTap: _importCaveDocuments,
      ),
      _HomeToolbarBtn(
        icon: Icons.settings,
        tooltip: LocServ.inst.t('settings'),
        onTap: _openSettings,
      ),
    ];

    return Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
      // Eleven fixed-width buttons do not fit a 411pt phone — they
      // overflowed by 20px on a Pixel 7 — and the strip grows every time one
      // is added. Scrolling it sideways is what the trip screen's toolbar
      // already does, and it keeps every action reachable at any width
      // instead of clipping the last one off.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ...List.generate(buttons.length, (i) {
              final b = buttons[i];
              Widget btn = Padding(
                padding: EdgeInsets.only(
                  right: i == buttons.length - 1 ? 0 : 3,
                ),
                child: IconButton(
                  icon: Icon(b.icon, size: 28, color: Colors.blue[400]),
                  tooltip: b.tooltip,
                  visualDensity: VisualDensity.compact,
                  splashRadius: 18,
                  padding: const EdgeInsets.all(2),
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  onPressed: b.onTap,
                ),
              );
              if (i == 0 && enableQrManualInput) {
                btn = Listener(
                  onPointerDown: (_) => _startQrScanLongPress(),
                  onPointerUp: (_) => _cancelQrScanLongPress(),
                  onPointerCancel: (_) => _cancelQrScanLongPress(),
                  child: btn,
                );
              }
              return btn;
            }),
            Padding(
              padding: const EdgeInsets.only(left: 3),
              child: IconButton(
                icon: Icon(Icons.sync, size: 28, color: Colors.blue[400]),
                tooltip: LocServ.inst.t('sync_dashboard_title'),
                visualDensity: VisualDensity.compact,
                splashRadius: 18,
                padding: const EdgeInsets.all(2),
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SyncDashboardPage()),
                ),
              ),
            ),
            Consumer(
              builder: (context, ref, _) => Padding(
                padding: const EdgeInsets.only(left: 3),
                child: IconButton(
                  icon: Icon(
                    Icons.cloud_sync,
                    size: 28,
                    color: Colors.blue[400],
                  ),
                  tooltip: LocServ.inst.t('ftp_sync_title'),
                  visualDensity: VisualDensity.compact,
                  splashRadius: 18,
                  padding: const EdgeInsets.all(2),
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  onPressed: () {
                    unawaited(
                      ref.read(ftpSyncControllerProvider).startDefault(),
                    );
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const FtpSyncProgressPage(),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCaveListOrError() => _cavesFailed
      ? LoadErrorView(
          message: LocServ.inst.t('error_loading_caves'),
          onRetry: () {
            setState(() => _cavesFailed = false);
            unawaited(_loadCaves());
          },
        )
      : _buildCaveList();

  Widget _buildCaveList() {
    return FilterableList<Cave>(
      headerKey: tourKeys['cave_list'],
      headerLabelText: '${LocServ.inst.t('caves')}:',
      controller: _caveListController,
      headerTrailing: [
        IconButton(
          icon: const Icon(Icons.qr_code_2),
          tooltip: LocServ.inst.t('generate_qr_for_caves'),
          visualDensity: VisualDensity.compact,
          onPressed: _generateQrForCaves,
        ),
        IconButton(
          icon: Icon(
            _showMainToolbar ? Icons.view_day : Icons.view_day_outlined,
          ),
          tooltip: LocServ.inst.t(
            _showMainToolbar ? 'hide_docs_toolbar' : 'show_docs_toolbar',
          ),
          visualDensity: VisualDensity.compact,
          onPressed: _toggleMainToolbar,
        ),
      ],
      enableSelection: true,
      items: _caves,
      keyOf: (c) => c.uuid,
      persistKey: 'cave_list_sort',
      initialSort: const FilterableListSortSpec(
        primaryFieldId: 'last_modified',
        primaryAscending: false,
      ),
      sortFields: [
        FilterableListSortField<Cave>(
          id: 'last_modified',
          label: LocServ.inst.t('sort_last_modified'),
          compare: (a, b) => (a.updatedAt ?? 0).compareTo(b.updatedAt ?? 0),
        ),
        FilterableListSortField<Cave>(
          id: 'title',
          label: LocServ.inst.t('title'),
          compare: (a, b) => compareNames(a.title, b.title),
          groupKeyOf: (cave) => nameGroupKey(cave.title),
        ),
        FilterableListSortField<Cave>(
          id: 'surface_area',
          label: LocServ.inst.t('sort_surface_area'),
          compare: (a, b) {
            final at = a.surfaceAreaUuid != null
                ? (_surfaceAreaTitles[a.surfaceAreaUuid] ?? '')
                : '';
            final bt = b.surfaceAreaUuid != null
                ? (_surfaceAreaTitles[b.surfaceAreaUuid] ?? '')
                : '';
            return compareNames(at, bt);
          },
          groupKeyOf: (cave) => cave.surfaceAreaUuid != null
              ? (_surfaceAreaTitles[cave.surfaceAreaUuid] ?? '')
              : '',
        ),
        FilterableListSortField<Cave>(
          id: 'cave_places_count',
          label: LocServ.inst.t('sort_cave_places_count'),
          compare: (a, b) => (_cavePlaceCounts[a.uuid] ?? 0).compareTo(
            _cavePlaceCounts[b.uuid] ?? 0,
          ),
        ),
      ],
      enableBulkDelete: _allowMainObjectBulkDeletes,
      // The cave deletion asks twice itself, with the server's part in it.
      confirmBulkDelete: false,
      onBulkDelete: _allowMainObjectBulkDeletes ? _deleteSelectedCaves : null,
      searchableText: (cave) {
        final area = cave.surfaceAreaUuid != null
            ? (_surfaceAreaTitles[cave.surfaceAreaUuid] ?? '')
            : '';
        return '${cave.title} $area';
      },
      onItemTap: (cave) => _navigateToCavePage(context, cave),
      itemBuilder: (context, cave, _) {
        return Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(cave.title, style: const TextStyle(fontSize: 16)),
                  if (cave.surfaceAreaUuid != null &&
                      _surfaceAreaTitles[cave.surfaceAreaUuid] != null)
                    Text(
                      _surfaceAreaTitles[cave.surfaceAreaUuid]!,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.of(context).mutedText,
                      ),
                    ),
                ],
              ),
            ),
            Icon(
              Icons.location_on,
              size: 16,
              color: AppColors.of(context).mutedText,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4.0),
              child: Text('${_cavePlaceCounts[cave.uuid] ?? 0}'),
            ),
            const SizedBox(width: 8),
            Icon(Icons.map, size: 16, color: AppColors.of(context).mutedText),
            Padding(
              padding: const EdgeInsets.only(left: 4.0, right: 8.0),
              child: Text('${_caveRasterMapCounts[cave.uuid] ?? 0}'),
            ),
            if (showCaveDeleteButtons)
              IconActionButton(
                onPressed: () => _deleteCave(cave.uuid),
                icon: Icons.delete,
                tooltip: LocServ.inst.t('delete_cave'),
              ),
          ],
        );
      },
    );
  }
}

/// Which cave places to include when generating QR codes for a set of caves
/// that contain non-entrance places.
enum _CaveQrScope { entrancesOnly, allPlaces }

class _HomeToolbarBtn {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HomeToolbarBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
}
