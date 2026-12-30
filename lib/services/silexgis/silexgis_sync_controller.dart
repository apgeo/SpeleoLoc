import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/raster_map_picture_files.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_registry.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_stream.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_file_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_linker.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_links_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_planner.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_run.dart';
import 'package:speleoloc/services/silexgis/silexgis_documents_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_documents_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_download_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_download_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_stager.dart';
import 'package:speleoloc/services/silexgis/silexgis_files_network_gate.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_document_updater.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_rekeyer.dart';
import 'package:speleoloc/services/silexgis/silexgis_link_removal_follower.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_own_document_linker.dart';
import 'package:speleoloc/services/silexgis/silexgis_paged_stream_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_reader.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_stations_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_resend_as_new.dart';
import 'package:speleoloc/services/silexgis/silexgis_protected_caves_gate.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_maps_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_picture_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_pins_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_upload_answers.dart';
import 'package:speleoloc/services/silexgis/silexgis_rasters_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_returned_rows.dart';
import 'package:speleoloc/services/silexgis/silexgis_review_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_place_code_settings_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_rows.dart';
import 'package:speleoloc/services/silexgis/silexgis_partial_file_locks.dart';
import 'package:speleoloc/services/silexgis/silexgis_session.dart';
import 'package:speleoloc/services/silexgis/silexgis_staged_upload_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_copies.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_models_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_points_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_recordings_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_upload_answers.dart';
import 'package:speleoloc/services/silexgis/silexgis_trips_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_runner.dart';
import 'package:speleoloc/utils/app_logger.dart';

export 'package:speleoloc/services/silexgis/silexgis_session.dart'
    show SilexgisSession, SilexgisSessionBuilder;

/// Runs one sync against the configured server, and reports what happened.
///
/// **Nothing here is on any path the application needs.** With no profile
/// configured the controller is idle and every caller sees exactly what it
/// sees today; the local database stays the sole source of truth for the
/// running app whether a server exists or not.
class SilexgisSyncController extends ChangeNotifier {
  SilexgisSyncController({
    required AppDatabase db,
    required SilexgisProfileRepository profiles,
    required SilexgisLocalStateRepository localState,
    required SilexgisHeldRowRepository heldRows,
    required SilexgisPeopleRepository people,
    required SilexgisDocumentCatalogueRepository catalogue,
    required ChangeLogger logger,
    required ICaveRepository caves,
    required ICavePlaceRepository places,
    required SilexgisRefreshTokenStore tokens,
    SilexgisAuthRegistry? signIns,
    SilexgisFileCopyRepository? copies,
    SilexgisServerLinkRepository? serverLinks,
    SilexgisStagedUploadRepository? staged,
    SilexgisTripStateRepository? trips,
    SilexgisRasterStateRepository? rasters,
    SilexgisSurveyModelRepository? surveyModels,
    SilexgisServerPlaceCodeSettingsRepository? serverPlaceCodeSettings,
    Future<bool> Function()? fetchesModels,
    Future<Directory> Function() documentsDir =
        getApplicationDocumentsDirectory,
    SilexgisPartialFileLocks? partialFiles,
    NetworkKindProbe? networkProbe,
    SilexgisSessionBuilder? sessionBuilder,
  }) : _db = db,
       _profiles = profiles,
       _localState = localState,
       _heldRows = heldRows,
       _people = people,
       _catalogue = catalogue,
       _logger = logger,
       _caves = caves,
       _places = places,
       _signIns = signIns ?? SilexgisAuthRegistry(store: tokens),
       _copies = copies ?? SilexgisFileCopyRepository(db),
       _serverLinks = serverLinks ?? SilexgisServerLinkRepository(db),
       _staged = staged ?? SilexgisStagedUploadRepository(db),
       _trips = trips ?? SilexgisTripStateRepository(db),
       _rasters = rasters ?? SilexgisRasterStateRepository(db),
       _surveyModels = surveyModels ?? SilexgisSurveyModelRepository(db),
       _serverPlaceCodeSettings =
           serverPlaceCodeSettings ??
           SilexgisServerPlaceCodeSettingsRepository(
             ConfigurationRepository(db),
           ),
       _fetchesModels = fetchesModels ?? _always,
       _documentsDir = documentsDir,
       _partialFiles = partialFiles ?? SilexgisPartialFileLocks(),
       _networkProbe = networkProbe ?? const _UnknownNetwork(),
       _sessionBuilder = sessionBuilder;

