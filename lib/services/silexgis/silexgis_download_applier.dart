import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/sqlite_failure.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/protected_caves/location_protection_repository.dart';
import 'package:speleoloc/services/protected_caves/protection_marks_coverage.dart';
import 'package:speleoloc/services/raster_map_picture_files.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_download_page.dart';
import 'package:speleoloc/services/silexgis/model/sync_feature_row.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_mapper.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_tombstone_guard.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Why a downloaded row was not written.
enum SilexgisSkipReason {
  /// Its `kind` or `featureTypeCode` is one this build does not model. Stored
  /// nowhere and left alone, which is safe only because this client never
  /// derives a deletion from what the server holds.
  unmodelledKind,

  /// Its container never arrived and is not here. The caller may read the row
  /// but not the cave above it, and a place with no cave is not a shape this
  /// application has.
  unresolvedParent,

  /// A local row of a different identity already holds the unique key this one
  /// wants — two devices that named the same chamber before they ever met. The
  /// local row is kept.
  uniqueCollision,

  /// The local row has an edit that has not reached the server yet, so the
  /// downloaded version is not written over it. The edit goes up on the next
  /// write and is answered — with a conflict and the server's own row when the
  /// two have genuinely diverged, which is a question for the caver rather
  /// than something to settle by overwriting.
  ///
  /// A row held for a reviewer is one of these too, so the caver keeps seeing
  /// their own version while it waits; and so is a row removed here whose
  /// removal the server has not settled, which the download does not put
  /// back, and a row removed on the server while it held work the server
  /// never had, which the download does not take away.
  unsentLocalEdit,
}

/// What one page did.
class SilexgisApplyReport {
  const SilexgisApplyReport({
    this.inserted = 0,
    this.updated = 0,
    this.deleted = 0,
    this.deferred = 0,
    this.skipped = const <SilexgisSkipReason, int>{},
  });

  final int inserted;
  final int updated;

  /// Tombstones applied. A tombstone for an identifier this device does not
  /// hold is a no-op and is not counted.
  final int deleted;

  /// Rows held back because their container has not arrived yet — the order is
  /// the change order and has nothing to do with containment, so a child can
  /// arrive a whole page before its parent.
  final int deferred;

  final Map<SilexgisSkipReason, int> skipped;

  int get skippedTotal => skipped.values.fold(0, (a, b) => a + b);

  SilexgisApplyReport plus(SilexgisApplyReport other) => SilexgisApplyReport(
    inserted: inserted + other.inserted,
    updated: updated + other.updated,
    deleted: deleted + other.deleted,
    deferred: other.deferred,
    skipped: <SilexgisSkipReason, int>{
      for (final reason in SilexgisSkipReason.values)
        if ((skipped[reason] ?? 0) + (other.skipped[reason] ?? 0) > 0)
          reason: (skipped[reason] ?? 0) + (other.skipped[reason] ?? 0),
    },
  );
}

/// Writes downloaded rows into the local database.
///
/// **The whole of it runs with change logging suspended.** Applying downloaded
/// rows is an import, not a user edit: logged, every one of them would look
/// like local work, the FTP upload gate would see it, and the same rows would
/// travel back out in the next archive — ping-pong between devices with no
/// user action anywhere in the loop.
///
/// One instance per sync run. It holds the rows whose container has not
/// arrived yet, because a page can carry a child a whole page before its
/// parent and the two are only related by containment, never by order. They
/// are stored with each page's cursor, which is already past them, so a read
/// cut short between the two pages still places the child when its parent
/// comes on a later run.
class SilexgisDownloadApplier {
  SilexgisDownloadApplier({
    required AppDatabase db,
    required ChangeLogger logger,
    required SilexgisLocalStateRepository localState,
    required SilexgisHeldRowRepository heldRows,
    required ICaveRepository caves,
    required ICavePlaceRepository places,
    required String profileUuid,
    SilexgisFeatureMapper mapper = const SilexgisFeatureMapper(),
  }) : _db = db,
       _logger = logger,
       _localState = localState,
       _heldRows = heldRows,
       _caves = caves,
       _places = places,
       _profileUuid = profileUuid,
       _mapper = mapper;

  final AppDatabase _db;
  final ChangeLogger _logger;
  final SilexgisLocalStateRepository _localState;
  final SilexgisHeldRowRepository _heldRows;
  final ICaveRepository _caves;
  final ICavePlaceRepository _places;
  final String _profileUuid;
  final SilexgisFeatureMapper _mapper;
  late final _protection = LocationProtectionRepository(_db);
  late final _coverage = ProtectionMarksCoverage(_db);
  final _log = AppLogger.of('SilexgisDownloadApplier');

  /// Rows whose container is neither local nor yet downloaded, carried to the
  /// next page. A row still here when the run ends is one whose cave this
  /// account may not read.
  final List<MappedFeature> _pending = <MappedFeature>[];

