import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_model/model_splay_offset.dart';
import 'package:speleoloc/services/place_code/cave_local_index_writer.dart';

/// Abstract contract for the cave repository.
abstract class ICaveRepository implements CaveLocalIndexWriter {
  Future<List<Cave>> getCaves();
  Stream<List<Cave>> watchCaves();
  Future<Uuid> addCave(
    String title, {
    Uuid? surfaceAreaUuid,
    String? description,
    String? caveLocalIndex,
  });
  Future<void> updateCave(
    Uuid uuid,
    String title, {
    Uuid? surfaceAreaUuid,
    String? description,
    String? caveLocalIndex,
  });
  Future<void> deleteCave(Uuid uuid);
  Future<List<CaveArea>> getCaveAreas(Uuid caveUuid);

  /// Returns the single [Cave] with [uuid], or `null` if none exists.
  Future<Cave?> findById(Uuid uuid);

  /// Returns the single [CaveArea] with [uuid], or `null` if none exists.
  Future<CaveArea?> findCaveAreaById(Uuid uuid);

  /// Inserts a new [CaveArea] row under [caveUuid] with the given [title].
  /// Stamps audit columns and writes a `change_log` header. Returns the new uuid.
  Future<Uuid> addCaveArea(Uuid caveUuid, String title);

  /// Renames an existing cave area. [oldTitle] is used only to write the
  /// `change_log` diff when it differs from [newTitle].
  Future<void> updateCaveAreaTitle({
    required Uuid uuid,
    required String newTitle,
    String? oldTitle,
  });

  /// Deletes a cave area row, writing a `change_log` tombstone using the
  /// supplied pre-image fields.
  Future<void> deleteCaveArea(CaveArea area);

  /// Returns all [SurfaceArea] rows. Used by list pages that render
  /// `cave.surfaceAreaUuid` as a human-readable label.
  Future<List<SurfaceArea>> getSurfaceAreas();

  /// Inserts a new [SurfaceArea] row. Returns the persisted uuid.
  Future<Uuid> addSurfaceArea({
    required String title,
    String? description,
    String? generalAreaIdentifier,
  });

  /// Updates an existing [SurfaceArea] row, writing the audit columns and a
  /// `change_log` diff (using [existing] as the pre-image).
  Future<void> updateSurfaceArea({
    required SurfaceArea existing,
    required String title,
    String? description,
    String? generalAreaIdentifier,
  });

  /// Deletes a surface area row, writing a `change_log` tombstone.
  Future<void> deleteSurfaceArea(SurfaceArea area);
}

/// Abstract contract for the cave-place repository.
abstract class ICavePlaceRepository {
  Future<List<CavePlace>> getCavePlaces(Uuid caveUuid);
  Stream<List<CavePlace>> watchCavePlaces(Uuid caveUuid);
  Future<void> addCavePlace(
    Uuid caveUuid,
    String title, {
    bool isEntrance = false,
    bool isMainEntrance = false,
  });

  /// Insert a cave place from an arbitrary companion. The repository
  /// stamps audit columns (`createdAt`, `updatedAt`, `createdByUserUuid`,
  /// `lastModifiedByUserUuid`) when not provided and writes a `change_log`
  /// header so syncing detects the new row.
  ///
  /// Returns the persisted row's uuid.
  Future<Uuid> addCavePlaceFromCompanion(CavePlacesCompanion companion);

  /// Update an existing cave place from a partial companion. Only fields
  /// whose `Value.present` is true are written. The repository refreshes
  /// `updatedAt` / `lastModifiedByUserUuid` automatically and writes a
  /// `change_log` diff.
  Future<void> updateCavePlace(Uuid uuid, CavePlacesCompanion patch);

  Future<void> deleteCavePlace(Uuid uuid);

  /// Deletes [uuids] in one transaction, with the same cascades and change
  /// log entries as deleting each on its own, so watchers see one change
  /// rather than one per place.
  Future<void> deleteCavePlaces(List<Uuid> uuids);
  Future<CavePlace?> findById(Uuid uuid);
  Future<CavePlace?> findCavePlaceByCode(String code, Uuid caveUuid);

  /// Case-sensitive title lookup within a single cave. Returns the first
  /// matching place or `null`. Used by the add/edit popups to enforce
  /// per-cave title uniqueness without loading the entire place list.
  Future<CavePlace?> findCavePlaceByTitle(Uuid caveUuid, String title);

