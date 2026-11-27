import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/legacy_timestamps.dart';
import 'package:speleoloc/data/source/database/migrations/schema_upgrade.dart';
import 'package:speleoloc/data/source/database/test_data_helper.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/contained_path.dart';
import 'package:speleoloc/utils/uuid.dart';

export 'package:speleoloc/utils/uuid.dart' show Uuid, UuidConverter;

part 'app_database.g.dart';

/// Process-wide database instance. To swap it (restore/import/reinitialize)
/// use `replaceAppDatabase()` from service_locator.dart — a direct
/// reassignment leaves provider-derived objects on the old, closed instance.
AppDatabase appDatabase = AppDatabase();

class DatabaseMigrationEvent {
  const DatabaseMigrationEvent({
    required this.fromVersion,
    required this.toVersion,
    required this.timestamp,
  });

  final int fromVersion;
  final int toVersion;
  final DateTime timestamp;
}

class DatabaseMigrationMonitor {
  DatabaseMigrationMonitor._();

  static DatabaseMigrationEvent? _lastEvent;

  static void record({required int fromVersion, required int toVersion}) {
    _lastEvent = DatabaseMigrationEvent(
      fromVersion: fromVersion,
      toVersion: toVersion,
      timestamp: DateTime.now(),
    );
    AppLogger.of(
      'DatabaseMigrationMonitor',
    ).info('Upgrade performed: v$fromVersion -> v$toVersion');
  }

  static DatabaseMigrationEvent? consumeLatest() {
    final event = _lastEvent;
    _lastEvent = null;
    return event;
  }
}

enum GeofeatureType {
  cave('cave'),
  cavePlace('cave_place'),
  caveArea('cave_area');

  const GeofeatureType(this.dbValue);
  final String dbValue;

  static GeofeatureType? fromDbValue(String? value) {
    if (value == null) return null;
    for (final type in GeofeatureType.values) {
      if (type.dbValue == value) return type;
    }
    return null;
  }
}

class DocumentationGeofeatureLink {
  final GeofeatureType type;
  final Uuid geofeatureUuid;

  const DocumentationGeofeatureLink({
    required this.type,
    required this.geofeatureUuid,
  });
}

class CavePlaceWithDefinition {
  final CavePlace cavePlace;
  final CavePlaceToRasterMapDefinition? definition;

  CavePlaceWithDefinition(this.cavePlace, this.definition);
}