  /// The set whose stored rows [_pending] has taken up, so they are read back
  /// once per run rather than once per page.
  String? _deferredOf;

  int get pendingCount => _pending.length;

  /// What the two sides last agreed each local row said, read once per page.
  Map<Uuid, StoredRevision> _agreed = const <Uuid, StoredRevision>{};

  /// Rows held for a reviewer, read once per page with [_agreed].
  Set<Uuid> _held = const <Uuid>{};

  /// This installation's key among the protection marks, read with [_agreed].
  String _serverKey = '';

  /// Rows this installation removed, whether kept here or gone, read with
  /// [_agreed]. One it serves live again was put back there.
  Map<Uuid, SilexgisHeldItem> _goneThere = const <Uuid, SilexgisHeldItem>{};

  /// Tombstones of rows inside a container that holds the caver's unsent
  /// work, waiting for the container's own tombstone or for the end of the
  /// read; see [_applyTombstones]. Stored with each page's cursor, which is
  /// already past them, like [_pending]: a resumed read never hands them over
  /// again, and a row whose tombstone was let go would stay here for good.
  final List<SyncTombstone> _waitingRemovals = <SyncTombstone>[];

  /// Applies one page and stores the position it hands back, in one
  /// transaction: a page that is written but whose cursor is lost would be
  /// re-read, and one whose cursor is stored without the rows would not.
  Future<SilexgisApplyReport> applyPage(
    SyncDownloadPage page, {
    required String setId,
  }) async {
    late SilexgisApplyReport report;
    await _suspendedTransaction(() async {
      await _restoreDeferred(setId);
      // A row waiting since an earlier page is not placed once it has gone:
      // its tombstone here is the later change.
      final gone = <String>{
        for (final tombstone in page.tombstones) tombstone.id,
      };
      _pending.removeWhere((mapped) => gone.contains(mapped.row.id));
      report = await _applyRows(page.features, settles: !page.hasMore);
      final tombstones = await _applyTombstones(
        page.tombstones,
        settles: !page.hasMore,
      );
      report = SilexgisApplyReport(
        inserted: report.inserted,
        updated: report.updated,
        deleted: tombstones.deleted,
        deferred: _pending.length,
        skipped: report
            .plus(
              SilexgisApplyReport(
                skipped: <SilexgisSkipReason, int>{
                  if (tombstones.kept > 0)
                    SilexgisSkipReason.unsentLocalEdit: tombstones.kept,
                },
              ),
            )
            .skipped,
      );
      await _localState.writeSetState(
        _profileUuid,
        setId,
        cursor: page.nextCursor,
        setRevision: page.setRevision,
      );
      // A read that has reached its end keeps nothing back: a row still
      // waiting then sits inside a cave this account may not read, and is
      // reported rather than carried into the next run; a tombstone has been
      // applied or kept by then.
      await _localState.writeDeferredRows(
        _profileUuid,
        setId,
        page.hasMore
            ? <SyncFeatureRow>[for (final mapped in _pending) mapped.row]
            : const <SyncFeatureRow>[],
        removals: page.hasMore
            ? List<SyncTombstone>.of(_waitingRemovals)
            : const <SyncTombstone>[],
      );
      if (!page.hasMore) await _coverage.readToEnd(_profileUuid);
    });
    return report;
  }

  /// Lets go of the rows waiting for their container once the position they
  /// were stored with has been dropped: the read from the beginning that
  /// follows carries every live row of the set again.
  void discardDeferred() {
    _pending.clear();
    _waitingRemovals.clear();
    _deferredOf = null;
  }

  /// Takes up what an earlier read of [setId], cut short, was still waiting to
  /// place or remove, before this run's first page is applied.
  Future<void> _restoreDeferred(String setId) async {
    if (_deferredOf == setId) return;
    _deferredOf = setId;
    _pending.clear();
    for (final row in await _localState.readDeferredRows(_profileUuid, setId)) {
      final mapped = _mapper.read(row);
      if (mapped is! UnmappedFeature) _pending.add(mapped);
    }
    _waitingRemovals
      ..clear()
      ..addAll(await _localState.readDeferredRemovals(_profileUuid, setId));
  }

  /// Writes rows that did not come on a page — the server's own version of a
  /// row, handed back with a reviewer's decision — exactly as a page's rows
  /// are written, and leaves the stream's position alone.
  Future<SilexgisApplyReport> applyRows(List<SyncFeatureRow> rows) async {
    late SilexgisApplyReport report;
    await _suspendedTransaction(() async {
      report = await _applyRows(rows, settles: true);
    });
    return report;
  }

  Future<void> _suspendedTransaction(Future<void> Function() body) =>
      _logger.runSuspended(() => _transaction(body));

