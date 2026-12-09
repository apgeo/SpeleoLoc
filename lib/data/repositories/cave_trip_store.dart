import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';

/// Row-level reads and writes on `cave_trips`, `cave_trip_points` and the
/// two tables linking documents to them.
///
/// Nothing here writes the change log: callers that change rows on the
/// user's behalf log the change themselves (`CaveTripService`,
/// `CaveTripRepository`), and the server-driven appliers must not log at
/// all. Screens go through `ICaveTripRepository`, never through this class.
class CaveTripStore {
  const CaveTripStore(this._db);

  final AppDatabase _db;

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
    await _db
        .into(_db.caveTrips)
        .insert(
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
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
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
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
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
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        participants: Value(participants),
        description: Value(description),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  Future<CaveTrip?> getActiveTrip() async {
    return (_db.select(_db.caveTrips)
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
    await _db
        .into(_db.caveTripPoints)
        .insert(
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
    return (_db.select(_db.caveTripPoints)
          ..where((t) => t.caveTripUuid.equalsValue(tripUuid))
          ..orderBy([(t) => OrderingTerm.asc(t.scannedAt)]))
        .get();
  }

  Future<CaveTripPoint?> getTripPoint(Uuid pointUuid) async {
    return (_db.select(
      _db.caveTripPoints,
    )..where((t) => t.uuid.equalsValue(pointUuid))).getSingleOrNull();
  }

  Future<void> updateTripPointScannedAt(
    Uuid pointUuid,
    int scannedAt, {
    required Uuid authorUuid,
  }) async {
    await (_db.update(
      _db.caveTripPoints,
    )..where((t) => t.uuid.equalsValue(pointUuid))).write(
      CaveTripPointsCompanion(
        scannedAt: Value(scannedAt),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        lastModifiedByUserUuid: Value(authorUuid),
      ),
    );
  }

  Future<void> deleteTripPoint(Uuid pointUuid) async {
    await (_db.delete(
      _db.caveTripPoints,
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
        await (_db.select(_db.documentationFilesToCaveTripPoints)..where(
              (t) =>
                  t.documentationFileUuid.equalsValue(docUuid) &
                  t.caveTripPointUuid.equalsValue(pointUuid),
            ))
            .getSingleOrNull();
    if (existing != null) return existing.uuid;
    final uuid = Uuid.v7();
    await _db
        .into(_db.documentationFilesToCaveTripPoints)
        .insert(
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
    return (_db.select(
      _db.documentationFilesToCaveTripPoints,
    )..where((t) => t.caveTripPointUuid.equalsValue(pointUuid))).get();
  }

  /// The documents bound to each track point of [tripUuid], keyed by point,
  /// in the order they were attached. One query for the whole trip, so the
  /// trip screen does not ask once per row.
  Future<Map<Uuid, List<DocumentationFile>>> getTripPointDocuments(
    Uuid tripUuid,
  ) async {
    final links = _db.documentationFilesToCaveTripPoints;
    final documentationFiles = _db.documentationFiles;
    final caveTripPoints = _db.caveTripPoints;
    final rows =
        await (_db.select(links).join([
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
    await (_db.delete(
      _db.documentationFilesToCaveTripPoints,
    )..where((t) => t.caveTripPointUuid.equalsValue(pointUuid))).go();
  }

  Future<List<CaveTrip>> getCaveTrips(Uuid caveUuid) async {
    return (_db.select(_db.caveTrips)
          ..where((t) => t.caveUuid.equalsValue(caveUuid))
          ..orderBy([(t) => OrderingTerm.desc(t.tripStartedAt)]))
        .get();
  }

  Future<List<String>> getCaveTripTitles(Uuid caveUuid) async {
    final trips = await (_db.select(
      _db.caveTrips,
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
        await (_db.select(_db.documentationFilesToCaveTrips)
              ..where(
                (t) =>
                    t.documentationFileUuid.equalsValue(docUuid) &
                    t.caveTripUuid.equalsValue(tripUuid),
              )
              ..limit(1))
            .getSingleOrNull();
    if (existing != null) return null;
    final uuid = Uuid.v7();
    await _db
        .into(_db.documentationFilesToCaveTrips)
        .insert(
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

  /// Removes the trip with its points and every document link to either,
  /// without logging any of it.
  Future<void> deleteCaveTrip(Uuid tripUuid) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.documentationFilesToCaveTrips,
      )..where((t) => t.caveTripUuid.equalsValue(tripUuid))).go();
      // Point links reference the points, so they go first.
      await _db.customStatement(
        'DELETE FROM documentation_files_to_cave_trip_points '
        'WHERE cave_trip_point_uuid IN '
        '(SELECT uuid FROM cave_trip_points WHERE cave_trip_uuid = ?)',
        [tripUuid.bytes],
      );
      await (_db.delete(
        _db.caveTripPoints,
      )..where((t) => t.caveTripUuid.equalsValue(tripUuid))).go();
      await (_db.delete(
        _db.caveTrips,
      )..where((t) => t.uuid.equalsValue(tripUuid))).go();
    });
  }

  /// Reactivates a previously ended trip: clears `tripEndedAt`, resets
  /// `tripStartedAt` to now, and records the author.
  Future<void> restartCaveTrip(
    Uuid tripUuid, {
    required Uuid authorUuid,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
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
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(title: Value(newTitle), updatedAt: Value(now)),
    );
  }

  /// Writes a log rendered from the trip's own points. Such a log matches
  /// them by definition, so any out-of-date mark goes in the same write.
  Future<void> writeRenderedTripLog(Uuid tripUuid, String log) async {
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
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
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        logStaleSince: Value(at),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }

  Future<void> updateTripLog(Uuid tripUuid, String log) async {
    await (_db.update(
      _db.caveTrips,
    )..where((t) => t.uuid.equalsValue(tripUuid))).write(
      CaveTripsCompanion(
        log: Value(log),
        updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
      ),
    );
  }
}
