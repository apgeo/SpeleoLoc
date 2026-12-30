import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_batch.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_mapper.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';

/// One row this device means to send, with the local table it came from.
class PendingUploadRow {
  const PendingUploadRow({
    required this.row,
    required this.entityTable,
    required this.entityUuid,
    this.localUpdatedAt,
  });

  final SyncUploadRow row;

  /// Where the revision this row's answer carries has to be stored.
  final String entityTable;
  final Uuid entityUuid;

  /// The local row's stamp as sent. Stored beside the revision that comes back,
  /// and what a later run compares against to tell whether the row moved again.
  /// Null for a tombstone, whose row is already gone.
  final int? localUpdatedAt;

  bool get isDelete => row.deleted;
}

/// Chooses what to send, and in what order.
///
/// **What travels is what this device already carries on that installation,
/// plus what a caver has since put inside it.** A row goes up when the server
/// already knows it — the device holds a revision for it — or when its
/// container is one of those, or is itself going up in the same batch. A cave
/// surveyed in an unrelated massif is not pushed to the club's server merely
/// because a profile is configured: putting a new root there is a deliberate
/// act, made by adding it to the sync set.
///
/// That rule is this client's, not the contract's. The contract leaves what a
/// device uploads to the device; what it fixes is that containment is the only
/// structure the server derives protection from, which is why a row with no
/// container that the server already holds has nowhere safe to land.
///
/// A row held for a reviewer is not sent again until the caver edits it: the
/// same content would be answered with the same review, and once a reviewer
/// has decided, sending it again would replace the decision with a new
/// proposal. It still counts as a container for what is sent beneath it — the
/// server checks a new place against the account's waiting cave.
///
/// A row the installation removed while this device kept work in it is not
/// sent, and neither is anything inside it: there is nothing there to write
/// to or to hang a new row under, and every one would only be refused. They
/// stay on the device until the caver decides. When the caver sends one again
/// as new, under a new identifier, it goes even as a new root: that was their
/// explicit choice for this row.
///
/// The same goes for a row the installation removed that went from here too
/// and is here again, brought back by the sync archive of a phone that still
/// had it: sent, it would undo what the club removed.
///
/// Live rows come in containment order — surface areas, caves, cave areas,
/// then places — because a batch is applied in the order it is given and a
/// container has to exist before the row that hangs under it.
class SilexgisUploadBuilder {
  SilexgisUploadBuilder({
    required AppDatabase db,
    required SilexgisLocalStateRepository localState,
    required SilexgisHeldRowRepository heldRows,
    required String profileUuid,
    bool uploadsNewRoots = false,
    SilexgisFeatureMapper mapper = const SilexgisFeatureMapper(),
  }) : _db = db,
       _localState = localState,
       _heldRows = heldRows,
       _profileUuid = profileUuid,
       _uploadsNewRoots = uploadsNewRoots,
       _mapper = mapper;

  final AppDatabase _db;
  final SilexgisLocalStateRepository _localState;
  final SilexgisHeldRowRepository _heldRows;
  final String _profileUuid;

  /// See [SilexgisProfile.uploadsNewRoots]. Off, what travels is what the
  /// installation already holds plus what the caver has put inside it; on, a
  /// cave surveyed somewhere new goes too — which is the only way one ever
  /// reaches a server, since a selection can only name a root that is already
  /// there.
  final bool _uploadsNewRoots;
  final SilexgisFeatureMapper _mapper;