  // A cave the page removes lets go of its maps' pictures, which have to
  // stay until the page has committed.
  Future<void> _transaction(Future<void> Function() body) async {
    await RasterMapPictureFiles.deferringRemovals(
      () => _db.transaction(() async {
        // A child may be written before its parent within one pass; the
        // deferred check lets that happen and still fails a genuinely broken
        // edge at commit.
        await _db.customStatement('PRAGMA defer_foreign_keys = ON');
        _agreed = await _localState.readRevisions(_profileUuid);
        final held = await _heldRows.readSection(
          _profileUuid,
          SyncUploadSection.rows,
        );
        _held = <Uuid>{
          for (final item in held.values)
            if (!item.isGoneThere) item.entityUuid,
        };
        _goneThere = <Uuid, SilexgisHeldItem>{
          for (final item in held.values)
            if (item.isGoneThere) item.entityUuid: item,
        };
        _serverKey = await _protection.serverKeyOf(_profileUuid);
        await body();
      }),
    );
  }

  /// Rows the run never resolved, reported once at the end so a caver is told
  /// something was carried and not stored rather than left to notice.
  List<SyncFeatureRow> takeUnresolved() {
    final unresolved = _pending.map((m) => m.row).toList(growable: false);
    _pending.clear();
    return unresolved;
  }

  // ------------------------------------------------------------------- rows

  /// [settles] when no later page follows to bring a container that is still
  /// missing.
  Future<SilexgisApplyReport> _applyRows(
    List<SyncFeatureRow> features, {
    required bool settles,
  }) async {
    var inserted = 0;
    var updated = 0;
    final skipped = <SilexgisSkipReason, int>{};
    void skip(SilexgisSkipReason reason) =>
        skipped[reason] = (skipped[reason] ?? 0) + 1;

    final arrived = <MappedFeature>[];
    for (final row in features) {
      final mapped = _mapper.read(row);
      if (mapped is UnmappedFeature) {
        // Not an error: an installation's taxonomy grows without a contract
        // change, and a selection carries everything under its roots.
        _log.fine(
          'ignoring a ${mapped.kind}/${mapped.featureTypeCode} row this build '
          'does not model',
        );
        skip(SilexgisSkipReason.unmodelledKind);
        continue;
      }
      arrived.add(mapped);
    }
    // A row read again while it waited is a later version of itself, and only
    // that one is written.
    final readAgain = <String>{for (final mapped in arrived) mapped.row.id};
    final queue = <MappedFeature>[
      for (final mapped in _pending)
        if (!readAgain.contains(mapped.row.id)) mapped,
      ...arrived,
    ];
    _pending.clear();

    // Repeated passes rather than one, because the order is the change order:
    // within a single page a child may precede its parent, and sorting the
    // arrays would break the cursor's meaning.
    final revisions = <SilexgisRevisionEntry>[];
    final served = <Uuid, SyncFeatureRow>{};
    Future<void> drain({required bool settling}) async {
      var progressed = true;
      while (progressed && queue.isNotEmpty) {
        progressed = false;
        for (final mapped in List<MappedFeature>.from(queue)) {
          final outcome = await _write(mapped, revisions, settling: settling);
          switch (outcome) {
            case _Outcome.inserted:
              inserted++;
            case _Outcome.updated:
              updated++;
            case _Outcome.collided:
              skip(SilexgisSkipReason.uniqueCollision);
            case _Outcome.heldBack:
              skip(SilexgisSkipReason.unsentLocalEdit);
            case _Outcome.deferred:
              continue;
          }
          // Whatever became of the row: the mark is the installation's word
          // on where the record is, so an unsent edit that keeps the row as
          // it is here does not keep an old mark on it.
          if (mapped.uuid case final uuid? when await _isHere(mapped, uuid)) {
            served[uuid] = mapped.row;
          }
          queue.remove(mapped);
          progressed = true;
        }
      }
    }

    await drain(settling: false);
    // A cave can stand without its surface area, so one whose area never came
    // is stored without it once nothing more is coming, and the rows waiting
    // on it go in after it.
    if (settles && queue.any((mapped) => mapped is MappedCave)) {
      await drain(settling: true);
    }
    _pending.addAll(queue);

    await _localState.writeRevisions(_profileUuid, revisions);
    await _protection.storeServed(_serverKey, served);
    return SilexgisApplyReport(
      inserted: inserted,
      updated: updated,
      skipped: skipped,
    );
  }

  Future<bool> _isHere(MappedFeature mapped, Uuid uuid) => switch (mapped) {
    MappedSurfaceArea() => _exists(_db.surfaceAreas, uuid),
    MappedCave() => _exists(_db.caves, uuid),
    MappedCaveArea() => _exists(_db.caveAreas, uuid),
    MappedCavePlace() => _exists(_db.cavePlaces, uuid),
    UnmappedFeature() => Future<bool>.value(false),
  };