  final AppDatabase _db;
  final SilexgisProfileRepository _profiles;
  final SilexgisLocalStateRepository _localState;
  final SilexgisHeldRowRepository _heldRows;
  final SilexgisPeopleRepository _people;
  final SilexgisDocumentCatalogueRepository _catalogue;
  final ChangeLogger _logger;
  final ICaveRepository _caves;
  final ICavePlaceRepository _places;

  /// The sign-ins this run shares with every other caller of the server, so
  /// a refresh made elsewhere during a long run never leaves it holding a
  /// spent token.
  final SilexgisAuthRegistry _signIns;
  final SilexgisFileCopyRepository _copies;
  final SilexgisServerLinkRepository _serverLinks;
  final SilexgisStagedUploadRepository _staged;
  final SilexgisTripStateRepository _trips;
  final SilexgisRasterStateRepository _rasters;
  final SilexgisSurveyModelRepository _surveyModels;
  final SilexgisServerPlaceCodeSettingsRepository _serverPlaceCodeSettings;

  /// Whether this device fetches survey model files during a run, rather
  /// than when the caver asks for one.
  final Future<bool> Function() _fetchesModels;
  static Future<bool> _always() async => true;

  /// The folder documentation files are stored relative to.
  final Future<Directory> Function() _documentsDir;

  /// The partial files every fetch in the app is writing into.
  final SilexgisPartialFileLocks _partialFiles;

  /// Which network the run is on, for the profile's "only over Wi-Fi".
  final NetworkKindProbe _networkProbe;
  final SilexgisSessionBuilder? _sessionBuilder;
  final _log = AppLogger.of('SilexgisSyncController');

  SilexgisSyncProgress _progress = const SilexgisSyncProgress.idle();
  SilexgisSyncProgress get progress => _progress;
  bool get isRunning => _progress.isRunning;

  Completer<void>? _inFlight;

  /// Runs the default profile, if there is one.
  ///
  /// Safe to call while a run is in flight: the call is ignored and the
  /// existing run's completion is returned.
  ///
  /// [fromBeginning] drops the resume position first. A full read is always
  /// correct, and it is the only thing that picks up a row which became
  /// readable — being granted the right to place a cave writes nothing to that
  /// cave's row, so no incremental read will ever carry it.
  ///
  /// [decider] is asked, at most once, whether files may go over mobile data
  /// when the profile keeps them for Wi-Fi. Without one they wait.
  /// [protectedCaves] is asked whether caves that another installation
  /// protects may go to this one, once for each; without it they stay.
  Future<void> syncDefault({
    bool fromBeginning = false,
    SilexgisMobileDataDecider? decider,
    SilexgisProtectedCavesDecider? protectedCaves,
  }) async {
    if (isRunning) return _inFlight?.future;
    final profile = await _profiles.getDefaultProfile();
    if (profile == null) {
      // Not a failure. A server profile is exactly as optional as an FTP one.
      _log.info('no SilexGIS profile is configured; nothing to do');
      _emit(const SilexgisSyncProgress.idle());
      return;
    }
    return sync(
      profile,
      fromBeginning: fromBeginning,
      decider: decider,
      protectedCaves: protectedCaves,
    );
  }

  Future<void> sync(
    SilexgisProfile profile, {
    bool fromBeginning = false,
    SilexgisMobileDataDecider? decider,
    SilexgisProtectedCavesDecider? protectedCaves,
  }) async {
    if (isRunning) return _inFlight?.future;
    final setId = profile.syncSetId;
    if (setId == null || setId.isEmpty) {
      _fail(
        'Choose which caves this device carries before syncing.',
        action: SilexgisAction.surfaceToUser,
      );
      return;
    }

    final completer = _inFlight = Completer<void>();
    SilexgisSession? session;
    try {
      session = (_sessionBuilder ?? _defaultSession)(profile);
      await _run(
        profile,
        session,
        setId,
        fromBeginning: fromBeginning,
        decider: decider,
        protectedCaves: protectedCaves,
      );
    } on SilexgisException catch (e) {
      _fail(e.message, action: e.action, code: _codeOf(e));
    } on Object catch (e, st) {
      _log.severe('the sync run failed', e, st);
      _fail('$e', action: SilexgisAction.retry);
    } finally {
      session?.close();
      _inFlight = null;
      completer.complete();
    }
    return completer.future;
  }

