import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart' show Cave;
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/database_swap_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/dialogs/confirm_dialog.dart';
import 'package:speleoloc/screens/dialogs/confirm_with_export_dialog.dart';
import 'package:speleoloc/screens/settings/archive_progress_dialog.dart';
import 'package:speleoloc/screens/settings/database_file_error_text.dart';
import 'package:speleoloc/screens/settings/export_caves_choice.dart';
import 'package:speleoloc/services/data_archive_service.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/storage/saf_storage_service.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/test_archive_import_service.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/services/database_restore_helper.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/protected_caves/confirm_protected_export.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:speleoloc/widgets/sync_conflict_dialog.dart';

/// Full data export / import page.
///
/// Export: bundles the database + documentation files + raster-map images into
/// a zip archive, whole or for selected caves only.  Import: replace
/// everything, or merge with conflict resolution; an archive of selected caves
/// can only be merged.
class DataExportImportPage extends ConsumerStatefulWidget {
  /// URL or asset path of the sample-data archive; empty hides the download
  /// button. Defaults to the build's configured archive.
  final String testArchiveSource;

  const DataExportImportPage({
    super.key,
    this.testArchiveSource = testArchiveUrl,
  });

  @override
  ConsumerState<DataExportImportPage> createState() =>
      _DataExportImportPageState();
}

