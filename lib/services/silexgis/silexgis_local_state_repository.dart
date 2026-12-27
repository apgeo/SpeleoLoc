import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/protection_marks_coverage.dart';
import 'package:speleoloc/services/silexgis/model/sync_download_page.dart';
import 'package:speleoloc/services/silexgis/model/sync_feature_row.dart';
import 'package:speleoloc/services/silexgis/model/sync_stream.dart';
import 'package:speleoloc/utils/clock.dart';

/// Where this device is in its conversation with one installation's sync set.
class SilexgisSetState {
  const SilexgisSetState({this.cursor, this.setRevision, this.lastSyncedAt});

  /// The resume position the last page returned, opaque and stored verbatim.
  /// Null means the next read starts the set from the beginning, which is
  /// always correct.
  final String? cursor;

  /// The `setRevision` the last page carried. When the server's has moved, the
  /// selection or its settings were edited and every cursor issued before that
  /// is retired.
  final int? setRevision;

  final DateTime? lastSyncedAt;

  static const SilexgisSetState fresh = SilexgisSetState();
}

/// The device's local-only record of its conversations with SilexGIS
/// installations: the download cursor per sync set with the rows read before
/// it that are still waiting for their container, one cursor per further
/// stream of that set, the server revision of every row it has seen, and the
/// uploads sent and not yet answered.
///
/// **None of this ever leaves the device except back to the server that issued
/// it.** It is not a column on any synced row, it is not in the change log, it
/// is not in a device-to-device archive. A cursor that travelled to a second
/// device would have that device ask for everything after a position it never
/// read: the server answers "nothing after this" and the rows in between are
/// never downloaded — silently, with nothing to retry. A base revision that
/// travelled would lose that device every upload to a conflict it cannot
/// explain.
///
/// The identifier is the same on both sides. The device mints it and the
/// server adopts it verbatim; for a row the device first meets by download it
/// adopts the server's the same way. There is no mapping table here and there
/// must never be one.
class SilexgisLocalStateRepository {
  SilexgisLocalStateRepository(this._db, {Clock clock = const SystemClock()})
    : _clock = clock;

  final AppDatabase _db;
  final Clock _clock;

  // ------------------------------------------------------------- set position