  Future<void> _run(
    SilexgisProfile profile,
    SilexgisSession session,
    String setId, {
    required bool fromBeginning,
    SilexgisMobileDataDecider? decider,
    SilexgisProtectedCavesDecider? protectedCaves,
  }) async {
    // Nothing of the previous run carries over: its counts, reports and
    // failure belong to it, and a copy would add to them or report them as
    // this run's.
    _emit(
      SilexgisSyncProgress(
        phase: SilexgisSyncPhase.authenticating,
        message: 'Signing in to ${profile.displayName}',
      ),
    );
    if (!await session.auth.restore()) {
      // A lapsed session is a reason to ask for a password, never a reason to
      // discard or re-download anything: the local database is the source of
      // truth for everything this device holds.
      _fail(
        'Sign in to ${profile.displayName} again.',
        action: SilexgisAction.reAuth,
      );
      return;
    }

    _emit(_progress.copyWith(phase: SilexgisSyncPhase.askingCapabilities));
    final capabilities = await session.api.capabilities();
    if (!capabilities.speaksOurContract) {
      _fail(
        'This installation speaks version ${capabilities.contractVersion} of '
        'the sync protocol and this application speaks '
        '${SilexgisContract.version}. One of them needs updating.',
        action: SilexgisAction.stop,
        code: SilexgisCodes.contractUnsupported,
      );
      return;
    }
    // Shown on the settings page as what the installation offered as of now.
    await _profiles.recordServedFeatures(
      profile.profileUuid,
      capabilities.features,
    );

    final applier = SilexgisDownloadApplier(
      db: _db,
      logger: _logger,
      localState: _localState,
      heldRows: _heldRows,
      caves: _caves,
      places: _places,
      profileUuid: profile.profileUuid,
    );

    // The write goes first, and the order matters twice over. A row the caver
    // removed here is gone from this database, so a read that ran first would
    // simply put it back — the removal would be undone by the very run meant
    // to carry it. And an edit that loses a conflict is answered with the
    // server's own row while the device still holds its own version, which is
    // what lets the caver see both.
    //
    // So any whole refusal of the write stops the run, rather than only the
    // write: a read after an unsent removal would undo it.
    if (capabilities.servesUpload) {
      _emit(_progress.copyWith(phase: SilexgisSyncPhase.uploading));
      final documents = SilexgisDocumentUploadRun();
      // One of each per run, whatever sends bytes: the caver is asked about
      // mobile data once, and the room left is counted across every file.
      final gate = SilexgisFilesNetworkGate(
        profile: profile,
        profiles: _profiles,
        probe: _networkProbe,
        decider: decider,
      );
      final stager = SilexgisFileStager(
        api: session.transfers,
        staged: _staged,
        profileUuid: profile.profileUuid,
      );
      final rasterParts = capabilities.servesRasters
          ? _rasterParts(
              profile,
              setId,
              stager,
              gate,
              filesAllowed:
                  capabilities.servesDocumentUpload && profile.sendsFiles,
            )
          : null;
      // A row removed there that the caver kept, and has edited since, goes
      // again as new: keeping it, they were told that is what an edit does.
      await SilexgisResendAsNew(
        rekeyer: SilexgisFeatureRekeyer(
          db: _db,
          logger: _logger,
          localState: _localState,
          heldRows: _heldRows,
          serverLinks: _serverLinks,
        ),
        heldRows: _heldRows,
      ).resendEdited(profile.profileUuid);
      final protectedCavesGate = SilexgisProtectedCavesGate(
        db: _db,
        profile: profile,
        decider: protectedCaves,
      );
      final SilexgisUploadReport report;
      try {
        report = await SilexgisUploadRunner(
          api: session.api,
          builder: SilexgisUploadBuilder(
            db: _db,
            localState: _localState,
            heldRows: _heldRows,
            profileUuid: profile.profileUuid,
            uploadsNewRoots: profile.uploadsNewRoots,
          ),
          localState: _localState,
          heldRows: _heldRows,
          profileUuid: profile.profileUuid,
          keepBack: protectedCavesGate.keptBack,
          // Built in this order: a document goes when it hangs on a
          // recording this run sends, and the people part describes the
          // authors every other part names.
          parts: <SilexgisUploadPart>[
            if (capabilities.servesTrips) ..._tripParts(profile),
            ...?rasterParts?.parts,
            if (capabilities.servesDocumentUpload && profile.sendsFiles)
              ..._documentParts(profile, documents, stager, gate),
            if (capabilities.servesPeople)
              SilexgisPeopleUploadPart(
                db: _db,
                people: _people,
                profileUuid: profile.profileUuid,
              ),
            if (capabilities.servesSurveyModels)
              SilexgisPlaceStationsUploadPart(
                db: _db,
                localState: _localState,
                heldRows: _heldRows,
                models: _surveyModels,
                surveyModelsCursor: SilexgisStreamCursorStore(
                  localState: _localState,
                  profileUuid: profile.profileUuid,
                  setId: setId,
                  stream: SyncStream.surveyModels,
                ),
                profileUuid: profile.profileUuid,
              ),
          ],
        ).run(setId, capabilities: capabilities);
      } on SilexgisProblemException catch (e) {
        if (e.code != SilexgisCodes.clientUpdateRequired) rethrow;
        _fail(
          'Uploads from this account wait for a reviewer on '
          '${profile.displayName}, and this version of the app cannot send '
          'them for review. Update the app to sync. Nothing was sent, and '
          'nothing on this device was changed.',
          action: SilexgisAction.stop,
          code: e.code,
        );
        return;
      }

      // A screen may say a refusal in the caver's language from its code
      // alone; the server's own sentence is kept here.
      for (final refusal in report.refusals) {
        _log.info(
          'refused ${refusal.entityTable} ${refusal.entityUuid} '
          '(${refusal.result.code}): ${refusal.result.detail}',
        );
      }
      _emit(
        _progress.copyWith(
          rowsSent: report.written,
          upload: report,
          protectedUndecided: protectedCavesGate.undecided,
          files: rasterParts == null
              ? documents.files
              : documents.files.plus(rasterParts.maps.files),
        ),
      );
    }

    if (capabilities.servesDownload) {
      await _readPart('the caves and places', () async {
        _emit(_progress.copyWith(phase: SilexgisSyncPhase.downloading));
        final report = await SilexgisDownloadRunner(
          api: session.api,
          applier: applier,
          localState: _localState,
          profileUuid: profile.profileUuid,
        ).run(setId, capabilities: capabilities, fromBeginning: fromBeginning);
        final settings = report.settings;
        if (settings != null) {
          // Kept to be compared with this device's own, never applied to them.
          await _serverPlaceCodeSettings.record(
            profile.profileUuid,
            setId,
            settings,
          );
        }

        _emit(
          _progress.copyWith(
            pagesRead: report.pages,
            rowsApplied: report.applied.inserted + report.applied.updated,
            rowsDeleted: report.applied.deleted,
            download: report,
          ),
        );
      });
    }

    if (capabilities.servesPeople) {
      await _readPart(
        'the people directory',
        () => SilexgisPeopleReader(
          db: _db,
          api: session.api,
          people: _people,
          profileUuid: profile.profileUuid,
        ).run(),
        offCodes: SilexgisPeopleReader.offCodes,
      );
    } else {
      // Not offered this run, so no caver is offered a choice from it.
      await _people.clearDirectory(profile.profileUuid);
    }

    if (capabilities.servesDocuments) {
      await _readPart('the photo and document catalogue', () async {
        final linker = SilexgisDocumentLinker(
          db: _db,
          logger: _logger,
          catalogue: _catalogue,
          copies: _copies,
          serverLinks: _serverLinks,
          heldRows: _heldRows,
          profileUuid: profile.profileUuid,
        );
        await SilexgisDocumentsRunner(
          db: _db,
          api: session.api,
          localState: _localState,
          catalogue: _catalogue,
          heldDocuments: SilexgisHeldDocumentUpdater(
            db: _db,
            logger: _logger,
            localState: _localState,
            profileUuid: profile.profileUuid,
          ),
          linker: linker,
          ownLinker: SilexgisOwnDocumentLinker(
            db: _db,
            logger: _logger,
            localState: _localState,
            catalogue: _catalogue,
            copies: _copies,
            linker: linker,
            profileUuid: profile.profileUuid,
          ),
          removals: SilexgisLinkRemovalFollower(
            db: _db,
            logger: _logger,
            catalogue: _catalogue,
            copies: _copies,
            serverLinks: _serverLinks,
            heldRows: _heldRows,
            profileUuid: profile.profileUuid,
          ),
          profileUuid: profile.profileUuid,
        ).run(setId, capabilities: capabilities, fromBeginning: fromBeginning);
      });
    } else {
      // Not offered this run, so nothing is offered to fetch from it.
      await _catalogue.clear(profile.profileUuid);
    }

    // After the features, so a recording finds its cave and a scan its place.
    if (capabilities.servesTrips) {
      await _readPart('the trip recordings', () async {
        final report = await SilexgisTripsRunner(
          api: session.api,
          localState: _localState,
          applier: SilexgisTripApplier(
            db: _db,
            logger: _logger,
            localState: _localState,
            heldRows: _heldRows,
            trips: _trips,
            profileUuid: profile.profileUuid,
          ),
          profileUuid: profile.profileUuid,
        ).run(setId, capabilities: capabilities, fromBeginning: fromBeginning);
        _emit(
          _progress.copyWith(
            rowsApplied: _progress.rowsApplied + report.applied.changed,
            rowsDeleted: _progress.rowsDeleted + report.applied.removed,
            trips: report.applied,
          ),
        );
      });
    }

    // After the features and the catalogue, so a map finds its cave, a pin
    // its place and a picture its description.
    if (capabilities.servesRasters) {
      await _readPart('the raster maps', () async {
        final report = await SilexgisRastersRunner(
          api: session.api,
          localState: _localState,
          applier: SilexgisRasterApplier(
            db: _db,
            logger: _logger,
            localState: _localState,
            heldRows: _heldRows,
            rasters: _rasters,
            catalogue: _catalogue,
            profileUuid: profile.profileUuid,
            pictures: RasterMapPictureFiles(_db, baseDir: _documentsDir),
          ),
          // Map pictures are files, and wait for a network the profile's
          // "only over Wi-Fi" allows; a later run fetches what still lacks
          // one.
          pictures:
              capabilities.servesDocuments && await _filesMayComeDown(profile)
              ? SilexgisRasterPictureFetcher(
                  db: _db,
                  logger: _logger,
                  api: session.api,
                  fetcher:
                      session.files ??
                      SilexgisFileFetcher(baseUri: profile.baseUri),
                  localState: _localState,
                  catalogue: _catalogue,
                  copies: _copies,
                  rasters: _rasters,
                  baseDir: _documentsDir,
                  pictures: RasterMapPictureFiles(_db, baseDir: _documentsDir),
                  profileUuid: profile.profileUuid,
                )
              : null,
          profileUuid: profile.profileUuid,
        ).run(setId, capabilities: capabilities, fromBeginning: fromBeginning);
        _emit(
          _progress.copyWith(
            rowsApplied: _progress.rowsApplied + report.applied.changed,
            rowsDeleted: _progress.rowsDeleted + report.applied.removed,
            rasters: report,
          ),
        );
      });
    }

    // After the features and the catalogue, so a model finds its cave and a
    // mapping its place and its survey file.
    if (capabilities.servesSurveyModels) {
      await _readPart('the survey models', () async {
        final copies = SilexgisSurveyModelCopies(
          db: _db,
          logger: _logger,
          copies: _copies,
          baseDir: _documentsDir,
        );
        final report = await SilexgisSurveyModelsRunner(
          api: session.api,
          localState: _localState,
          models: _surveyModels,
          applier: SilexgisSurveyModelApplier(
            db: _db,
            logger: _logger,
            localState: _localState,
            heldRows: _heldRows,
            models: _surveyModels,
            copies: copies,
            profileUuid: profile.profileUuid,
          ),
          fetcher: await _mayFetchModels(profile)
              ? SilexgisSurveyModelFetcher(
                  db: _db,
                  api: session.api,
                  fetcher:
                      session.files ??
                      SilexgisFileFetcher(baseUri: profile.baseUri),
                  store: SilexgisDocumentFileStore(
                    baseDir: _documentsDir,
                    locks: _partialFiles,
                  ),
                  models: _surveyModels,
                  copies: copies,
                  profileUuid: profile.profileUuid,
                )
              : null,
          profileUuid: profile.profileUuid,
        ).run(setId, capabilities: capabilities, fromBeginning: fromBeginning);
        _emit(
          _progress.copyWith(
            rowsApplied: _progress.rowsApplied + report.applied.changed,
            rowsDeleted: _progress.rowsDeleted + report.applied.removed,
            surveyModels: report.applied,
          ),
        );
      });
    }

    // Last, so that an accepted revision lands on rows already here.
    if (capabilities.servesReviews) {
      await _readPart('the review decisions', () async {
        await SilexgisReviewRunner(
          db: _db,
          api: session.api,
          localState: _localState,
          heldRows: _heldRows,
          placer: buildSilexgisServerRowPlacer(
            db: _db,
            logger: _logger,
            localState: _localState,
            heldRows: _heldRows,
            caves: _caves,
            places: _places,
            catalogue: _catalogue,
            trips: _trips,
            rasters: _rasters,
          ),
          profileUuid: profile.profileUuid,
        ).run(setId, capabilities: capabilities, fromBeginning: fromBeginning);
      });
    }

    final reviews = await _heldRows.counts(
      profile.profileUuid,
      returned: (await SilexgisReturnedRows(
        db: _db,
        heldRows: _heldRows,
      ).read(profile.profileUuid)).length,
    );
    _emit(
      _progress.copyWith(
        phase: SilexgisSyncPhase.completed,
        reviews: reviews,
        message: _summary(reviews),
      ),
    );
  }