@DriftDatabase(include: {'./tables.drift'})
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());

  AppDatabase.forTesting(super.executor);

  /// Opens the database stored in [file] rather than the app's own — the
  /// copy inside an imported data export.
  AppDatabase.file(File file) : super(NativeDatabase.createInBackground(file));

  @override
  int get schemaVersion => 37;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      final stamped = details.versionBefore;
      if (stamped != null && !details.hadUpgrade) {
        await upgradeSchema(
          this,
          createMigrator(),
          from: stamped,
          to: details.versionNow,
        );
      }
      await customStatement('PRAGMA foreign_keys = ON');
      await normalizeLegacyTimestampsOnce(this);
      if (details.hadUpgrade) {
        DatabaseMigrationMonitor.record(
          fromVersion: details.versionBefore ?? 0,
          toVersion: details.versionNow,
        );
      }
    },
    onUpgrade: (migrator, from, to) =>
        upgradeSchema(this, migrator, from: from, to: to),
  );

  Future<Uuid> insertCaveTrip({
    required Uuid caveUuid,
    required String title,
    String? description,
    required int startedAt,
    required Uuid authorUuid,
    Uuid? deviceUuid,
  }) async {
    final uuid = Uuid.v7();
    final now = DateTime.now().millisecondsSinceEpoch;
    await into(caveTrips).insert(
      CaveTripsCompanion.insert(
        uuid: uuid,
        caveUuid: caveUuid,
        title: title,
        description: Value(description),
        tripStartedAt: startedAt,
        createdAt: Value(now),
        updatedAt: Value(now),
        createdByUserUuid: Value(authorUuid),
        lastModifiedByUserUuid: Value(authorUuid),
        deviceUuid: Value(deviceUuid),
      ),
    );
    return uuid;
  }

  Future<void> endCaveTrip(Uuid tripUuid, {required Uuid authorUuid}) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        tripEndedAt: Value(now),
        updatedAt: Value(now),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
  }

  /// Moves a trip's recorded window. Only the values passed are written, so
  /// a caller correcting the start cannot accidentally clear the end.
  Future<void> updateCaveTripWindow(
    Uuid tripUuid, {
    int? startedAt,
    int? endedAt,
    required Uuid authorUuid,
  }) async {
    if (startedAt == null && endedAt == null) return;
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        tripStartedAt: startedAt == null
            ? const Value.absent()
            : Value(startedAt),
        tripEndedAt: endedAt == null ? const Value.absent() : Value(endedAt),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
  }

  /// Writes who took part in the trip and its free-text details.
  Future<void> updateCaveTripDetails(
    Uuid tripUuid, {
    required String? participants,
    required String? description,
  }) async {
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        participants: Value(participants),
        description: Value(description),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  Future<CaveTrip?> getActiveTripForCave(Uuid caveUuid) async {
    return (select(caveTrips)
          ..where(
            (t) => t.caveUuid.equalsValue(caveUuid) & t.tripEndedAt.isNull(),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.tripStartedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<CaveTrip?> getActiveTrip() async {
    return (select(caveTrips)
          ..where((t) => t.tripEndedAt.isNull())
          ..orderBy([(t) => OrderingTerm.desc(t.tripStartedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  /// [scannedAt] (epoch ms) overrides the scan time, for points the user
  /// fills in after the fact; omitted it defaults to now.
  Future<Uuid> insertTripPoint({
    required Uuid tripUuid,
    required Uuid cavePlaceUuid,
    String? notes,
    required Uuid authorUuid,
    int? scannedAt,
  }) async {
    final uuid = Uuid.v7();
    final now = DateTime.now().millisecondsSinceEpoch;
    await into(caveTripPoints).insert(
      CaveTripPointsCompanion.insert(
        uuid: uuid,
        caveTripUuid: tripUuid,
        cavePlaceUuid: Value(cavePlaceUuid),
        scannedAt: scannedAt ?? now,
        notes: Value(notes),
        createdAt: Value(now),
        updatedAt: Value(now),
        createdByUserUuid: Value(authorUuid),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
    return uuid;
  }

  Future<List<CaveTripPoint>> getTripPoints(Uuid tripUuid) async {
    return (select(caveTripPoints)
          ..where((t) => t.caveTripUuid.equalsValue(tripUuid))
          ..orderBy([(t) => OrderingTerm.asc(t.scannedAt)]))
        .get();
  }

  Future<CaveTripPoint?> getTripPoint(Uuid pointUuid) async {
    return (select(
      caveTripPoints,
    )..where((t) => t.uuid.equalsValue(pointUuid))).getSingleOrNull();
  }

  Future<void> updateTripPointScannedAt(
    Uuid pointUuid,
    int scannedAt, {
    required Uuid authorUuid,
  }) async {
    await (update(
      caveTripPoints,
    )..where((t) => t.uuid.equalsValue(pointUuid))).write(
      CaveTripPointsCompanion(
        scannedAt: Value(scannedAt),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
  }

  Future<void> deleteTripPoint(Uuid pointUuid) async {
    await (delete(
      caveTripPoints,
    )..where((t) => t.uuid.equalsValue(pointUuid))).go();
  }

  /// Binds [docUuid] to the track point it was captured at. Upserts, so a
  /// re-run of the media import does not duplicate the link.
  Future<Uuid> linkDocumentToTripPoint(
    Uuid docUuid,
    Uuid pointUuid, {
    required Uuid authorUuid,
  }) async {
    final existing =
        await (select(documentationFilesToCaveTripPoints)..where(
              (t) =>
                  t.documentationFileUuid.equalsValue(docUuid) &
                  t.caveTripPointUuid.equalsValue(pointUuid),
            ))
            .getSingleOrNull();
    if (existing != null) return existing.uuid;
    final uuid = Uuid.v7();
    await into(documentationFilesToCaveTripPoints).insert(
      DocumentationFilesToCaveTripPointsCompanion.insert(
        uuid: uuid,
        documentationFileUuid: docUuid,
        caveTripPointUuid: pointUuid,
        createdAt: Value(DateTime.now().millisecondsSinceEpoch),
        createdByUserUuid: Value(authorUuid),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
    return uuid;
  }

  Future<List<DocumentationFilesToCaveTripPoint>> getTripPointDocumentLinks(
    Uuid pointUuid,
  ) async {
    return (select(
      documentationFilesToCaveTripPoints,
    )..where((t) => t.caveTripPointUuid.equalsValue(pointUuid))).get();
  }

  /// The documents bound to each track point of [tripUuid], keyed by point,
  /// in the order they were attached. One query for the whole trip, so the
  /// trip screen does not ask once per row.
  Future<Map<Uuid, List<DocumentationFile>>> getTripPointDocuments(
    Uuid tripUuid,
  ) async {
    final links = documentationFilesToCaveTripPoints;
    final rows =
        await (select(links).join([
                innerJoin(
                  documentationFiles,
                  documentationFiles.uuid.equalsExp(
                    links.documentationFileUuid,
                  ),
                ),
                innerJoin(
                  caveTripPoints,
                  caveTripPoints.uuid.equalsExp(links.caveTripPointUuid),
                ),
              ])
              ..where(caveTripPoints.caveTripUuid.equalsValue(tripUuid))
              ..orderBy([OrderingTerm.asc(links.createdAt)]))
            .get();
    final byPoint = <Uuid, List<DocumentationFile>>{};
    for (final row in rows) {
      byPoint
          .putIfAbsent(row.readTable(links).caveTripPointUuid, () => [])
          .add(row.readTable(documentationFiles));
    }
    return byPoint;
  }

  Future<void> deleteTripPointDocumentLinks(Uuid pointUuid) async {
    await (delete(
      documentationFilesToCaveTripPoints,
    )..where((t) => t.caveTripPointUuid.equalsValue(pointUuid))).go();
  }

  Future<List<CaveTrip>> getCaveTrips(Uuid caveUuid) async {
    return (select(caveTrips)
          ..where((t) => t.caveUuid.equalsValue(caveUuid))
          ..orderBy([(t) => OrderingTerm.desc(t.tripStartedAt)]))
        .get();
  }

  Future<List<String>> getCaveTripTitles(Uuid caveUuid) async {
    final trips = await (select(
      caveTrips,
    )..where((t) => t.caveUuid.equalsValue(caveUuid))).get();
    return trips.map((t) => t.title).toList();
  }

  /// Binds [docUuid] to [tripUuid] and returns the new link's uuid, or null
  /// when the two are linked already. Looked up first: the pair is a unique
  /// key whose conflict clause would roll back the caller's transaction.
  Future<Uuid?> linkDocumentToTrip(
    Uuid docUuid,
    Uuid tripUuid, {
    required Uuid authorUuid,
  }) async {
    final existing =
        await (select(documentationFilesToCaveTrips)
              ..where(
                (t) =>
                    t.documentationFileUuid.equalsValue(docUuid) &
                    t.caveTripUuid.equalsValue(tripUuid),
              )
              ..limit(1))
            .getSingleOrNull();
    if (existing != null) return null;
    final uuid = Uuid.v7();
    await into(documentationFilesToCaveTrips).insert(
      DocumentationFilesToCaveTripsCompanion.insert(
        uuid: uuid,
        documentationFileUuid: docUuid,
        caveTripUuid: tripUuid,
        createdAt: Value(DateTime.now().millisecondsSinceEpoch),
        createdByUserUuid: Value(authorUuid),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
    return uuid;
  }

  Future<void> deleteCaveTrip(Uuid tripUuid) async {
    await transaction(() async {
      await (delete(
        documentationFilesToCaveTrips,
      )..where((t) => t.caveTripUuid.equalsValue(tripUuid))).go();
      // Point links reference the points, so they go first.
      await customStatement(
        'DELETE FROM documentation_files_to_cave_trip_points '
        'WHERE cave_trip_point_uuid IN '
        '(SELECT uuid FROM cave_trip_points WHERE cave_trip_uuid = ?)',
        [tripUuid.bytes],
      );
      await (delete(
        caveTripPoints,
      )..where((t) => t.caveTripUuid.equalsValue(tripUuid))).go();
      await (delete(
        caveTrips,
      )..where((t) => t.uuid.equalsValue(tripUuid))).go();
    });
  }

  /// Reactivates a previously ended trip: clears [tripEndedAt], resets
  /// [tripStartedAt] to now, and records the author.
  Future<void> restartCaveTrip(
    Uuid tripUuid, {
    required Uuid authorUuid,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        tripEndedAt: const Value(null),
        tripStartedAt: Value(now),
        updatedAt: Value(now),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
  }

  Future<void> renameCaveTrip(Uuid tripUuid, String newTitle) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(title: Value(newTitle), updatedAt: Value(now)),
    );
  }

  Future<void> appendToTripLog(Uuid tripUuid, String formattedLine) async {
    await transaction(() async {
      final trip = await (select(
        caveTrips,
      )..where((t) => t.uuid.equalsValue(tripUuid))).getSingleOrNull();
      if (trip == null) return;
      final current = trip.log ?? '';
      final newLog = current.isEmpty
          ? formattedLine
          : '$current\n$formattedLine';
      await (update(
        caveTrips,
      )..where((t) => t.uuid.equalsValue(tripUuid))).write(
        CaveTripsCompanion(
          log: Value(newLog),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    });
  }

  /// Writes a log rendered from the trip's own points. Such a log matches
  /// them by definition, so any out-of-date mark goes in the same write.
  Future<void> writeRenderedTripLog(Uuid tripUuid, String log) async {
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        log: Value(log),
        logStaleSince: const Value(null),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  /// Marks the trip's log out of date since [at] (epoch ms), or clears the
  /// mark when [at] is null.
  Future<void> setTripLogStaleSince(Uuid tripUuid, int? at) async {
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        logStaleSince: Value(at),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  Future<void> updateTripLog(Uuid tripUuid, String log) async {
    await (update(caveTrips)..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        log: Value(log),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  Future<List<TripReportTemplate>> getTripReportTemplates() async {
    return (select(
      tripReportTemplates,
    )..orderBy([(t) => OrderingTerm.asc(t.title)])).get();
  }

  Future<TripReportTemplate?> getTripReportTemplate(Uuid uuid) async {
    return (select(
      tripReportTemplates,
    )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
  }

  Future<Uuid> insertTripReportTemplate({
    required String title,
    required String fileName,
    required int fileSize,
    required String format,
  }) async {
    final uuid = Uuid.v7();
    await into(tripReportTemplates).insert(
      TripReportTemplatesCompanion.insert(
        uuid: uuid,
        title: title,
        fileName: fileName,
        fileSize: fileSize,
        format: format,
        createdAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
    return uuid;
  }

  Future<void> deleteTripReportTemplate(Uuid uuid) async {
    await (delete(
      tripReportTemplates,
    )..where((t) => t.uuid.equalsValue(uuid))).go();
  }

  Future<bool> _geofeatureExists(
    GeofeatureType type,
    Uuid geofeatureUuid,
  ) async {
    switch (type) {
      case GeofeatureType.cave:
        final cave = await (select(
          caves,
        )..where((t) => t.uuid.equalsValue(geofeatureUuid))).getSingleOrNull();
        return cave != null;
      case GeofeatureType.cavePlace:
        final cavePlace = await (select(
          cavePlaces,
        )..where((t) => t.uuid.equalsValue(geofeatureUuid))).getSingleOrNull();
        return cavePlace != null;
      case GeofeatureType.caveArea:
        final caveArea = await (select(
          caveAreas,
        )..where((t) => t.uuid.equalsValue(geofeatureUuid))).getSingleOrNull();
        return caveArea != null;
    }
  }

  Future<void> _assertValidGeofeatureLink(
    DocumentationGeofeatureLink link,
  ) async {
    final exists = await _geofeatureExists(link.type, link.geofeatureUuid);
    if (!exists) {
      throw StateError(
        'Invalid geofeature link: ${link.type.dbValue}(${link.geofeatureUuid}) does not exist.',
      );
    }
  }

  Future<DocumentationGeofeatureLink?> getDocumentationParentLink({
    Uuid? caveUuid,
    Uuid? cavePlaceUuid,
    Uuid? caveAreaUuid,
  }) async {
    final provided = [
      caveUuid,
      cavePlaceUuid,
      caveAreaUuid,
    ].where((v) => v != null).length;
    if (provided == 0) return null;
    if (provided > 1) {
      throw ArgumentError(
        'Only one of caveUuid, cavePlaceUuid, caveAreaUuid can be provided.',
      );
    }

    if (caveUuid != null) {
      return DocumentationGeofeatureLink(
        type: GeofeatureType.cave,
        geofeatureUuid: caveUuid,
      );
    }
    if (cavePlaceUuid != null) {
      return DocumentationGeofeatureLink(
        type: GeofeatureType.cavePlace,
        geofeatureUuid: cavePlaceUuid,
      );
    }
    return DocumentationGeofeatureLink(
      type: GeofeatureType.caveArea,
      geofeatureUuid: caveAreaUuid!,
    );
  }

  Future<void> insertDocumentationLink({
    required Uuid documentationFileUuid,
    required DocumentationGeofeatureLink link,
    Uuid? createdByUserUuid,
    int? createdAt,
  }) async {
    await _assertValidGeofeatureLink(link);
    final now = createdAt ?? DateTime.now().millisecondsSinceEpoch;

    await into(documentationFilesToGeofeatures).insert(
      DocumentationFilesToGeofeaturesCompanion.insert(
        uuid: Uuid.v7(),
        geofeatureType: link.type.dbValue,
        documentationFileUuid: documentationFileUuid,
        geofeatureUuid: Value(link.geofeatureUuid),
        createdAt: Value(now),
        updatedAt: Value(now),
        createdByUserUuid: Value(createdByUserUuid),
      ),
    );
  }

  /// Inserts the file row and its optional link atomically. The link carries
  /// the file's author and creation time; a companion that arrives without
  /// timestamps gets them here, so no insert path leaves them empty.
  Future<Uuid> insertDocumentationFile({
    required DocumentationFilesCompanion companion,
    DocumentationGeofeatureLink? parentLink,
  }) async {
    return transaction(() async {
      final uuidValue = companion.uuid.present
          ? companion.uuid.value
          : Uuid.v7();
      final now = DateTime.now().millisecondsSinceEpoch;
      final createdAt = companion.createdAt.present
          ? companion.createdAt.value
          : null;
      final effective = companion.copyWith(
        uuid: Value(uuidValue),
        createdAt: Value(createdAt ?? now),
        updatedAt: companion.updatedAt.present
            ? companion.updatedAt
            : Value(createdAt ?? now),
      );
      await into(documentationFiles).insert(effective);
      if (parentLink != null) {
        await insertDocumentationLink(
          documentationFileUuid: uuidValue,
          link: parentLink,
          createdByUserUuid: companion.createdByUserUuid.present
              ? companion.createdByUserUuid.value
              : null,
          createdAt: createdAt ?? now,
        );
      }
      return uuidValue;
    });
  }

  Future<List<DocumentationFile>> getDocumentationFiles({
    DocumentationGeofeatureLink? parentLink,
  }) async {
    if (parentLink == null) {
      return select(documentationFiles).get();
    }

    await _assertValidGeofeatureLink(parentLink);

    final rows =
        await (select(documentationFilesToGeofeatures)..where(
              (t) =>
                  t.geofeatureType.equals(parentLink.type.dbValue) &
                  t.geofeatureUuid.equalsValue(parentLink.geofeatureUuid),
            ))
            .get();

    final documentUuids = rows
        .map((r) => r.documentationFileUuid)
        .toSet()
        .toList();
    if (documentUuids.isEmpty) return const <DocumentationFile>[];

    return (select(
      documentationFiles,
    )..where((t) => t.uuid.isInValues(documentUuids))).get();
  }

  Future<void> deleteDocumentationFileByUuid(Uuid uuid) async {
    await transaction(() async {
      await (delete(
        documentationFilesToGeofeatures,
      )..where((t) => t.documentationFileUuid.equalsValue(uuid))).go();
      await (delete(
        documentationFilesToCaveTrips,
      )..where((t) => t.documentationFileUuid.equalsValue(uuid))).go();
      await (delete(
        documentationFilesToCaveTripPoints,
      )..where((t) => t.documentationFileUuid.equalsValue(uuid))).go();
      await (delete(
        documentationFiles,
      )..where((t) => t.uuid.equalsValue(uuid))).go();
    });
  }

  Future<void> updateDocumentationFile({
    required Uuid uuid,
    required DocumentationFilesCompanion companion,
  }) async {
    await (update(
      documentationFiles,
    )..where((t) => t.uuid.equalsValue(uuid))).write(companion);
  }

  Future<List<CavePlaceWithDefinition>>
  getCavePlacesWithDefinitionsForRasterMap(
    Uuid caveUuid,
    Uuid rasterMapUuid,
  ) async {
    final query = select(cavePlaces).join([
      leftOuterJoin(
        cavePlaceToRasterMapDefinitions,
        cavePlaceToRasterMapDefinitions.cavePlaceUuid.equalsExp(
              cavePlaces.uuid,
            ) &
            cavePlaceToRasterMapDefinitions.rasterMapUuid.equalsValue(
              rasterMapUuid,
            ),
      ),
    ])..where(cavePlaces.caveUuid.equalsValue(caveUuid));

    return query.map((row) {
      final cavePlace = row.readTable(cavePlaces);
      final definition = row.readTableOrNull(cavePlaceToRasterMapDefinitions);
      return CavePlaceWithDefinition(cavePlace, definition);
    }).get();
  }

  Future<CavePlaceToRasterMapDefinition?> getDefinition(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
  ) async {
    return (select(cavePlaceToRasterMapDefinitions)..where(
          (d) =>
              d.cavePlaceUuid.equalsValue(cavePlaceUuid) &
              d.rasterMapUuid.equalsValue(rasterMapUuid),
        ))
        .getSingleOrNull();
  }

  Future<void> populateTestData() async {
    await TestDataHelper.populateTestData(this);
  }

  Future<void> populateTestDataIfEmpty() async {
    final existing = await select(caves).get();
    if (existing.isEmpty) {
      await TestDataHelper.populateTestData(this);
    }
  }
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    final filePath = File(p.join(dbFolder.path, databaseFileName));
    return NativeDatabase.createInBackground(filePath, enableMigrations: true);
  });
}