  /// Everything this run has to send, in the order to send it.
  Future<List<PendingUploadRow>> build() async {
    final revisions = await _localState.readRevisions(_profileUuid);
    final held = await _heldRows.readSection(
      _profileUuid,
      SyncUploadSection.rows,
    );
    bool awaitsReview(Uuid uuid, int? updatedAt, {Uuid? container}) {
      final entry = held[uuid];
      if (entry == null || !entry.stillAsSent(updatedAt)) return false;
      // Refused for want of its container, a row goes again once the
      // container has been written there, or read from there, since: what
      // stood in its way is gone, and nothing about the row itself has to
      // change for it to be taken.
      if (container != null &&
          entry.isRefused &&
          _waitsForContainer.contains(entry.code)) {
        final there = revisions[container]?.recordedAt;
        if (there != null && there > (entry.heldAt ?? 0)) return false;
      }
      return true;
    }

    bool goneThere(Uuid? uuid) => held[uuid]?.isGoneThere ?? false;
    bool resentAsNew(Uuid uuid) => held[uuid]?.isResentAsNew ?? false;
    final pending = <PendingUploadRow>[];

    // A row is known to this installation when the device holds a revision for
    // it. The set grows as this walk goes: a new cave under a known area is
    // itself a container for the places inside it.
    final known = revisions.keys.toSet();

    for (final area in await _db.select(_db.surfaceAreas).get()) {
      if (goneThere(area.uuid)) continue;
      final stored = revisions[area.uuid];
      // A surface area sits at the top of everything, so a new one is a new
      // root and only travels when the caver asked for that.
      if (stored == null && !_uploadsNewRoots && !resentAsNew(area.uuid)) {
        continue;
      }
      if (stored != null && !_isDirty(area.updatedAt, stored)) continue;
      known.add(area.uuid);
      if (awaitsReview(area.uuid, area.updatedAt)) continue;
      pending.add(
        PendingUploadRow(
          row: _mapper.surfaceAreaRow(area, baseRevision: stored?.revision),
          entityTable: 'surface_areas',
          entityUuid: area.uuid,
          localUpdatedAt: area.updatedAt,
        ),
      );
    }

    final sendableCaves = <Uuid, Cave>{};
    for (final cave in await _db.select(_db.caves).get()) {
      final parent = cave.surfaceAreaUuid;
      if (goneThere(cave.uuid) || goneThere(parent)) continue;
      final stored = revisions[cave.uuid];
      final containerIsThere = parent != null && known.contains(parent);
      if (stored == null &&
          !containerIsThere &&
          !_uploadsNewRoots &&
          !resentAsNew(cave.uuid)) {
        continue;
      }

      sendableCaves[cave.uuid] = cave;
      known.add(cave.uuid);
      if (stored != null && !_isDirty(cave.updatedAt, stored)) continue;
      if (awaitsReview(cave.uuid, cave.updatedAt, container: parent)) continue;
      pending.add(
        PendingUploadRow(
          row: _mapper.caveRow(
            cave,
            baseRevision: stored?.revision,
            parentSurfaceAreaId: parent?.toString(),
          ),
          entityTable: 'caves',
          entityUuid: cave.uuid,
          localUpdatedAt: cave.updatedAt,
        ),
      );
    }

    final sendableCaveAreas = <Uuid, CaveArea>{};
    for (final area in await _db.select(_db.caveAreas).get()) {
      if (!sendableCaves.containsKey(area.caveUuid)) continue;
      if (goneThere(area.uuid)) continue;
      sendableCaveAreas[area.uuid] = area;
      known.add(area.uuid);

      final stored = revisions[area.uuid];
      if (stored != null && !_isDirty(area.updatedAt, stored)) continue;
      if (awaitsReview(area.uuid, area.updatedAt, container: area.caveUuid)) {
        continue;
      }
      pending.add(
        PendingUploadRow(
          row: _mapper.caveAreaRow(
            area,
            baseRevision: stored?.revision,
            parentCaveId: area.caveUuid.toString(),
          ),
          entityTable: 'cave_areas',
          entityUuid: area.uuid,
          localUpdatedAt: area.updatedAt,
        ),
      );
    }

    final areaIdentifiers = <Uuid, String?>{
      for (final area in await _db.select(_db.surfaceAreas).get())
        area.uuid: area.generalAreaIdentifier,
    };

    for (final place in await _db.select(_db.cavePlaces).get()) {
      final cave = sendableCaves[place.caveUuid];
      if (cave == null) continue;
      if (goneThere(place.uuid) || goneThere(place.caveAreaUuid)) continue;

      final stored = revisions[place.uuid];
      if (stored != null && !_isDirty(place.updatedAt, stored)) continue;

      // A place hangs under its cave area when it names one, and under the
      // cave otherwise. That edge is what decides what guards it, because
      // protection is inherited along containment and along nothing else.
      final areaUuid = place.caveAreaUuid;
      final container =
          areaUuid != null && sendableCaveAreas.containsKey(areaUuid)
          ? areaUuid
          : place.caveUuid;
      if (awaitsReview(place.uuid, place.updatedAt, container: container)) {
        continue;
      }
      final parentId = container.toString();

      pending.add(
        PendingUploadRow(
          row: _mapper.cavePlaceRow(
            CavePlaceUpload(
              place: place,
              caveLocalIndex: cave.caveLocalIndex,
              generalAreaIdentifier:
                  areaIdentifiers[cave.surfaceAreaUuid ?? Uuid.zero],
            ),
            baseRevision: stored?.revision,
            parentId: parentId,
          ),
          entityTable: 'cave_places',
          entityUuid: place.uuid,
          localUpdatedAt: place.updatedAt,
        ),
      );
    }

    pending.addAll(
      // A removal is never edited again, so a held one waits for its decision.
      (await _tombstones(
        revisions,
      )).where((p) => !(held[p.entityUuid]?.isDelete ?? false)),
    );
    return pending;
  }