  /// Model files are fetched by the run when the caver lets it, and only on a
  /// network the profile's "only over Wi-Fi" allows. Nobody is asked: a model
  /// that waits is fetched by a later run, or when the caver opens it.
  Future<bool> _mayFetchModels(SilexgisProfile profile) async =>
      await _fetchesModels() && await _filesMayComeDown(profile);

  /// Whether a run may fetch files over the network the device is on now,
  /// by the profile's "only over Wi-Fi". Nobody is asked: the question is
  /// about sending, and what a run fetches can wait for a later run.
  Future<bool> _filesMayComeDown(SilexgisProfile profile) async {
    final kind = profile.filesOnlyOverWifi
        ? await _networkProbe.current()
        : NetworkKind.unknown;
    return silexgisFilesVerdict(profile, kind) == SilexgisFilesVerdict.send;
  }

  /// The two trip sections: recordings first, so a scan goes with a
  /// recording that goes.
  List<SilexgisUploadPart> _tripParts(SilexgisProfile profile) {
    final answers = SilexgisTripUploadAnswers(
      localState: _localState,
      heldRows: _heldRows,
      trips: _trips,
      profileUuid: profile.profileUuid,
    );
    return <SilexgisUploadPart>[
      SilexgisTripRecordingsUploadPart(
        db: _db,
        localState: _localState,
        heldRows: _heldRows,
        answers: answers,
        profileUuid: profile.profileUuid,
      ),
      SilexgisTripPointsUploadPart(
        db: _db,
        localState: _localState,
        heldRows: _heldRows,
        trips: _trips,
        answers: answers,
        profileUuid: profile.profileUuid,
      ),
    ];
  }

