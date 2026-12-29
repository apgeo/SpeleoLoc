import 'dart:io';

import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_model/place_station_mapping_repository.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/cave_trip_repository.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/definition_repository.dart';
import 'package:speleoloc/services/documentation_repository.dart';
import 'package:speleoloc/services/raster_map_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_conflict_override.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_rekeyer.dart';
import 'package:speleoloc/services/silexgis/silexgis_resend_as_new.dart';
import 'package:speleoloc/services/silexgis/silexgis_returned_rows.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_decision.dart';
import 'package:speleoloc/services/silexgis/silexgis_decisions_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_discarded_document.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_decisions.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_link_decisions.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_decisions.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_station_decisions.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_decisions.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_rows.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_version_reread.dart';
import 'package:speleoloc/services/silexgis/silexgis_staged_upload_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_decisions.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_state_repository.dart';
import 'package:speleoloc/utils/clock.dart';

/// The decisions service with every section's resolver, wired the way the
/// application wires it. [documentsDir] is where documentation files are
/// stored; a test that throws a fetched document away names its own.
SilexgisDecisionsService buildDecisionsService({
  required AppDatabase db,
  required ChangeLogger logger,
  required CurrentUserService currentUser,
  required SilexgisLocalStateRepository localState,
  required SilexgisHeldRowRepository heldRows,
  Clock clock = const SystemClock(),
  Future<Directory> Function()? documentsDir,
}) {
  final reread = SilexgisServerVersionReread(
    localState: localState,
    heldRows: heldRows,
  );
  final caves = CaveRepository(db, currentUser, logger, clock: clock);
  final places = CavePlaceRepository(db, currentUser, logger, clock: clock);
  final placer = buildSilexgisServerRowPlacer(
    db: db,
    logger: logger,
    localState: localState,
    heldRows: heldRows,
    caves: caves,
    places: places,
    catalogue: SilexgisDocumentCatalogueRepository(db),
    trips: SilexgisTripStateRepository(db),
    rasters: SilexgisRasterStateRepository(db),
    clock: clock,
  );
  final tripService = CaveTripService(
    db,
    logger,
    currentUser,
    ConfigurationRepository(db),
    clock: clock,
  );
  return SilexgisDecisionsService(
    localState: localState,
    heldRows: heldRows,
    returned: SilexgisReturnedRows(db: db, heldRows: heldRows),
    resolvers: <SilexgisDecisionResolver>[
      SilexgisFeatureDecisions(
        db: db,
        localState: localState,
        reread: reread,
        placer: placer,
        override: SilexgisConflictOverride(
          localState: localState,
          heldRows: heldRows,
        ),
        resend: SilexgisResendAsNew(
          rekeyer: SilexgisFeatureRekeyer(
            db: db,
            logger: logger,
            localState: localState,
            heldRows: heldRows,
            serverLinks: SilexgisServerLinkRepository(db, clock: clock),
            clock: clock,
          ),
          heldRows: heldRows,
        ),
        caves: caves,
        places: places,
      ),
      SilexgisDocumentDecisions(
        db: db,
        reread: reread,
        placer: placer,
        documents: DocumentationRepository(db, logger, currentUser),
        discarded: SilexgisDiscardedDocument(
          db: db,
          copies: SilexgisFileCopyRepository(db, clock: clock),
          staged: SilexgisStagedUploadRepository(db, clock: clock),
          baseDir:
              documentsDir ??
              () async => Directory(
                '${Directory.systemTemp.path}/speleoloc_no_documents',
              ),
        ),
      ),
      SilexgisDocumentLinkDecisions(
        db: db,
        logger: logger,
        reread: reread,
        placer: placer,
        heldRows: heldRows,
      ),
      SilexgisTripDecisions(
        db: db,
        reread: reread,
        placer: placer,
        trips: CaveTripRepository(db, logger),
        removeScan: tripService.deletePoint,
      ),
      SilexgisRasterDecisions(
        db: db,
        reread: reread,
        placer: placer,
        maps: RasterMapRepository(db, currentUser, logger, clock: clock),
        pins: DefinitionRepository(db, currentUser, logger, clock: clock),
      ),
      SilexgisPlaceStationDecisions(
        db: db,
        reread: reread,
        placer: placer,
        mappings: PlaceStationMappingRepository(
          db,
          currentUser,
          logger,
          clock: clock,
        ),
      ),
    ],
  );
}