  /// The place other than [excludeUuid] that already holds [title] where a
  /// place in [caveAreaUuid] of [caveUuid] would need it — the same area, or
  /// outside any area when [caveAreaUuid] is null. The database refuses a
  /// second one there.
  Future<CavePlace?> findTitleHolder(
    Uuid caveUuid,
    String title, {
    Uuid? caveAreaUuid,
    Uuid? excludeUuid,
  });

  /// Returns the cave-places whose uuid is in [uuids]. Used to resolve a
  /// batch of place references (e.g. trip points) in one round-trip.
  Future<List<CavePlace>> findByIds(Iterable<Uuid> uuids);

  /// Returns the cave-places whose `place_code_identifier == code`,
  /// optionally restricted to a single cave via [caveUuid] (when null the
  /// search is global), and optionally excluding [excludeUuid] (typically
  /// the place currently being edited).
  Future<List<CavePlace>> findByPlaceCodeIdentifier(
    String code, {
    Uuid? caveUuid,
    Uuid? excludeUuid,
  });

  /// Returns the cave-places (across all caves) whose
  /// `qr_code_resource_identifier == code`, optionally excluding
  /// [excludeUuid].
  Future<List<CavePlace>> findByQrCodeResourceIdentifier(
    String code, {
    Uuid? excludeUuid,
  });

  /// Returns the cave-places flagged as entrances in [caveUuid].
  /// When [mainOnly] is true, restricts the result to main entrances.
  /// Optionally excludes [excludeUuid] (the place currently being edited).
  Future<List<CavePlace>> findEntrances(
    Uuid caveUuid, {
    bool mainOnly = false,
    Uuid? excludeUuid,
  });

  /// Returns a map of `caveUuid → number of cave-places under that cave`.
  /// Used by the home-page summary; computed in SQL to avoid loading
  /// every place into memory.
  Future<Map<Uuid, int>> getCavePlaceCountsByCave();

  /// Returns every cave place (across all caves) that has both latitude and
  /// longitude set — the set of places plottable on the surface map.
  Future<List<CavePlace>> getCavePlacesWithCoordinates();

  /// Returns a map of `caveUuid → number of entrance places` (main entrances
  /// included). Counts all entrances, with or without coordinates, so the
  /// surface map can label a single-entrance cave with the cave title alone.
  Future<Map<Uuid, int>> getEntranceCountsByCave();
}

/// Abstract contract for the raster-map repository.
abstract class IRasterMapRepository {
  Future<List<RasterMap>> getRasterMaps(Uuid caveUuid);
  Future<List<CavePlaceWithDefinition>>
  getCavePlacesWithDefinitionsForRasterMap(Uuid caveUuid, Uuid rasterMapUuid);
  Future<void> addRasterMap(RasterMapsCompanion companion);
  Future<void> updateRasterMap(RasterMap rasterMap);
  Future<void> deleteRasterMap(Uuid uuid);
  Future<void> updateRasterMapOrder(List<Uuid> orderedIds);

  /// Returns a map of `caveUuid → number of raster maps under that cave`.
  Future<Map<Uuid, int>> getRasterMapCountsByCave();

  /// Returns raster maps matching `(caveUuid, title, mapType)` — used by
  /// the form to enforce the table UNIQUE constraint without loading every
  /// map.
  Future<List<RasterMap>> findRasterMapsByTitleAndType({
    required Uuid caveUuid,
    required String title,
    required String mapType,
  });

  /// Returns raster maps in [caveUuid] whose `file_hash == hash`. Used by
  /// the form to detect a re-import of the same image.
  Future<List<RasterMap>> findRasterMapsByHash({
    required Uuid caveUuid,
    required String hash,
  });

  /// Returns `true` when at least one raster map exists (not soft-deleted).
  Future<bool> hasAnyRasterMaps();
}

/// Where cave places are in survey models: one station or splay end per
/// place per model document.
abstract class IPlaceStationMappingRepository {
  Future<List<CavePlaceModelStation>> mappingsForModel(
    Uuid documentationFileUuid,
  );
  Stream<List<CavePlaceModelStation>> watchMappingsForModel(
    Uuid documentationFileUuid,
  );
  Future<List<CavePlaceModelStation>> mappingsForPlace(Uuid cavePlaceUuid);

  /// Maps the place to [station] (and, with [splay], to that splay's far
  /// end) in the model, replacing an earlier mapping of the place there.
  /// A splay mapping is stored as needing review.
  Future<CavePlaceModelStation> saveMapping({
    required Uuid cavePlaceUuid,
    required Uuid caveUuid,
    required Uuid documentationFileUuid,
    required String station,
    ModelSplayOffset? splay,
  });

  Future<bool> deleteMapping(Uuid cavePlaceUuid, Uuid documentationFileUuid);