  /// The two raster sections: maps first, so a pin goes with a map that
  /// goes. A map's picture goes only when files may.
  ({SilexgisRasterMapsUploadPart maps, List<SilexgisUploadPart> parts})
  _rasterParts(
    SilexgisProfile profile,
    String setId,
    SilexgisFileStager stager,
    SilexgisFilesNetworkGate gate, {
    required bool filesAllowed,
  }) {
    final answers = SilexgisRasterUploadAnswers(
      localState: _localState,
      heldRows: _heldRows,
      rasters: _rasters,
      staged: _staged,
      rastersCursor: SilexgisStreamCursorStore(
        localState: _localState,
        profileUuid: profile.profileUuid,
        setId: setId,
        stream: SyncStream.rasters,
      ),
      profileUuid: profile.profileUuid,
    );
    final maps = SilexgisRasterMapsUploadPart(
      db: _db,
      localState: _localState,
      heldRows: _heldRows,
      rasters: _rasters,
      answers: answers,
      stager: stager,
      gate: gate,
      baseDir: _documentsDir,
      profileUuid: profile.profileUuid,
      filesAllowed: filesAllowed,
    );
    return (
      maps: maps,
      parts: <SilexgisUploadPart>[
        maps,
        SilexgisRasterPinsUploadPart(
          db: _db,
          localState: _localState,
          heldRows: _heldRows,
          rasters: _rasters,
          answers: answers,
          profileUuid: profile.profileUuid,
        ),
      ],
    );
  }