class _DataExportImportPageState extends ConsumerState<DataExportImportPage>
    with
        AppBarMenuMixin<DataExportImportPage>,
        ProductTourMixin<DataExportImportPage> {
  @override
  String get tourId => 'data_export';
  @override
  final TourKeySet tourKeys = TourKeySet();
  @override
  List<TourStepDef> get tourSteps => [
    const TourStepDef(
      keyId: 'list',
      titleLocKey: 'tour_data_export_list_title',
      bodyLocKey: 'tour_data_export_list_body',
    ),
    const TourStepDef(
      keyId: 'menu',
      titleLocKey: 'tour_data_export_menu_title',
      bodyLocKey: 'tour_data_export_menu_body',
    ),
  ];

  bool _includeDocFiles = true;
  bool _includeRasterMaps = true;
  bool _diffExport = false;
  bool _includeFtpPasswords = false;

  /// The caves to export; null for all of them.
  List<Cave>? _exportCaves;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: appMenuScaffoldKey,
      endDrawer: buildAppMenuEndDrawer(),
      appBar: AppBar(
        title: Text(LocServ.inst.t('data_export_import')),
        actions: [
          KeyedSubtree(key: tourKeys['menu'], child: buildAppBarMenuButton()),
        ],
      ),
      body: ListView(
        key: tourKeys['list'],
        padding: const EdgeInsets.all(16),
        children: [
          // -- Export section --
          Text(
            LocServ.inst.t('export_settings'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 4),
          ExportCavesChoice(
            chosen: _exportCaves,
            onChanged: (caves) => setState(() => _exportCaves = caves),
          ),
          SwitchListTile(
            title: Text(LocServ.inst.t('include_documentation_files')),
            value: _includeDocFiles,
            onChanged: (v) => setState(() => _includeDocFiles = v),
          ),
          SwitchListTile(
            title: Text(LocServ.inst.t('include_raster_maps')),
            value: _includeRasterMaps,
            onChanged: (v) => setState(() => _includeRasterMaps = v),
          ),
          // Neither applies to an archive made to be handed on: it carries
          // its files whole, and never a password.
          if (_exportCaves == null) ...[
            SwitchListTile(
              title: Text(LocServ.inst.t('diff_export')),
              subtitle: Text(LocServ.inst.t('diff_export_desc')),
              value: _diffExport,
              onChanged: (v) => setState(() => _diffExport = v),
            ),
            if (exportFtpPasswordsEnabled)
              SwitchListTile(
                title: Text(LocServ.inst.t('export_ftp_passwords')),
                subtitle: Text(LocServ.inst.t('export_ftp_passwords_desc')),
                value: _includeFtpPasswords,
                onChanged: (v) => setState(() => _includeFtpPasswords = v),
              ),
          ],
          const SizedBox(height: 16),
          ElevatedButton.icon(
            icon: const Icon(Icons.archive_outlined),
            label: Text(LocServ.inst.t('export_full_archive')),
            onPressed: _exportCaves?.isEmpty ?? false
                ? null
                : () => _export(context),
          ),
          const Divider(height: 32),

          // -- Import section --
          Text(
            LocServ.inst.t('import_section'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            icon: const Icon(Icons.unarchive_outlined),
            label: Text(LocServ.inst.t('import_archive')),
            onPressed: () => _import(context),
          ),

          // -- Test data section -- builds with sample data enabled, and
          // only actionable when an archive URL is configured.
          if (BuildConfig.sampleDataEnabled &&
              widget.testArchiveSource.isNotEmpty) ...[
            const Divider(height: 32),
            Text(
              LocServ.inst.t('test_data_section'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            // Text(
            //   testArchiveUrl,
            //   style: const TextStyle(fontSize: 11, color: Colors.grey),
            // ),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              icon: const Icon(Icons.download_outlined),
              label: Text(LocServ.inst.t('load_test_data_from_url')),
              onPressed: () => _importTestArchive(context),
            ),
          ] else if (BuildConfig.devToolsEnabled) ...[
            const Divider(height: 32),
            Text(
              LocServ.inst.t('test_data_section'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: Colors.orange),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    LocServ.inst.t('test_archive_url_not_configured'),
                    style: const TextStyle(color: Colors.orange),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ===========================================================================
  //  EXPORT
  // ===========================================================================

  /// Exports the archive. [fullCopy] ignores the choice of caves and the
  /// "changes only" switch: a copy taken before data is replaced must hold
  /// everything.
  Future<void> _export(BuildContext context, {bool fullCopy = false}) async {
    // What leaves the phone, settled before anything is asked or written.
    final caves = fullCopy
        ? null
        : _exportCaves?.map((cave) => cave.uuid).toSet();
    // Without a choice the database goes whole whatever the settings, so all
    // protected caves here are in it.
    if (!await confirmProtectedExport(
      context,
      ref.read(protectedCavesServiceProvider),
      caves == null ? const LeavingEverything() : LeavingCaves(caves),
    )) {
      return;
    }
    if (!context.mounted) return;
    String outputDir;
    if (Platform.isAndroid) {
      // Scoped storage: build the archive in the app cache first, then let
      // the user place it via the system create-document dialog — the dialog
      // itself carries the write grant, so no storage permission is needed.
      outputDir = (await getTemporaryDirectory()).path;
    } else {
      final dir = await FilePicker.platform.getDirectoryPath(
        dialogTitle: LocServ.inst.t('select_folder_save_archive'),
      );
      if (dir == null) return;
      outputDir = dir;
    }

    if (!context.mounted) return;

    final progressKey = GlobalKey<ArchiveProgressDialogState>();
    unawaited(
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => ArchiveProgressDialog(key: progressKey),
      ),
    );

    final service = DataArchiveService(
      ref.read(dataExportImportRepositoryProvider),
    );
    final ExportedArchive exported;
    try {
      // Belt-and-suspenders: even if [_includeFtpPasswords] were somehow
      // set to true (e.g. via tooling outside the UI gate), the
      // build-time [exportFtpPasswordsEnabled] flag still hard-disables
      // password serialization in production builds.
      final includePasswords =
          exportFtpPasswordsEnabled && _includeFtpPasswords;
      exported = await service.exportArchive(
        settings: ExportSettings(
          includeDocumentationFiles: _includeDocFiles,
          includeRasterMaps: _includeRasterMaps,
          diffOnly: _diffExport && !fullCopy,
          includeFtpPasswords: includePasswords,
          caveIds: caves,
        ),
        outputDir: outputDir,
        onProgress: (msg) => progressKey.currentState?.updateMessage(msg),
        profileRepository: includePasswords
            ? ref.read(ftpProfileRepositoryProvider)
            : null,
      );
    } catch (e, st) {
      log.warning('building the export archive failed', e, st);
      if (context.mounted) {
        Navigator.pop(context);
        SnackBarService.showError(LocServ.inst.t('export_failed'));
      }
      return;
    }

    if (!context.mounted) return;
    Navigator.pop(context); // close progress

    if (!Platform.isAndroid) {
      // Written straight into the folder the caver picked.
      await _recordDelivered(service, exported);
      SnackBarService.showSuccess(
        '${LocServ.inst.t('export_success')}: ${exported.path}',
      );
      if (context.mounted) await _showLeftOut(context, exported);
      return;
    }

    // Hand the cached archive to its user-chosen destination; a null result
    // means the user cancelled the save dialog.
    final archive = File(exported.path);
    try {
      final saved = await const SafStorageService().saveDocument(
        fileName: archive.uri.pathSegments.last,
        mimeType: 'application/zip',
        sourcePath: archive.path,
      );
      if (saved != null) {
        await _recordDelivered(service, exported);
        if (context.mounted) {
          SnackBarService.showSuccess(
            '${LocServ.inst.t('export_success')}: $saved',
          );
          await _showLeftOut(context, exported);
        }
      }
    } catch (e, st) {
      log.warning('saving the export archive failed', e, st);
      if (context.mounted) {
        SnackBarService.showError(LocServ.inst.t('export_failed'));
      }
    } finally {
      if (await archive.exists()) await archive.delete();
    }
  }

  /// Says what an export of selected caves left out for concerning other
  /// caves too, so the caver does not promise what is not in it.
  Future<void> _showLeftOut(
    BuildContext context,
    ExportedArchive exported,
  ) async {
    final trips = exported.leftOutTrips;
    final documents = exported.leftOutDocuments;
    if (trips == 0 && documents == 0) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('export_left_out_title')),
        content: Text(
          [
            LocServ.inst.t('export_left_out_body'),
            if (trips > 0)
              LocServ.inst.plural('export_left_out_trips', trips, {
                'count': '$trips',
              }),
            if (documents > 0)
              LocServ.inst.plural('export_left_out_documents', documents, {
                'count': '$documents',
              }),
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(LocServ.inst.t('ok')),
          ),
        ],
      ),
    );
  }

  /// The archive is already where the caver chose, so failing to record
  /// that is not a failed export: the next "changes only" export just
  /// carries more than it needs to.
  Future<void> _recordDelivered(
    DataArchiveService service,
    ExportedArchive exported,
  ) async {
    try {
      await service.recordDelivered(exported);
    } catch (e, st) {
      log.warning('recording the export baseline failed', e, st);
    }
  }

  // ===========================================================================
  //  IMPORT
  // ===========================================================================

  Future<void> _import(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    if (result == null || result.files.single.path == null) return;
    final zipPath = result.files.single.path!;

    if (!context.mounted) return;

    final int? selectedCaves;
    try {
      selectedCaves = await DataArchiveService(
        ref.read(dataExportImportRepositoryProvider),
      ).selectedCaveCount(zipPath);
    } catch (e, st) {
      log.warning('reading the archive failed', e, st);
      SnackBarService.showError(LocServ.inst.t('import_failed'));
      return;
    }
    if (!context.mounted) return;
    if (selectedCaves != null) {
      await _importSelectedCaves(context, zipPath, selectedCaves);
      return;
    }

    // Determine import mode.
    final hasData = await _hasDataForImport();
    if (!context.mounted) return;

    ImportMode mode;
    if (hasData) {
      final selected = await showDialog<ImportMode>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(LocServ.inst.t('import_mode_title')),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, ImportMode.replace),
              child: ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: Text(LocServ.inst.t('import_mode_replace')),
                subtitle: Text(LocServ.inst.t('import_mode_replace_desc')),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, ImportMode.merge),
              child: ListTile(
                leading: const Icon(Icons.merge),
                title: Text(LocServ.inst.t('import_mode_merge')),
                subtitle: Text(LocServ.inst.t('import_mode_merge_desc')),
              ),
            ),
          ],
        ),
      );
      if (selected == null) return;
      mode = selected;
    } else {
      mode = ImportMode.replace;
    }

    if (!context.mounted) return;

    if (mode == ImportMode.replace) {
      await _importReplace(context, zipPath);
    } else {
      await _importMerge(context, zipPath);
    }
  }

  /// Merges an archive of selected caves once the caver agreed. Replacing is
  /// not offered, not even on an empty phone: the rest of the database is
  /// not in there.
  Future<void> _importSelectedCaves(
    BuildContext context,
    String zipPath,
    int caves,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('import_selected_title')),
        content: Text(
          '${LocServ.inst.plural('import_selected_count', caves, {'count': '$caves'})} '
          '${LocServ.inst.t('import_selected_body')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(LocServ.inst.t('cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(LocServ.inst.t('import_selected_merge')),
          ),
        ],
      ),
    );
    if (confirmed == true && context.mounted) {
      await _importMerge(context, zipPath);
    }
  }

  // ---------------------------------------------------------------------------
  //  Replace import
  // ---------------------------------------------------------------------------

  /// Shows why the database cannot be replaced now and returns true while a
  /// sync run is writing to it.
  bool _refuseWhileSyncRuns() {
    if (!ref.read(liveDatabaseSwapProvider).isSyncRunning) return false;
    SnackBarService.showWarning(LocServ.inst.t('database_swap_sync_running'));
    return true;
  }

  Future<void> _importReplace(BuildContext context, String zipPath) async {
    if (_refuseWhileSyncRuns()) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmWithExportDialog(
        text: LocServ.inst.t('confirm_replace_import'),
        exportCopy: () => _export(context, fullCopy: true),
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final progressKey = GlobalKey<ArchiveProgressDialogState>();
    unawaited(
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => ArchiveProgressDialog(key: progressKey),
      ),
    );

    try {
      final service = DataArchiveService(
        ref.read(dataExportImportRepositoryProvider),
        databaseSwap: ref.read(liveDatabaseSwapProvider),
      );
      await service.importArchiveReplace(
        zipPath: zipPath,
        silexgisTokens: ref.read(silexgisTokenStoreProvider),
        silexgisSignInRegistry: ref.read(silexgisAuthRegistryProvider),
        adoptFtpProfiles: ref.read(ftpProfileRepositoryProvider).forgetSecrets,
        onProgress: (msg) => progressKey.currentState?.updateMessage(msg),
      );

      if (context.mounted) {
        Navigator.pop(context);
        SnackBarService.showSuccess(LocServ.inst.t('import_success'));
      }

      await DatabaseRestoreHelper.restartApplication();
    } catch (e, st) {
      log.warning('importing the database failed', e, st);
      if (context.mounted) {
        Navigator.pop(context);
        SnackBarService.showError(databaseFileFailureText('import_failed', e));
      }
    }
  }

  // ---------------------------------------------------------------------------
  //  Merge import
  // ---------------------------------------------------------------------------

  Future<void> _importMerge(BuildContext context, String zipPath) async {
    final progressKey = GlobalKey<ArchiveProgressDialogState>();
    unawaited(
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => ArchiveProgressDialog(key: progressKey),
      ),
    );

    try {
      final service = DataArchiveService(
        ref.read(dataExportImportRepositoryProvider),
      );
      // Read before the merge: what follows it is still needed when the page
      // has closed by the time the merge ends, and ref is gone then.
      final trips = ref.read(caveTripServiceProvider);
      final cachedGeometry = ref.read(caveGeometrySweeperProvider);
      final importResult = await service.importArchiveMerge(
        zipPath: zipPath,
        merger: ref.read(syncArchiveServiceProvider),
        conflictResolver: promptingConflictResolver(context),
        onProgress: (msg) => progressKey.currentState?.updateMessage(msg),
      );
      // The archive can delete or end the trip running here.
      await trips.reconcileActiveTrip();
      // It can delete survey models as well.
      unawaited(cachedGeometry.sweep());

      if (context.mounted) {
        Navigator.pop(context); // close progress
        _showImportResult(context, importResult);
      }
    } on SyncImportCancelledException {
      if (context.mounted) {
        Navigator.pop(context);
        SnackBarService.showWarning(LocServ.inst.t('import_cancelled'));
      }
    } catch (e, st) {
      log.warning('importing the archive failed', e, st);
      if (context.mounted) {
        Navigator.pop(context);
        SnackBarService.showError(LocServ.inst.t('import_failed'));
      }
    }
  }

  // ===========================================================================
  //  TEST DATA – archive download + replace import
  // ===========================================================================

  Future<void> _importTestArchive(BuildContext context) async {
    if (_refuseWhileSyncRuns()) return;
    // Warn if there is existing data that will be overwritten.
    final hasData = await _hasAnyData();
    if (!context.mounted) return;

    if (hasData) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (_) => ConfirmDialog(
          text: LocServ.inst.t('confirm_load_test_data_overwrite'),
        ),
      );
      if (confirmed != true || !context.mounted) return;
    }

    final messageNotifier = ValueNotifier<String>(
      LocServ.inst.t('downloading_test_archive'),
    );
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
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
        urlOrPath: widget.testArchiveSource,
        silexgisTokens: ref.read(silexgisTokenStoreProvider),
        databaseSwap: ref.read(liveDatabaseSwapProvider),
        silexgisSignIns: ref.read(silexgisAuthRegistryProvider),
        onProgress: (msg) => messageNotifier.value = msg,
      );
      if (context.mounted) Navigator.pop(context);
      await DatabaseRestoreHelper.restartApplication();
    } catch (e, st) {
      log.warning('loading the test archive failed', e, st);
      if (context.mounted) {
        Navigator.pop(context);
        SnackBarService.showError(
          LocServ.inst.t('error_downloading_test_archive'),
        );
      }
    } finally {
      messageNotifier.dispose();
    }
  }

  /// Whether the import must offer merge as well as replace.
  Future<bool> _hasDataForImport() async {
    try {
      return await ref.read(dataExportImportRepositoryProvider).hasData();
    } catch (e, st) {
      // An unanswerable check must not skip the replace-or-merge question,
      // which is what protects the data already here.
      AppLogger.of(
        'DataExportImportPage',
      ).warning('hasData query failed; asking as if data exists', e, st);
      return true;
    }
  }

  /// `true` when there are any caves, raster maps, or documentation files.
  Future<bool> _hasAnyData() async {
    try {
      return await ref.read(dataExportImportRepositoryProvider).hasAnyData();
    } catch (e, st) {
      // Failing open would let the replace-import wipe the data without the
      // warning, so an unanswerable check counts as "has data".
      AppLogger.of('DataExportImportPage').warning(
        'hasAnyData count query failed; warning as if data exists',
        e,
        st,
      );
      return true;
    }
  }

  // ---------------------------------------------------------------------------
  //  Import result dialog
  // ---------------------------------------------------------------------------

  void _showImportResult(BuildContext context, SyncImportReport result) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(LocServ.inst.t('import_result_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _resultRow(
                LocServ.inst.t('import_records_imported'),
                result.rowsInserted,
              ),
              _resultRow(
                LocServ.inst.t('import_records_skipped'),
                result.rowsSkipped,
              ),
              _resultRow(
                LocServ.inst.t('import_records_overwritten'),
                result.rowsUpdated,
              ),
              _resultRow(
                LocServ.inst.t('import_files_copied'),
                result.filesCopied,
              ),
              if (result.decisionsPending > 0)
                _resultRow(
                  LocServ.inst.t('import_decisions_pending'),
                  result.decisionsPending,
                ),
              if (result.warnings.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  LocServ.inst.t('import_warnings'),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                ...result.warnings
                    .take(10)
                    .map(
                      (w) => Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Text(
                          w,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.orange,
                          ),
                        ),
                      ),
                    ),
                if (result.warnings.length > 10)
                  Text(
                    '... ${LocServ.inst.t('and')} ${result.warnings.length - 10} ${LocServ.inst.t('more')}',
                    style: const TextStyle(fontSize: 11),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(LocServ.inst.t('ok')),
          ),
        ],
      ),
    );
  }

  Widget _resultRow(String label, int count) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label), Text(count.toString())],
      ),
    );
  }
}