  /// Checks the model's mappings against [stations], every station name the
  /// model's file has now: one whose station is not there is marked as
  /// needing review, one marked so whose station is back is cleared. A splay
  /// end stays to be reviewed either way. Returns how many were newly marked.
  Future<int> reviewMissingStations(
    Uuid documentationFileUuid,
    Set<String> stations,
  );
}

/// The survey model a cave opens by default, when a caver chose one.
abstract class ICaveDefaultModelRepository {
  Future<Uuid?> defaultModelOf(Uuid caveUuid);
  Future<void> setDefaultModel(Uuid caveUuid, Uuid documentationFileUuid);
  Future<void> clearDefaultModel(Uuid caveUuid);
}

/// Abstract contract for the cave-place ↔ raster-map definition repository.
abstract class IDefinitionRepository {
  Future<CavePlaceToRasterMapDefinition?> findDefinition(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
  );

  /// The raster maps that pin [cavePlaceUuid], in one query, so callers that
  /// check several maps do not ask once per map.
  Future<Set<Uuid>> mapUuidsPinning(Uuid cavePlaceUuid);

  Future<List<CavePlaceWithDefinition>>
  getCavePlacesWithDefinitionsForRasterMap(Uuid caveUuid, Uuid rasterMapUuid);
  Future<CavePlaceToRasterMapDefinition> saveDefinition(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
    double imageX,
    double imageY,
  );
  Future<bool> deleteDefinition(Uuid cavePlaceUuid, Uuid rasterMapUuid);

  /// Puts the point [earlier] describes back on its map: over the one the
  /// place has there now, or, when it has none, under its old identity, so
  /// that peers see the same record return rather than a new one.
  Future<void> restoreDefinition(CavePlaceToRasterMapDefinition earlier);

  /// Emits after any write to the points on maps, from any source, so a
  /// screen showing them can reload.
  Stream<void> watchDefinitionChanges();

  /// Returns the number of point definitions linked to [rasterMapUuid].
  Future<int> countDefinitionsForRasterMap(Uuid rasterMapUuid);

  /// Deletes all point definitions linked to [rasterMapUuid]. Returns the number of rows deleted.
  Future<int> deleteAllDefinitionsForRasterMap(Uuid rasterMapUuid);

  /// Moves every point on [rasterMapUuid] by [scaleX] across and [scaleY]
  /// down, for a picture replaced by the same drawing at another size, as
  /// one edit of the caver's. Returns the number of points moved.
  Future<int> scaleDefinitionsForRasterMap(
    Uuid rasterMapUuid, {
    required double scaleX,
    required double scaleY,
  });

  /// Returns every definition whose `raster_map_uuid` is in
  /// [rasterMapUuids]. Empty input returns an empty list without hitting
  /// the database.
  Future<List<CavePlaceToRasterMapDefinition>> getDefinitionsForRasterMaps(
    Iterable<Uuid> rasterMapUuids,
  );
}

/// Abstract contract for the cave-trip read-only / mutation operations.
///
/// Note: trip *state* (active trip, paused flag, log appending) is owned by
/// [CaveTripService]. This repository only exposes table-level operations
/// (lookup by id, list, rename, delete) so screens don't reach into the
/// global `AppDatabase` for them.
abstract class ICaveTripRepository {
  Future<CaveTrip?> findById(Uuid uuid);
  Future<List<CaveTrip>> getCaveTrips(Uuid caveUuid);

  /// Emits after any write to trips or their points, from any source —
  /// a sync import included — so a screen showing them can reload.
  Stream<void> watchTripChanges();
  Future<List<String>> getCaveTripTitles(Uuid caveUuid);
  Future<List<CaveTripPoint>> getTripPoints(Uuid tripUuid);

  /// How many points each of [caveUuid]'s trips holds, in one query. A trip
  /// with none is absent from the map.
  Future<Map<Uuid, int>> getTripPointCountsForCave(Uuid caveUuid);

  /// The documents bound to each of [tripUuid]'s track points, keyed by
  /// point. A point with none is absent from the map.
  Future<Map<Uuid, List<DocumentationFile>>> getTripPointDocuments(
    Uuid tripUuid,
  );
  Future<void> renameCaveTrip(Uuid tripUuid, String newTitle);

  /// Sets who took part in the trip — names separated by commas — and its
  /// free-text details. Blank values are stored as none.
  Future<void> updateTripDetails(
    Uuid tripUuid, {
    required String? participants,
    required String? details,
  });
  Future<void> deleteCaveTrip(Uuid tripUuid);