  /// The two document sections, sharing one plan: `documents` first, so a
  /// link waits with a document whose bytes wait.
  List<SilexgisUploadPart> _documentParts(
    SilexgisProfile profile,
    SilexgisDocumentUploadRun run,
    SilexgisFileStager stager,
    SilexgisFilesNetworkGate gate,
  ) => <SilexgisUploadPart>[
    SilexgisDocumentsUploadPart(
      planner: SilexgisDocumentUploadPlanner(
        db: _db,
        localState: _localState,
        heldRows: _heldRows,
        copies: _copies,
        staged: _staged,
        catalogue: _catalogue,
        serverLinks: _serverLinks,
        profileUuid: profile.profileUuid,
      ),
      run: run,
      stager: stager,
      gate: gate,
      staged: _staged,
      localState: _localState,
      heldRows: _heldRows,
      serverLinks: _serverLinks,
      baseDir: _documentsDir,
      profileUuid: profile.profileUuid,
    ),
    SilexgisDocumentLinksUploadPart(
      run: run,
      serverLinks: _serverLinks,
      heldRows: _heldRows,
      profileUuid: profile.profileUuid,
    ),
  ];

  /// Runs one read part of a run.
  ///
  /// A part the installation answers as switched off stops on its own and the
  /// run goes on with the rest: `features` is worked out per request, so a
  /// part named at the start of a run can be gone by the time it is read. The
  /// next run asks the capabilities again.
  Future<void> _readPart(
    String part,
    Future<void> Function() read, {
    Set<String> offCodes = const <String>{SilexgisCodes.featureDisabled},
  }) async {
    try {
      await read();
    } on SilexgisProblemException catch (e) {
      if (!offCodes.contains(e.code)) rethrow;
      _log.info('$part is switched off on this installation (${e.code})');
      _emit(
        _progress.copyWith(
          unavailable: <SilexgisUnavailablePart>[
            ..._progress.unavailable,
            SilexgisUnavailablePart(part: part, detail: e.problem.detail),
          ],
        ),
      );
    }
  }