  Future<SilexgisSetState> readSetState(
    String profileUuid,
    String setId,
  ) async {
    final row =
        await (_db.select(_db.silexgisSyncState)..where(
              (t) => t.profileUuid.equals(profileUuid) & t.setId.equals(setId),
            ))
            .getSingleOrNull();
    if (row == null) return SilexgisSetState.fresh;
    return SilexgisSetState(
      cursor: row.cursor,
      setRevision: row.setRevision,
      lastSyncedAt: row.lastSyncedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row.lastSyncedAt!, isUtc: true),
    );
  }

  /// When this device last stored a page from any club server, or null when
  /// it never read one.
  Future<DateTime?> latestSetSyncAt() async {
    final latest = _db.silexgisSyncState.lastSyncedAt.max();
    final row = await (_db.selectOnly(
      _db.silexgisSyncState,
    )..addColumns([latest])).getSingle();
    final ms = row.read(latest);
    return ms == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  /// Records the position a page handed back. Called once per page, so a lost
  /// connection costs the page in flight rather than the whole sync.
  ///
  /// A null [cursor] keeps the stored one: the server names no position only
  /// when there was nothing at or after the one asked from, so the device is
  /// still exactly there. Storing the null would make the next run a full read.
  Future<void> writeSetState(
    String profileUuid,
    String setId, {
    required String? cursor,
    required int setRevision,
  }) async {
    await _db
        .into(_db.silexgisSyncState)
        .insertOnConflictUpdate(
          SilexgisSyncStateCompanion.insert(
            profileUuid: profileUuid,
            setId: setId,
            cursor: _keptUnlessNamed(cursor),
            setRevision: Value(setRevision),
            lastSyncedAt: Value(_clock.nowMs()),
          ),
        );
  }

  /// Throws the resume position away, keeping everything else.
  ///
  /// The answer to `sync.cursor_invalid` and `sync.cursor_stale` alike: two
  /// different statuses and codes for one decision on the device. A full read
  /// is always correct, and is also how a device picks up a row that became
  /// readable — being granted the right to place a cave writes nothing to that
  /// cave's row, so no incremental read will ever carry it.
  ///
  /// The rows waiting for their container go with it: a read from the
  /// beginning carries every live row of the set again, and a row that has
  /// left the set since must not be placed from an old copy.
  Future<void> dropCursor(String profileUuid, String setId) async {
    await _db.transaction(() async {
      await (_db.update(_db.silexgisSyncState)..where(
            (t) => t.profileUuid.equals(profileUuid) & t.setId.equals(setId),
          ))
          .write(const SilexgisSyncStateCompanion(cursor: Value(null)));
      await _deleteDeferredRows(profileUuid, setId);
    });
  }

  // ------------------------------------------------------------ deferred rows

  /// The rows of [setId] read before the stored cursor whose container had
  /// not arrived yet, in the order they were read.
  Future<List<SyncFeatureRow>> readDeferredRows(
    String profileUuid,
    String setId,
  ) async {
    final rows =
        await (_db.select(_db.silexgisDeferredRow)
              ..where(
                (t) =>
                    t.profileUuid.equals(profileUuid) &
                    t.setId.equals(setId) &
                    t.rowId.like('$_removalKey%').not(),
              )
              ..orderBy(<OrderClauseGenerator<SilexgisDeferredRow>>[
                (t) => OrderingTerm.asc(t.position),
              ]))
            .get();
    return <SyncFeatureRow>[
      for (final row in rows)
        SyncFeatureRow.fromJson(
          Map<String, Object?>.from(jsonDecode(row.rowJson) as Map),
        ),
    ];
  }

  /// The tombstones of [setId] read before the stored cursor that were still
  /// waiting for their container's own tombstone, or for the end of the read,
  /// in the order they were read. The cursor is already past them, so a
  /// resumed read never hands them over again.
  Future<List<SyncTombstone>> readDeferredRemovals(
    String profileUuid,
    String setId,
  ) async {
    final rows =
        await (_db.select(_db.silexgisDeferredRow)
              ..where(
                (t) =>
                    t.profileUuid.equals(profileUuid) &
                    t.setId.equals(setId) &
                    t.rowId.like('$_removalKey%'),
              )
              ..orderBy(<OrderClauseGenerator<SilexgisDeferredRow>>[
                (t) => OrderingTerm.asc(t.position),
              ]))
            .get();
    return <SyncTombstone>[
      for (final row in rows)
        SyncTombstone.fromJson(
          Map<String, Object?>.from(jsonDecode(row.rowJson) as Map),
        ),
    ];
  }

  /// Replaces what [setId] has waiting with [rows], the rows waiting for their
  /// container, and [removals], the tombstones waiting for theirs. Called in
  /// the transaction that stores the page and its cursor, so the two always
  /// describe the same position.
  Future<void> writeDeferredRows(
    String profileUuid,
    String setId,
    List<SyncFeatureRow> rows, {
    List<SyncTombstone> removals = const <SyncTombstone>[],
  }) async {
    await _deleteDeferredRows(profileUuid, setId);
    if (rows.isEmpty && removals.isEmpty) return;
    await _db.batch((batch) {
      void insert(String rowId, int position, Map<String, Object?> json) =>
          batch.insert(
            _db.silexgisDeferredRow,
            SilexgisDeferredRowCompanion.insert(
              profileUuid: profileUuid,
              setId: setId,
              rowId: rowId,
              position: position,
              rowJson: jsonEncode(json),
            ),
            mode: InsertMode.insertOrReplace,
          );
      for (var i = 0; i < rows.length; i++) {
        insert(rows[i].id, i, rows[i].toJson());
      }
      // Keyed apart from the rows: a row can wait for its container while its
      // own tombstone waits for the container's, and neither may replace the
      // other.
      for (var i = 0; i < removals.length; i++) {
        insert('$_removalKey${removals[i].id}', i, removals[i].toJson());
      }
    });
  }

  /// Marks a waiting tombstone among the waiting rows. A row's identifier is a
  /// UUID and never starts with it.
  static const _removalKey = 'removed:';

  Future<void> _deleteDeferredRows(String profileUuid, String setId) =>
      (_db.delete(_db.silexgisDeferredRow)..where(
            (t) => t.profileUuid.equals(profileUuid) & t.setId.equals(setId),
          ))
          .go();

  // ---------------------------------------------------------- stream positions

  /// Where [stream] of [setId] resumes, or null to read it from the beginning.
  Future<SilexgisSetState> readStreamCursor(
    String profileUuid,
    String setId,
    SyncStream stream,
  ) async {
    final row = await (_db.select(
      _db.silexgisStreamCursor,
    )..where(_streamKey(profileUuid, setId, stream))).getSingleOrNull();
    if (row == null) return SilexgisSetState.fresh;
    return SilexgisSetState(
      cursor: row.cursor,
      setRevision: row.setRevision,
      lastSyncedAt: row.lastSyncedAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row.lastSyncedAt!, isUtc: true),
    );
  }

  /// Records the position a page of [stream] handed back. Called with the
  /// page's own writes, so the two land together or not at all. A null
  /// [cursor] keeps the stored one, as [writeSetState] explains.
  Future<void> writeStreamCursor(
    String profileUuid,
    String setId,
    SyncStream stream, {
    required String? cursor,
    required int setRevision,
  }) async {
    await _db
        .into(_db.silexgisStreamCursor)
        .insertOnConflictUpdate(
          SilexgisStreamCursorCompanion.insert(
            profileUuid: profileUuid,
            setId: setId,
            stream: stream.routeName,
            cursor: _keptUnlessNamed(cursor),
            setRevision: Value(setRevision),
            lastSyncedAt: Value(_clock.nowMs()),
          ),
        );
  }

  /// Throws away [stream]'s position and no other: each stream's cursor is
  /// refused by every other stream, so one refusal says nothing about the
  /// rest.
  Future<void> dropStreamCursor(
    String profileUuid,
    String setId,
    SyncStream stream,
  ) async {
    await (_db.update(_db.silexgisStreamCursor)
          ..where(_streamKey(profileUuid, setId, stream)))
        .write(const SilexgisStreamCursorCompanion(cursor: Value(null)));
  }

  /// Records that a read of [stream] from the beginning has started. The
  /// position is stored page by page, so a read cut short resumes from the
  /// middle next time, and without this mark nothing would say that the
  /// models it never reached were not listed rather than gone.
  ///
  /// Kept as a row of its own in the position table, under a key no stream's
  /// route name can be, so it goes wherever the installation's positions go.
  Future<void> markReadFromBeginning(
    String profileUuid,
    String setId,
    SyncStream stream,
  ) => _setMark(profileUuid, setId, _fromBeginningKey(stream));

  /// Whether a read of [stream] from the beginning started and did not
  /// finish.
  Future<bool> readFromBeginningPending(
    String profileUuid,
    String setId,
    SyncStream stream,
  ) => _hasMark(profileUuid, setId, _fromBeginningKey(stream));

  /// The read from the beginning of [stream] finished.
  Future<void> clearReadFromBeginning(
    String profileUuid,
    String setId,
    SyncStream stream,
  ) async {
    await (_db.delete(_db.silexgisStreamCursor)..where(
          (t) =>
              t.profileUuid.equals(profileUuid) &
              t.setId.equals(setId) &
              t.stream.equals(_fromBeginningKey(stream)),
        ))
        .go();
  }

  /// Records that the survey models of [setId] were read whole from a server
  /// that says how they are placed. Kept as [markReadFromBeginning] keeps its
  /// mark, and only once that read has finished: one cut short is owed again.
  Future<void> markModelPlacementsRead(String profileUuid, String setId) =>
      _setMark(profileUuid, setId, _placementsReadKey);

  /// Whether the survey models of [setId] were read whole since the server
  /// has said how they are placed. Until then the stored position is past
  /// models that may carry a placement by now.
  Future<bool> modelPlacementsRead(String profileUuid, String setId) =>
      _hasMark(profileUuid, setId, _placementsReadKey);

  Future<void> _setMark(String profileUuid, String setId, String key) async {
    await _db
        .into(_db.silexgisStreamCursor)
        .insertOnConflictUpdate(
          SilexgisStreamCursorCompanion.insert(
            profileUuid: profileUuid,
            setId: setId,
            stream: key,
            lastSyncedAt: Value(_clock.nowMs()),
          ),
        );
  }

  Future<bool> _hasMark(String profileUuid, String setId, String key) async =>
      await (_db.select(_db.silexgisStreamCursor)..where(
            (t) =>
                t.profileUuid.equals(profileUuid) &
                t.setId.equals(setId) &
                t.stream.equals(key),
          ))
          .getSingleOrNull() !=
      null;

  /// A route name is lower-case letters and hyphens, so it never holds `+`.
  static String _fromBeginningKey(SyncStream stream) =>
      '${stream.routeName}+from-start';

  static final String _placementsReadKey =
      '${SyncStream.surveyModels.routeName}+placements-read';

  /// Left out of the write when the page named no position, so an existing
  /// row keeps its cursor and a new one starts with none.
  static Value<String?> _keptUnlessNamed(String? cursor) =>
      cursor == null ? const Value<String?>.absent() : Value<String?>(cursor);

  Expression<bool> Function(SilexgisStreamCursor) _streamKey(
    String profileUuid,
    String setId,
    SyncStream stream,
  ) =>
      (t) =>
          t.profileUuid.equals(profileUuid) &
          t.setId.equals(setId) &
          t.stream.equals(stream.routeName);

  /// Forgets one installation entirely — every position, every revision, every
  /// row held for review, its people directory with this device's links, and
  /// its photo and document catalogue, the file bytes staged for it, the
  /// document links it holds and what it knows of trip recordings, raster
  /// maps and survey models. Files fetched from it stay, and so do recordings
  /// and maps read from it: they are the caver's now, and the register of what
  /// each one is a copy of is not about any one installation.
  /// So do its protection marks: the caves they are about stay here, no less
  /// guarded for the phone having signed out.
  /// Signing a profile out, or deleting it, leaves no trace to be sent back to
  /// a server that no longer knows this device. Whether those marks are all
  /// there is lost with it, so call [noteMissingMarks] first.
  Future<void> forgetProfile(String profileUuid) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.silexgisSyncState,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisStreamCursor,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisDeferredRow,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisUploadAttempt,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisRowRevision,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisHeldRow,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisPerson,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisPersonLink,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisDocumentLink,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisDocument,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisStagedUpload,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisServerLink,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisTripEntry,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisRasterEntry,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
      await (_db.delete(
        _db.silexgisSurveyModel,
      )..where((t) => t.profileUuid.equals(profileUuid))).go();
    });
  }

  /// Keeps in mind, past [forgetProfile], that caves of [profileUuid] are here
  /// without their protection marks. The profile must still be listed.
  Future<void> noteMissingMarks(String profileUuid) =>
      ProtectionMarksCoverage(_db).beforeForgetting(profileUuid);

  // ------------------------------------------------------ unanswered uploads

  /// Keeps [attempt], an upload about to go to [setId] under [batchId], until
  /// its answer is stored. Written before the batch is sent, so an answer lost
  /// on the way back finds it here on the next run.
  Future<void> writeUploadAttempt(
    String profileUuid,
    String setId, {
    required String batchId,
    required Map<String, Object?> attempt,
  }) async {
    await _db
        .into(_db.silexgisUploadAttempt)
        .insertOnConflictUpdate(
          SilexgisUploadAttemptCompanion.insert(
            profileUuid: profileUuid,
            setId: setId,
            batchId: batchId,
            attemptJson: jsonEncode(attempt),
            createdAt: _clock.nowMs(),
          ),
        );
  }

  /// The uploads to [setId] still waiting for their answer, oldest first.
  Future<List<Map<String, Object?>>> readUploadAttempts(
    String profileUuid,
    String setId,
  ) async {
    final rows =
        await (_db.select(_db.silexgisUploadAttempt)
              ..where(
                (t) =>
                    t.profileUuid.equals(profileUuid) & t.setId.equals(setId),
              )
              ..orderBy(<OrderClauseGenerator<SilexgisUploadAttempt>>[
                (t) => OrderingTerm.asc(t.createdAt),
              ]))
            .get();
    return <Map<String, Object?>>[
      for (final row in rows)
        Map<String, Object?>.from(jsonDecode(row.attemptJson) as Map),
    ];
  }

  /// Every set this profile has an upload waiting for its answer to, which
  /// includes one the caver has since stopped syncing.
  Future<List<String>> readUploadAttemptSets(String profileUuid) async {
    final query = _db.selectOnly(_db.silexgisUploadAttempt, distinct: true)
      ..addColumns(<Expression<Object>>[_db.silexgisUploadAttempt.setId])
      ..where(_db.silexgisUploadAttempt.profileUuid.equals(profileUuid));
    return <String>[
      for (final row in await query.get())
        row.read(_db.silexgisUploadAttempt.setId)!,
    ];
  }

  /// Forgets the upload sent under [batchId]: its answer is stored, or the
  /// server refused it whole and it can never be applied.
  Future<void> dropUploadAttempt(String profileUuid, String batchId) async {
    await (_db.delete(_db.silexgisUploadAttempt)..where(
          (t) => t.profileUuid.equals(profileUuid) & t.batchId.equals(batchId),
        ))
        .go();
  }

  // ---------------------------------------------------------- row revisions

  /// The revision to send as this row's `baseRevision`, or null when the row
  /// is new to this installation.
  Future<String?> readRevision(String profileUuid, Uuid entityUuid) async {
    final row =
        await (_db.select(_db.silexgisRowRevision)..where(
              (t) =>
                  t.profileUuid.equals(profileUuid) &
                  t.entityUuid.equalsValue(entityUuid),
            ))
            .getSingleOrNull();
    return row?.revision;
  }

  /// Every stored revision for one installation, by row identifier. Read once
  /// per sync run rather than per row: a batch of forty edits would otherwise
  /// be forty queries.
  Future<Map<Uuid, StoredRevision>> readRevisions(String profileUuid) async {
    final rows = await (_db.select(
      _db.silexgisRowRevision,
    )..where((t) => t.profileUuid.equals(profileUuid))).get();
    return <Uuid, StoredRevision>{
      for (final row in rows)
        row.entityUuid: StoredRevision(
          revision: row.revision,
          entityTable: row.entityTable,
          wireKind: row.wireKind,
          localUpdatedAt: row.localUpdatedAt,
          recordedAt: row.updatedAt,
        ),
    };
  }

  Future<void> writeRevision(
    String profileUuid,
    Uuid entityUuid, {
    required String entityTable,
    required String revision,
    String? wireKind,
    int? localUpdatedAt,
  }) => writeRevisions(profileUuid, <SilexgisRevisionEntry>[
    SilexgisRevisionEntry(
      entityUuid: entityUuid,
      entityTable: entityTable,
      revision: revision,
      wireKind: wireKind,
      localUpdatedAt: localUpdatedAt,
    ),
  ]);

  /// Stores a page's or a batch's worth of revisions in one transaction.
  Future<void> writeRevisions(
    String profileUuid,
    Iterable<SilexgisRevisionEntry> entries,
  ) async {
    if (entries.isEmpty) return;
    final now = _clock.nowMs();
    await _db.batch((batch) {
      for (final entry in entries) {
        batch.insert(
          _db.silexgisRowRevision,
          SilexgisRowRevisionCompanion.insert(
            profileUuid: profileUuid,
            entityUuid: entry.entityUuid,
            entityTable: entry.entityTable,
            wireKind: Value(entry.wireKind),
            revision: entry.revision,
            localUpdatedAt: Value(entry.localUpdatedAt),
            updatedAt: Value(now),
          ),
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  /// Forgets a row's revision on this installation — after a tombstone was
  /// applied, or after an upload removed it. The next time the identifier is
  /// seen it is new there again, which is what a create-by-id needs.
  Future<void> forgetRevisions(
    String profileUuid,
    Iterable<Uuid> entityUuids,
  ) async {
    if (entityUuids.isEmpty) return;
    await (_db.delete(_db.silexgisRowRevision)..where(
          (t) =>
              t.profileUuid.equals(profileUuid) &
              t.entityUuid.isIn(entityUuids.map((u) => u.bytes)),
        ))
        .go();
  }
}

/// A revision as it is stored: the server's stamp, the local row's own stamp at
/// the moment the two sides last agreed, and when this device wrote the entry.
class StoredRevision {
  const StoredRevision({
    required this.revision,
    required this.entityTable,
    required this.recordedAt,
    this.wireKind,
    this.localUpdatedAt,
  });

  final String revision;
  final String entityTable;

  /// When this device wrote the entry, by this device's clock. What decides
  /// whether a row is due to be sent again is [localUpdatedAt], because
  /// comparing a row's stamp against a clock reading leaves a window at both
  /// ends. Compared only with other readings of the same clock: whether the
  /// installation was heard from about the row after something else here was
  /// recorded.
  final int? recordedAt;

  /// The local row's `updated_at` when the two sides last agreed about it. A
  /// row whose stamp no longer equals this one has been edited here since.
  final int? localUpdatedAt;

  /// The `kind` this row travels as, kept because a local delete is physical:
  /// once the row is gone the device can no longer tell whether it was an
  /// entrance or a place, and the tombstone still names one. Null for a
  /// revision stored before this was recorded.
  ///
  /// For a raster map it is the map's kind as the installation spelled it,
  /// kept only when this build cannot name that kind and stores it as
  /// `other`; null otherwise.
  final String? wireKind;

  /// Whether a local row carrying [updatedAt] still says what the two sides
  /// last agreed it said.
  ///
  /// An exact comparison, and that is the point: comparing a row's stamp to
  /// *when* this entry was written leaves a window at each end — an edit made
  /// in the same millisecond as an upload is missed, and a server whose clock
  /// runs ahead makes a freshly downloaded row look edited for ever.
  ///
  /// A row with no stamp agrees with an entry recorded while it had none.
  /// Every edit made here stamps the row, so a stamp still absent is a row
  /// nobody here has changed since; taken for an edit instead, it would go up
  /// on every run and never take the server's version again.
  bool agreesWith(int? updatedAt) => updatedAt == localUpdatedAt;
}

/// One row's revision on one installation.
class SilexgisRevisionEntry {
  const SilexgisRevisionEntry({
    required this.entityUuid,
    required this.entityTable,
    required this.revision,
    this.wireKind,
    this.localUpdatedAt,
  });

  final Uuid entityUuid;

  /// The local table holding the row. Not part of its identity — that is the
  /// uuid, which both sides share — but it tells the upload builder where to
  /// look and lets a table's revisions be cleared together.
  final String entityTable;

  /// The server's `updatedAt`, stored exactly as it was sent.
  final String revision;

  /// The wire `kind` — see [StoredRevision.wireKind].
  final String? wireKind;

  /// The local row's own stamp as exchanged — see
  /// [StoredRevision.localUpdatedAt].
  final int? localUpdatedAt;
}