  Future<_Outcome> _write(
    MappedFeature mapped,
    List<SilexgisRevisionEntry> revisions, {
    required bool settling,
  }) async {
    final uuid = mapped.uuid;
    if (uuid == null) return _Outcome.collided;

    final _Outcome outcome;
    final String table;
    switch (mapped) {
      case MappedSurfaceArea():
        table = 'surface_areas';
        outcome = await _writeSurfaceArea(mapped, uuid);
      case MappedCave():
        table = 'caves';
        outcome = await _writeCave(mapped, uuid, settling: settling);
      case MappedCaveArea():
        table = 'cave_areas';
        outcome = await _writeCaveArea(mapped, uuid);
      case MappedCavePlace():
        table = 'cave_places';
        outcome = await _writeCavePlace(mapped, uuid);
      case UnmappedFeature():
        return _Outcome.collided;
    }

    if (_goneThere[uuid] case final removal?
        when outcome != _Outcome.deferred) {
      await _putBackThere(
        mapped.row,
        removal,
        table: table,
        revisions: revisions,
        editedHere: outcome == _Outcome.heldBack,
      );
    }
    if (outcome == _Outcome.inserted || outcome == _Outcome.updated) {
      // Stored only once the row itself is: a revision for a row that is not
      // here would make the next upload send an edit against a base the device
      // cannot show anybody.
      revisions.add(
        SilexgisRevisionEntry(
          entityUuid: uuid,
          entityTable: table,
          // Kept so a later removal can name the row's kind: by then the row
          // is physically gone from this device and nothing else remembers
          // whether it was an entrance.
          wireKind: mapped.row.kind,
          // The stamp this import just wrote onto the row, so the next upload
          // can tell a row that merely arrived from one the caver edited.
          localUpdatedAt: _epoch(mapped.row.updatedAt),
          revision: mapped.row.updatedAt,
        ),
      );
    }
    return outcome;
  }

  /// The installation serves a row again that it had removed: what was
  /// recorded of the removal no longer stands, and the row syncs like any
  /// other. One changed here since is not written over. It becomes a
  /// conflict, because nothing else would put the two versions to the caver:
  /// sent without a revision, it would be answered as already there.
  Future<void> _putBackThere(
    SyncFeatureRow row,
    SilexgisHeldItem removal, {
    required String table,
    required List<SilexgisRevisionEntry> revisions,
    required bool editedHere,
  }) async {
    final uuid = removal.entityUuid;
    if (!editedHere) {
      await _heldRows.clear(_profileUuid, SyncUploadSection.rows, <Uuid>[uuid]);
      return;
    }
    revisions.add(
      SilexgisRevisionEntry(
        entityUuid: uuid,
        entityTable: table,
        wireKind: row.kind,
        localUpdatedAt: _epoch(row.updatedAt),
        revision: row.updatedAt,
      ),
    );
    await _heldRows.recordConflicts(_profileUuid, <SilexgisConflictEntry>[
      SilexgisConflictEntry(
        section: SyncUploadSection.rows,
        entityUuid: uuid,
        entityTable: table,
        wireKind: row.kind,
        code: SilexgisCodes.conflict,
        sentLocalUpdatedAt: await _stampOf(table, uuid),
        current: row.toJson(),
      ),
    ]);
  }