  /// Refusals of a new row that name its container: not on the installation,
  /// or not named.
  static const Set<String> _waitsForContainer = <String>{
    SilexgisCodes.parentNotFound,
    SilexgisCodes.parentRequired,
  };

  /// A revision for a row that is no longer in its table is a row the caver
  /// removed here.
  ///
  /// That is the whole of the delete detection, and it needs no watermark: a
  /// local delete is physical, so the absence *is* the record, and the revision
  /// beside it says the server still holds the row.
  ///
  /// Child-first, so a place goes before the cave that contained it. A removal
  /// takes the row's whole containment subtree with it there, and a device that
  /// sent the cave first would be told its places were already gone — true, but
  /// it would learn nothing about whether each removal was allowed.
  Future<List<PendingUploadRow>> _tombstones(
    Map<Uuid, StoredRevision> revisions,
  ) async {
    final present = <String, Set<Uuid>>{
      'cave_places': (await _db.select(_db.cavePlaces).get())
          .map((r) => r.uuid)
          .toSet(),
      'cave_areas': (await _db.select(_db.caveAreas).get())
          .map((r) => r.uuid)
          .toSet(),
      'caves': (await _db.select(_db.caves).get()).map((r) => r.uuid).toSet(),
      'surface_areas': (await _db.select(_db.surfaceAreas).get())
          .map((r) => r.uuid)
          .toSet(),
    };
    // What the local table implies, for a revision stored before the kind was
    // recorded. A `cave_places` row may be either kind, which is exactly why
    // the kind is kept beside the revision rather than guessed here.
    const impliedKinds = <String, SyncUploadKind>{
      'cave_places': SyncUploadKind.generic,
      'cave_areas': SyncUploadKind.generic,
      'caves': SyncUploadKind.cave,
      'surface_areas': SyncUploadKind.generic,
    };

    final gone = <PendingUploadRow>[];
    for (final table in present.keys) {
      for (final entry in revisions.entries) {
        final stored = entry.value;
        if (stored.entityTable != table) continue;
        if (present[table]!.contains(entry.key)) continue;
        gone.add(
          PendingUploadRow(
            row: _mapper.deleteRow(
              entityUuid: entry.key,
              kind: _kindOf(stored) ?? impliedKinds[table]!,
              baseRevision: stored.revision,
            ),
            entityTable: table,
            entityUuid: entry.key,
          ),
        );
      }
    }
    return gone;
  }

  /// The kind this row last travelled as, when the device recorded one.
  static SyncUploadKind? _kindOf(StoredRevision stored) {
    for (final kind in SyncUploadKind.values) {
      if (kind.wireName == stored.wireKind) return kind;
    }
    return null;
  }

  /// A row is due to be sent when it no longer says what the two sides last
  /// agreed it said. See [StoredRevision.agreesWith].
  bool _isDirty(int? updatedAt, StoredRevision stored) =>
      !stored.agreesWith(updatedAt);
}
