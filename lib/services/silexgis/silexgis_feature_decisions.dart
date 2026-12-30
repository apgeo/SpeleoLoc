import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_conflict_override.dart';
import 'package:speleoloc/services/silexgis/silexgis_decision.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_row_lookup.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_resend_as_new.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_row_placer.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_version_reread.dart';

/// Decisions about feature rows: caves, areas and places.
///
/// A conflict on a feature row comes back with the server's row, so the
/// caver may also send theirs over it: everything the device owns of the row
/// — name, description, properties, position — then replaces the server's.
/// A row the server removed may be sent up again as a new one.
class SilexgisFeatureDecisions
    implements
        SilexgisDecisionResolver,
        SilexgisOverwriteResolver,
        SilexgisResendResolver {
  SilexgisFeatureDecisions({
    required AppDatabase db,
    required SilexgisLocalStateRepository localState,
    required SilexgisServerVersionReread reread,
    required SilexgisServerRowPlacer placer,
    required SilexgisConflictOverride override,
    required SilexgisResendAsNew resend,
    required ICaveRepository caves,
    required ICavePlaceRepository places,
  }) : _db = db,
       _localState = localState,
       _reread = reread,
       _placer = placer,
       _override = override,
       _resend = resend,
       _caves = caves,
       _places = places,
       _rows = SilexgisLocalRowLookup(db, tables: tables);

  final AppDatabase _db;
  final SilexgisLocalStateRepository _localState;
  final SilexgisServerVersionReread _reread;
  final SilexgisConflictOverride _override;
  final SilexgisResendAsNew _resend;
  final SilexgisServerRowPlacer _placer;
  final ICaveRepository _caves;
  final ICavePlaceRepository _places;
  final SilexgisLocalRowLookup _rows;

  /// The local tables a feature row can live in.
  static const Set<String> tables = <String>{
    'surface_areas',
    'caves',
    'cave_areas',
    'cave_places',
  };

  @override
  Set<SyncUploadSection> get sections => const <SyncUploadSection>{
    SyncUploadSection.rows,
  };

  @override
  Future<String?> title(SilexgisHeldItem held) async =>
      (await _rows.read(held.entityTable, held.entityUuid))?.title ??
      (held.isDelete ? (held.current?['name'] as String?) : null);

  @override
  Future<bool> isNew(
    SilexgisHeldItem held,
    Map<Uuid, StoredRevision> revisions,
  ) async => !revisions.containsKey(held.entityUuid);

  @override
  Future<bool> useServerVersion(
    SilexgisProfile profile,
    SilexgisHeldItem held,
  ) async {
    await _reread.giveUp(
      profile.profileUuid,
      held,
      localUpdatedAt: (await _rows.read(
        held.entityTable,
        held.entityUuid,
      ))?.updatedAt,
    );
    return _placer.place(
      profile.profileUuid,
      profile.syncSetId,
      held,
      held.current,
    );
  }

  @override
  bool canSendMineAnyway(SilexgisHeldItem held) =>
      SilexgisConflictOverride.serverRevisionOf(held) != null;

  @override
  Future<void> sendMineAnyway(String profileUuid, SilexgisHeldItem held) =>
      _override.sendMineAnyway(profileUuid, held);

  @override
  bool canSendAgainAsNew(SilexgisHeldItem held) =>
      held.isGoneThere && !held.isDelete;

  @override
  Future<void> sendAgainAsNew(String profileUuid, SilexgisHeldItem held) =>
      _resend.resend(profileUuid, held);

  @override
  Future<void> delete(SilexgisProfile profile, SilexgisHeldItem held) async {
    final uuid = held.entityUuid;
    // The installation took what was inside with the row, and the caver is
    // told it goes here too. An area deleted by itself would leave its places
    // in the cave, and a surface area its caves.
    if (held.isGoneThere) {
      await _deleteInside(profile.profileUuid, held.entityTable, uuid);
    }
    switch (held.entityTable) {
      case 'cave_places':
        await _places.deleteCavePlace(uuid);
      case 'caves':
        await _caves.deleteCave(uuid);
      case 'cave_areas':
        final area = await (_db.select(
          _db.caveAreas,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        if (area != null) await _caves.deleteCaveArea(area);
      case 'surface_areas':
        final area = await (_db.select(
          _db.surfaceAreas,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        if (area != null) await _caves.deleteSurfaceArea(area);
    }
  }

  /// Leaves a row the installation still holds, one the caver only moved in
  /// here: with its revision stored, deleting it would be sent as a removal
  /// and take it from everybody. It stays, outside the area.
  Future<void> _deleteInside(
    String profileUuid,
    String table,
    Uuid uuid,
  ) async {
    final stillThere = await _localState.readRevisions(profileUuid);
    switch (table) {
      case 'cave_areas':
        final places = await (_db.select(
          _db.cavePlaces,
        )..where((t) => t.caveAreaUuid.equalsValue(uuid))).get();
        await _places.deleteCavePlaces(<Uuid>[
          for (final place in places)
            if (!stillThere.containsKey(place.uuid)) place.uuid,
        ]);
      case 'surface_areas':
        final caves = await (_db.select(
          _db.caves,
        )..where((t) => t.surfaceAreaUuid.equalsValue(uuid))).get();
        for (final cave in caves) {
          if (stillThere.containsKey(cave.uuid)) continue;
          await _caves.deleteCave(cave.uuid);
        }
    }
  }
}
