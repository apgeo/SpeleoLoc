import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';

/// Something an installation did not write that only the caver can settle: a
/// row a reviewer turned down or that failed when written, a row that met a
/// later version on the server, a pin whose place another pin already marks,
/// a row the server removed while this device kept work in it, or one it
/// removed that a sync archive brought back.
class SilexgisDecision {
  const SilexgisDecision({
    required this.held,
    required this.isNew,
    this.title,
    this.canSendMineAnyway = false,
    this.canSendAgainAsNew = false,
  });

  final SilexgisHeldItem held;

  /// The item's name here, or the server's when it is gone locally.
  final String? title;

  /// The item is not on the server at all: there is no version of it there to
  /// go back to.
  final bool isNew;

  /// The caver's version can be sent over the server's newer one: the
  /// conflict came back with that version, so the device knows which
  /// revision it overwrites.
  final bool canSendMineAnyway;

  /// The installation removed the row, and the caver may send it up again
  /// as a new one, with everything inside it, under new identifiers.
  final bool canSendAgainAsNew;

  /// Removed on the server and only here: kept by the caver, or brought back
  /// by a sync archive. It does not ask, and is listed only so that it can
  /// still be sent again or deleted.
  bool get isKept => held.isKeptAfterRemoval || isReturned;

  /// The installation removed it, it went from here too, and a sync archive
  /// of a phone that still had it brought it back.
  bool get isReturned => held.isRemovedThere;

  SyncUploadSection get section => held.section;
  bool get isConflict => held.isConflict;
  bool get isPinExists => held.code == SilexgisCodes.pinExists;

  /// Another mapping already puts the place at a station of the same survey
  /// on the server. Like a second pin, it is not a version of this one.
  bool get isPlaceStationExists =>
      held.code == SilexgisCodes.placeStationExists;

  bool get _isSecondOfPlace => isPinExists || isPlaceStationExists;

  /// The installation removed the row, and it is here: kept for work in it
  /// that the server never had, or [isReturned]. There is no server version
  /// to go back to.
  bool get isDeletedOnServer => held.isGoneThere;

  /// Whether the server's version comes with it, so going back to it needs no
  /// further read.
  bool get hasServerRow => held.current != null;

  /// A conflict means the server holds a later version, even of an item this
  /// device has no revision of. Another pin on the same place is not a version
  /// of this pin.
  bool get canUseServerVersion =>
      !_isSecondOfPlace && !isDeletedOnServer && (!isNew || isConflict);

  /// Only an item the server never had, or no longer has, can be thrown away
  /// here without that being a removal to send.
  bool get canDelete =>
      (isNew || isDeletedOnServer) && !held.isDelete && !_isSecondOfPlace;

  /// The pin goes, so the one already on the server can take its place.
  bool get canRemovePin => _isSecondOfPlace && !held.isDelete;
}

/// One upload section's part in settling decisions: how its items are named,
/// whether the installation has them, and how each choice is carried out.
///
/// A section is added to the decisions page by writing a resolver and passing
/// it to [SilexgisDecisionsService]; nothing else branches on the section.
abstract interface class SilexgisDecisionResolver {
  Set<SyncUploadSection> get sections;

  /// The item's name on this device, or null when its local row is gone.
  Future<String?> title(SilexgisHeldItem held);

  /// Whether the installation never had the item.
  Future<bool> isNew(
    SilexgisHeldItem held,
    Map<Uuid, StoredRevision> revisions,
  );

  /// Gives up the caver's version for the installation's, and forgets the
  /// decision. Returns true when the server's version is already in place;
  /// false when the next run brings it.
  Future<bool> useServerVersion(SilexgisProfile profile, SilexgisHeldItem held);

  /// Throws the local item away — the caver's own deletion, logged like any
  /// other.
  Future<void> delete(SilexgisProfile profile, SilexgisHeldItem held);
}

/// A section whose rows the installation can remove while this device keeps
/// work in them, so the caver may send them up again as new.
abstract interface class SilexgisResendResolver {
  bool canSendAgainAsNew(SilexgisHeldItem held);

  /// Gives the row and everything inside it new identifiers and has the next
  /// run send them as new rows.
  Future<void> sendAgainAsNew(String profileUuid, SilexgisHeldItem held);
}

/// A section whose conflicts come back with the server's row, so the caver's
/// version can be sent over it.
abstract interface class SilexgisOverwriteResolver {
  bool canSendMineAnyway(SilexgisHeldItem held);

  /// Makes the caver's version go with the next run, against the server's
  /// current revision, and forgets the decision.
  Future<void> sendMineAnyway(String profileUuid, SilexgisHeldItem held);
}