  SilexgisSession _defaultSession(SilexgisProfile profile) =>
      SilexgisSession.signedIn(profile, _signIns);

  String _summary(SilexgisReviewCounts reviews) {
    final parts = <String>[
      if (_progress.rowsApplied > 0) '${_progress.rowsApplied} received',
      if (_progress.rowsDeleted > 0) '${_progress.rowsDeleted} removed',
      if (_progress.rowsSent > 0) '${_progress.rowsSent} sent',
      if (reviews.waiting > 0) '${reviews.waiting} waiting for review',
    ];
    final summary = parts.isEmpty
        ? 'Already level with the server.'
        : parts.join(', ');
    if (_progress.unavailable.isEmpty) return summary;
    final off = _progress.unavailable.map((u) => u.part).join(', ');
    return '$summary The server does not offer $off at the moment.';
  }

  static String? _codeOf(SilexgisException e) => switch (e) {
    SilexgisProblemException() => e.code,
    SilexgisAuthException() => e.code,
    _ => null,
  };

  void _fail(String message, {required SilexgisAction action, String? code}) {
    // The screen may show its own sentence for the code; this one, often the
    // server's, stays here.
    _log.info('the run stopped (${code ?? 'no code'}): $message');
    _emit(
      _progress.copyWith(
        phase: SilexgisSyncPhase.failed,
        message: message,
        action: action,
        code: code,
      ),
    );
  }

  /// Replacing the database rebuilds the provider and disposes this
  /// controller; a run already under way still reports when it ends.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _emit(SilexgisSyncProgress progress) {
    _progress = progress;
    if (!_disposed) notifyListeners();
  }
}

/// A network nothing could be asked about: treated as one that may cost.
class _UnknownNetwork implements NetworkKindProbe {
  const _UnknownNetwork();

  @override
  Future<NetworkKind> current() async => NetworkKind.unknown;
}