  Future<_Outcome> _writeSurfaceArea(
    MappedSurfaceArea mapped,
    Uuid uuid,
  ) async {
    final local = await (_db.select(
      _db.surfaceAreas,
    )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();

    if (local == null) {
      if (_awaitsRemoval(uuid)) return _Outcome.heldBack;
      return _insert(
        _db.surfaceAreas,
        SurfaceArea(
          uuid: uuid,
          title: mapped.title ?? '',
          description: mapped.description,
          generalAreaIdentifier: mapped.generalAreaIdentifier,
          createdAt: _epoch(mapped.row.createdAt),
          updatedAt: _epoch(mapped.row.updatedAt),
        ),
      );
    }
    if (_hasUnsentEdit(uuid, local.updatedAt)) return _Outcome.heldBack;
    return _update(
      _db.surfaceAreas,
      local.copyWith(
        title: SilexgisFeatureMapper.keptTitle(mapped.title, local.title),
        description: Value(mapped.description),
        generalAreaIdentifier: Value(mapped.generalAreaIdentifier),
        updatedAt: Value(_epoch(mapped.row.updatedAt)),
      ),
    );
  }

  /// [settling] once no later page can bring a surface area still missing.
  Future<_Outcome> _writeCave(
    MappedCave mapped,
    Uuid uuid, {
    required bool settling,
  }) async {
    // A cave's container is a surface area. Unlike a place's, it is optional
    // locally, so a cave whose area this caller cannot read is still a cave.
    // One whose area is named but not here yet waits for it as a place waits
    // for its cave — the area may come a row or a page later — because the
    // link is set only when the cave is first stored here.
    final parent = mapped.parentUuid;
    final areaIsHere = await _exists(_db.surfaceAreas, parent);
    final local = await (_db.select(
      _db.caves,
    )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();

    if (local == null) {
      if (_awaitsRemoval(uuid)) return _Outcome.heldBack;
      if (parent != null && !areaIsHere && !settling) return _Outcome.deferred;
      return _insert(
        _db.caves,
        Cave(
          uuid: uuid,
          title: mapped.title ?? '',
          description: mapped.description,
          surfaceAreaUuid: areaIsHere ? parent : null,
          caveLocalIndex: mapped.caveLocalIndex,
          createdAt: _epoch(mapped.row.createdAt),
          updatedAt: _epoch(mapped.row.updatedAt),
        ),
      );
    }
    if (_hasUnsentEdit(uuid, local.updatedAt)) return _Outcome.heldBack;
    return _update(
      _db.caves,
      local.copyWith(
        title: SilexgisFeatureMapper.keptTitle(mapped.title, local.title),
        description: Value(mapped.description),
        // Containment is not carried after a row is created, so an area
        // already set stays. One that is missing because the cave arrived
        // before its area is filled in: that is the same edge, not a move.
        surfaceAreaUuid: Value(
          local.surfaceAreaUuid ?? (areaIsHere ? parent : null),
        ),
        caveLocalIndex: Value(mapped.caveLocalIndex),
        updatedAt: Value(_epoch(mapped.row.updatedAt)),
      ),
    );
  }

  Future<_Outcome> _writeCaveArea(MappedCaveArea mapped, Uuid uuid) async {
    final local = await (_db.select(
      _db.caveAreas,
    )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();

    if (local == null) {
      if (_awaitsRemoval(uuid)) return _Outcome.heldBack;
      final cave = mapped.parentUuid;
      if (!await _exists(_db.caves, cave)) return _Outcome.deferred;
      return _insert(
        _db.caveAreas,
        CaveArea(
          uuid: uuid,
          title: mapped.title ?? '',
          description: mapped.description,
          caveUuid: cave!,
          createdAt: _epoch(mapped.row.createdAt),
          updatedAt: _epoch(mapped.row.updatedAt),
        ),
      );
    }
    if (_hasUnsentEdit(uuid, local.updatedAt)) return _Outcome.heldBack;
    // Containment is not carried by this contract after a row is created, so
    // an existing row's cave is left where it is.
    return _update(
      _db.caveAreas,
      local.copyWith(
        title: SilexgisFeatureMapper.keptTitle(mapped.title, local.title),
        description: Value(mapped.description),
        updatedAt: Value(_epoch(mapped.row.updatedAt)),
      ),
    );
  }

  Future<_Outcome> _writeCavePlace(MappedCavePlace mapped, Uuid uuid) async {
    final local = await (_db.select(
      _db.cavePlaces,
    )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();

    if (local == null) {
      if (_awaitsRemoval(uuid)) return _Outcome.heldBack;
      // The container is either the cave or an area inside it. A place hung
      // under an area needs the area's cave too, which is why the area has to
      // be here first.
      final parent = mapped.parentUuid;
      Uuid? cave;
      Uuid? area;
      if (await _exists(_db.caves, parent)) {
        cave = parent;
      } else {
        final areaRow = parent == null
            ? null
            : await (_db.select(
                _db.caveAreas,
              )..where((t) => t.uuid.equalsValue(parent))).getSingleOrNull();
        if (areaRow == null) return _Outcome.deferred;
        area = areaRow.uuid;
        cave = areaRow.caveUuid;
      }

      return _insert(
        _db.cavePlaces,
        CavePlace(
          uuid: uuid,
          title: mapped.title ?? '',
          description: mapped.description,
          caveUuid: cave!,
          caveAreaUuid: area,
          placeCodeIdentifier: mapped.placeCodeIdentifier,
          qrCodeResourceIdentifier: mapped.qrCodeResourceIdentifier,
          latitude: mapped.latitude,
          longitude: mapped.longitude,
          altitude: mapped.altitude,
          depthInCave: mapped.depthInCave,
          isEntrance: mapped.isEntrance ? 1 : 0,
          // The download carries no main-entrance flag; what encodes it on the
          // server is that a cave's map point is a copy of its main entrance's.
          // A row first met here is not assumed to be one.
          isMainEntrance: 0,
          createdAt: _epoch(mapped.row.createdAt),
          updatedAt: _epoch(mapped.row.updatedAt),
        ),
      );
    }

    if (_hasUnsentEdit(uuid, local.updatedAt)) return _Outcome.heldBack;
    return _update(
      _db.cavePlaces,
      local.copyWith(
        title: SilexgisFeatureMapper.keptTitle(mapped.title, local.title),
        description: Value(mapped.description),
        placeCodeIdentifier: Value(mapped.placeCodeIdentifier),
        qrCodeResourceIdentifier: Value(mapped.qrCodeResourceIdentifier),
        latitude: Value(mapped.latitude),
        longitude: Value(mapped.longitude),
        altitude: Value(mapped.altitude),
        depthInCave: Value(mapped.depthInCave),
        isEntrance: mapped.isEntrance ? 1 : 0,
        updatedAt: Value(_epoch(mapped.row.updatedAt)),
      ),
    );
  }

  // -------------------------------------------------------------- tombstones

  /// A delete is a row that says it was deleted, not the absence of one — so a
  /// tombstone is what stops a row this club removed from being re-uploaded by
  /// this device on its next run.
  ///
  /// It does not remove what the server never had. A row that holds the
  /// caver's unsent work, or contains any, is kept and put to the caver
  /// instead; see [SilexgisTombstoneGuard]. What is inside a row kept that way
  /// stays with it, under the row's one decision.
  ///
  /// The repositories do the removal, inside the same suspended block, because
  /// they also detach the map bindings, trip points, document links and beacon
  /// registrations that hang off a place.
  ///
  /// The tombstones of a removed subtree come children first, and a page can
  /// end between a row's and its container's. So a row inside a container the
  /// same rule would keep waits until that container's tombstone comes, or
  /// until the read [settles] without it — the server then removed the row
  /// alone.
  ///
  /// Every removal is remembered, also of a row this device does not hold: a
  /// phone it shares archives with may still have it and hand it back, and
  /// the upload must not send it then. One that is here again that way stays
  /// until the caver decides about it; a full read, which hands its tombstone
  /// over again, does not remove it a second time.
  Future<({int deleted, int kept})> _applyTombstones(
    List<SyncTombstone> pageTombstones, {
    required bool settles,
  }) async {
    final tombstones = <SyncTombstone>[..._waitingRemovals, ...pageTombstones];
    _waitingRemovals.clear();
    if (tombstones.isEmpty) return (deleted: 0, kept: 0);
    // Read afresh: this page's rows have stored revisions since it began.
    final agreed = await _localState.readRevisions(_profileUuid);
    final held = await _heldRows.readAll(_profileUuid);
    final guard = SilexgisTombstoneGuard(
      _db,
      agreed: agreed,
      held: <Uuid>{
        for (final item in held)
          if (!item.isRemovedThere) item.entityUuid,
      },
      removedBefore: <Uuid, SilexgisHeldItem>{
        for (final item in held)
          if (item.isRemovedThere) item.entityUuid: item,
      },
    );
    // A full read hands over tombstones again. A row already put to the caver
    // is left as they left it, kept or still to decide, and so is one a sync
    // archive brought back.
    final alreadyKnown = <Uuid>{
      for (final item in held)
        if (item.isGoneThere) item.entityUuid,
    };
    final onThisPage = <Uuid>{
      for (final tombstone in tombstones) ?Uuid.tryParse(tombstone.id),
    };
    final keepsByRule = <Uuid, bool>{};
    // A row removed here before its container's turn is a clean one, and
    // takes nothing the container's verdict counts.
    Future<bool> keptByRule(String table, Uuid uuid) async =>
        keepsByRule[uuid] ??= (await guard.scan(table, uuid)).holdsUnsentWork;
    // A removal there takes the container's whole subtree, so its tombstones
    // name what is inside as well. A row inside a container that stays, stays
    // with it: the caver's one decision on the container — send it again as
    // new with everything inside, or let it go here too — speaks for all of
    // it.
    Future<bool> insideKeptContainer(String table, Uuid uuid) async {
      for (final (containerTable, container) in await guard.containersOf(
        table,
        uuid,
      )) {
        if (alreadyKnown.contains(container)) return true;
        if (onThisPage.contains(container) &&
            await keptByRule(containerTable, container)) {
          return true;
        }
      }
      return false;
    }

    // A container still here, with no tombstone yet, that would stay if one
    // came.
    Future<bool> insideContainerThatMayStay(String table, Uuid uuid) async {
      for (final (containerTable, container) in await guard.containersOf(
        table,
        uuid,
      )) {
        if (onThisPage.contains(container)) continue;
        if (await keptByRule(containerTable, container)) return true;
      }
      return false;
    }

    var deleted = 0;
    var kept = 0;
    for (final tombstone in tombstones) {
      final uuid = Uuid.tryParse(tombstone.id);
      if (uuid == null) continue;
      final table = await _tableHolding(uuid);
      if (table == null) {
        // Either never sent here — the withholding of a position applies to
        // live rows only, and a deletion that failed to propagate would be
        // permanent — or removed here already, and that removal, sent or
        // still to send, has now happened there as well.
        await _forget(<Uuid>[uuid]);
        if (!alreadyKnown.contains(uuid)) await _rememberRemoval(uuid);
        continue;
      }
      if (alreadyKnown.contains(uuid)) {
        kept++;
        continue;
      }
      final scan = await guard.scan(table, uuid);
      if (scan.holdsUnsentWork) {
        await _keepRemovedThere(table, uuid, wireKind: agreed[uuid]?.wireKind);
        kept++;
        continue;
      }
      if (await insideKeptContainer(table, uuid)) {
        // Nothing of it is left there to write to, and no decision of its own
        // is opened: the container's covers it.
        await _localState.forgetRevisions(_profileUuid, scan.rows);
        kept++;
        continue;
      }
      if (!settles && await insideContainerThatMayStay(table, uuid)) {
        _waitingRemovals.add(tombstone);
        continue;
      }
      final stamp = await _stampOf(table, uuid);
      try {
        await _remove(table, uuid);
      } on Exception catch (e) {
        _log.warning('could not apply the tombstone for $uuid: $e');
        continue;
      }
      // The identifiers stay these rows' identity for ever, but their
      // revisions on this installation are gone: left behind, each would read
      // as a removal of the caver's still to send, and if the caver recreates
      // one it is new there.
      await _forget(scan.rows);
      // Only the row the tombstone names: what was inside it and is gone
      // there too has a tombstone of its own.
      await _rememberRemoval(uuid, table: table, localUpdatedAt: stamp);
      deleted++;
    }
    return (deleted: deleted, kept: kept);
  }

  Future<String?> _tableHolding(Uuid uuid) async {
    if (await _exists(_db.cavePlaces, uuid)) return 'cave_places';
    if (await _exists(_db.caveAreas, uuid)) return 'cave_areas';
    if (await _exists(_db.caves, uuid)) return 'caves';
    if (await _exists(_db.surfaceAreas, uuid)) return 'surface_areas';
    return null;
  }

  /// Removes the row with everything inside it, as the server removed it.
  ///
  /// The contents go first. The tombstones of the rows inside may come on a
  /// later page, and a place or cave left behind would still name the
  /// container it is in and fail the whole page at commit. A raster map only
  /// names the area it is drawn for, so it stays, in the cave.
  Future<void> _remove(String table, Uuid uuid) async {
    switch (table) {
      case 'cave_places':
        await _places.deleteCavePlace(uuid);
      case 'cave_areas':
        final places = await (_db.select(
          _db.cavePlaces,
        )..where((t) => t.caveAreaUuid.equalsValue(uuid))).get();
        // One savepoint for all of them: a failure part way through would
        // otherwise leave some removed with their revisions still stored,
        // which reads as removals of the caver's still to send.
        await _places.deleteCavePlaces([
          for (final place in places) place.uuid,
        ]);
        await (_db.update(_db.rasterMaps)
              ..where((t) => t.caveAreaUuid.equalsValue(uuid)))
            .write(const RasterMapsCompanion(caveAreaUuid: Value(null)));
        await _caves.deleteCaveArea(
          await (_db.select(
            _db.caveAreas,
          )..where((t) => t.uuid.equalsValue(uuid))).getSingle(),
        );
      case 'caves':
        await _caves.deleteCave(uuid);
      case 'surface_areas':
        final caves = await (_db.select(
          _db.caves,
        )..where((t) => t.surfaceAreaUuid.equalsValue(uuid))).get();
        for (final cave in caves) {
          await _caves.deleteCave(cave.uuid);
        }
        await _caves.deleteSurfaceArea(
          await (_db.select(
            _db.surfaceAreas,
          )..where((t) => t.uuid.equalsValue(uuid))).getSingle(),
        );
    }
  }

  /// Keeps a row the server removed while it holds unsent work, and puts it to
  /// the caver. Its revision goes with the server's row: there is nothing left
  /// there to write to, so nothing of it is sent while the caver decides. Its
  /// protection mark stays with it, since the position does.
  Future<void> _keepRemovedThere(
    String table,
    Uuid uuid, {
    String? wireKind,
  }) async {
    await _heldRows.recordDeletedOnServer(
      _profileUuid,
      uuid,
      entityTable: table,
      wireKind: wireKind,
      localUpdatedAt: await _stampOf(table, uuid),
    );
    await _localState.forgetRevisions(_profileUuid, <Uuid>[uuid]);
  }

  Future<int?> _stampOf(String table, Uuid uuid) async {
    final row = await _db
        .customSelect(
          'SELECT updated_at FROM $table WHERE uuid = ?',
          variables: <Variable<Object>>[Variable<Uint8List>(uuid.bytes)],
        )
        .getSingle();
    return row.readNullable<int>('updated_at');
  }

  /// [table] is empty for a row this device did not hold: its tombstone does
  /// not say what it was.
  Future<void> _rememberRemoval(
    Uuid uuid, {
    String table = '',
    int? localUpdatedAt,
  }) => _heldRows.recordRemovedThere(
    _profileUuid,
    SyncUploadSection.rows,
    uuid,
    entityTable: table,
    localUpdatedAt: localUpdatedAt,
  );

  /// Forgets what this device knew of rows that are gone from the
  /// installation, except that they are.
  Future<void> _forget(List<Uuid> uuids) async {
    await _localState.forgetRevisions(_profileUuid, uuids);
    await _protection.forget(_serverKey, uuids);
    await _heldRows.clearGoneHere(_profileUuid, SyncUploadSection.rows, uuids);
  }

  // ---------------------------------------------------------------- plumbing

  /// Every write states its own conflict clause, ABORT. Several unique keys
  /// of these tables say ON CONFLICT ROLLBACK in the schema, which would end
  /// the page's transaction on a collision: the rows written before it would
  /// be lost while the rest of the page, and its position, were written
  /// outside it, so the lost rows would never be read again. A statement's
  /// own clause overrides the table's and undoes that statement alone.
  ///
  /// Only a collision is the row's own business. Any other refusal fails the
  /// page, which then stores nothing and is read again.
  Future<_Outcome> _insert<T extends Table, D>(
    TableInfo<T, D> table,
    Insertable<D> row,
  ) async {
    try {
      await _db.into(table).insert(row, mode: InsertMode.insertOrAbort);
      return _Outcome.inserted;
    } on Exception catch (e) {
      if (!isUniqueKeyCollision(e)) rethrow;
      // A different local row already holds this one's unique key — two
      // devices that named the same chamber before they ever met. Keep the
      // local row: one collision must never sink a page.
      _log.warning(
        'unique-constraint collision inserting into '
        '${table.actualTableName}; keeping the local row: $e',
      );
      return _Outcome.collided;
    }
  }

  /// Written as [_insert] explains; drift's own update statement takes no
  /// conflict clause, hence the SQL.
  Future<_Outcome> _update<T extends Table, D>(
    TableInfo<T, D> table,
    Insertable<D> row,
  ) async {
    final columns = row.toColumns(false);
    final key = columns.remove('uuid')!;
    try {
      // By primary key, never insert-or-replace: SQLite's REPLACE deletes
      // every row conflicting on any unique index before re-inserting, so an
      // incoming edit whose new key collided with an unrelated local row would
      // silently destroy that row and orphan its children.
      await _db.customUpdate(
        'UPDATE OR ABORT ${table.actualTableName} SET '
        '${columns.keys.map((c) => '$c = ?').join(', ')} WHERE uuid = ?',
        variables: <Variable<Object>>[
          for (final value in columns.values) value as Variable<Object>,
          key as Variable<Object>,
        ],
        updates: <TableInfo<T, D>>{table},
        updateKind: UpdateKind.update,
      );
      return _Outcome.updated;
    } on Exception catch (e) {
      if (!isUniqueKeyCollision(e)) rethrow;
      _log.warning(
        'unique-constraint collision updating ${table.actualTableName}; '
        'keeping the local row: $e',
      );
      return _Outcome.collided;
    }
  }

  Future<bool> _exists<T extends Table, D>(
    TableInfo<T, D> table,
    Uuid? uuid,
  ) async {
    if (uuid == null) return false;
    final rows = await _db
        .customSelect(
          'SELECT 1 FROM ${table.actualTableName} WHERE uuid = ? LIMIT 1',
          variables: <Variable<Object>>[Variable<Uint8List>(uuid.bytes)],
        )
        .get();
    return rows.isNotEmpty;
  }

  /// Whether the local row has an edit the server has not been told about, or
  /// has been told about and is holding for a reviewer.
  ///
  /// A row this device has never exchanged has no agreement to break, so it is
  /// written: the download is where it first arrives. One that was exchanged
  /// and has moved since is left alone — overwriting it would lose the caver's
  /// work silently, where sending it produces an answer they can act on. So
  /// is one the installation had removed, unless it is no later than then.
  bool _hasUnsentEdit(Uuid uuid, int? localUpdatedAt) {
    if (_held.contains(uuid)) return true;
    if (_goneThere[uuid] case final removal?) {
      return removal.isDeletedOnServer ||
          removal.changedSinceRemoval(localUpdatedAt);
    }
    final agreed = _agreed[uuid];
    return agreed != null && !agreed.agreesWith(localUpdatedAt);
  }

  /// Whether a row that is not here was removed here, with the removal not yet
  /// settled: still to be sent, or sent and waiting on a reviewer or on the
  /// caver's answer to a conflict.
  ///
  /// A stored revision for an absent row is exactly the record of such a
  /// removal. Writing the row back would undo it before the server answered,
  /// and a revision written with it would leave the builder nothing to send.
  /// The server's version returns through the caver's choice, or as a new row
  /// once the removal is accepted or given up and both records are cleared.
  bool _awaitsRemoval(Uuid uuid) =>
      _held.contains(uuid) || _agreed.containsKey(uuid);

  /// The server's own stamp, as local epoch milliseconds.
  ///
  /// Deliberately not the moment of the import: device-to-device merges are
  /// still last-writer-wins on this column, and stamping "now" would make
  /// every downloaded row beat a peer's newer edit in the next archive merge.
  static int? _epoch(String? iso) {
    if (iso == null) return null;
    return DateTime.tryParse(iso)?.millisecondsSinceEpoch;
  }
}

enum _Outcome { inserted, updated, collided, heldBack, deferred }