  /// Replaces the persisted log text for [tripUuid]. Stamps `updatedAt`.
  Future<void> updateTripLog(Uuid tripUuid, String log);
}

/// The report templates a trip can be exported with.
abstract class ITripReportTemplateRepository {
  /// Every template, by title.
  Future<List<TripReportTemplate>> getTripReportTemplates();

  /// Inserts a new trip report template row. Returns the persisted uuid.
  Future<Uuid> insertTripReportTemplate({
    required String title,
    required String fileName,
    required int fileSize,
    required String format,
  });

  /// Removes the template row identified by [uuid] (does not delete the
  /// on-disk template file — callers do that via
  /// [TripReportExportService.deleteTemplateFile]).
  Future<void> deleteTripReportTemplate(Uuid uuid);
}

/// Documentation-file rows and their links to geofeatures.
abstract class IDocumentationRepository {
  /// Builds a [DocumentationGeofeatureLink] from the (mutually exclusive)
  /// uuids supplied. Returns `null` when none of the uuids are provided.
  /// Throws [ArgumentError] if more than one is provided. Mirrors the
  /// pre-existing [AppDatabase.getDocumentationParentLink] semantics so
  /// editor pages can call it without touching the global DB.
  Future<DocumentationGeofeatureLink?> getDocumentationParentLink({
    Uuid? caveUuid,
    Uuid? cavePlaceUuid,
    Uuid? caveAreaUuid,
  });

  /// Returns the single [DocumentationFile] with [uuid], or `null`.
  Future<DocumentationFile?> findById(Uuid uuid);

  /// Returns documentation files matching the supplied size and hash. Used
  /// by the edit screen to surface "similar file already present" hints.
  Future<List<DocumentationFile>> findDuplicates({
    required int fileSize,
    required String fileHash,
  });

  /// Inserts a new documentation-file row (plus optional geofeature link)
  /// in a single transaction. Returns the persisted uuid.
  Future<Uuid> insertDocumentationFile({
    required DocumentationFilesCompanion companion,
    DocumentationGeofeatureLink? parentLink,
  });

  /// Applies a partial update to the documentation-file row identified by
  /// [uuid]. Caller is responsible for `updated_at` /
  /// `last_modified_by_user_uuid` already being present in the companion.
  Future<void> updateDocumentationFile({
    required Uuid uuid,
    required DocumentationFilesCompanion companion,
  });

  /// The longest title a documentation file holds, in characters: the width
  /// of its `title` column, which SilexGIS sync also cuts server titles to.
  static const int maxTitleLength = 50;

  /// Gives the file [uuid] the title [title], trimmed, as a logged edit that
  /// archive and SilexGIS sync carry like any other. The stored file is left
  /// as it is. Returns false, writing nothing, when the file is gone or
  /// already has that title. Throws [ArgumentError] for a title that is empty
  /// or longer than [maxTitleLength].
  Future<bool> renameDocumentationFile({
    required Uuid uuid,
    required String title,
  });

  /// Replaces a full documentation-file row (whole-row update). Used by
  /// the edit page where the caller has already constructed the updated
  /// [DocumentationFile] via `copyWith`.
  Future<void> replaceDocumentationFile(DocumentationFile updated);

  /// Returns documentation files for the given [parentLink], or all files
  /// when [parentLink] is `null`. Mirrors [AppDatabase.getDocumentationFiles]
  /// so callers can avoid importing the global `appDatabase` symbol.
  Future<List<DocumentationFile>> getDocumentationFiles({
    DocumentationGeofeatureLink? parentLink,
  });

  /// The documentation files of every geofeature in [geofeatureUuids] of
  /// [type], read at once, under the geofeature each hangs on. A geofeature
  /// with none, or not on this device, has no entry.
  Future<Map<Uuid, List<DocumentationFile>>> documentationFilesByGeofeature(
    GeofeatureType type,
    Iterable<Uuid> geofeatureUuids,
  );

  /// Returns `true` when at least one documentation file exists (not
  /// soft-deleted).
  Future<bool> hasAnyDocumentationFiles();

  /// The caves, places and areas the documentation file hangs on.
  Future<List<DocumentationGeofeatureLink>> geofeatureLinksOf(
    Uuid documentationFileUuid,
  );

  /// Deletes the documentation file with [uuid] plus its geofeature/trip
  /// link rows, writing a change-log tombstone for every removed row so
  /// the delete propagates to peers on sync. Always use this instead of
  /// [AppDatabase.deleteDocumentationFileByUuid] outside bulk-load paths.
  Future<void> deleteDocumentationFile(Uuid uuid);
}
