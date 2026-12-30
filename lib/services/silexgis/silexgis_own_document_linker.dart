import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_linker.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_document_updater.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';

/// Hangs the caver's own documents on the features this device holds,
/// wherever the installation's catalogue hangs them and this device does not.
///
/// A link detached in the web interface and hung again comes back under a new
/// identifier. By then the local link may have gone with the old one, and
/// without this the caver's own file would stay off the place for good, while
/// a fetched copy of the same file would be hung again.
///
/// Only a file that went up and that the two sides agree on: the installation
/// holds it as this device's file, so where it hangs there is where it hangs
/// here. A file it never took, a file deleted here and a fetched copy are left
/// to whatever else owns them. Whether a pair is hung follows
/// [SilexgisDocumentLinker.linkDocument]: a pair recorded as held there with
/// no local link is a removal the caver made and has not sent, and stays
/// down; a pair hung here already is not hung twice.
///
/// Server-driven, so it runs with change logging suspended, like the removal
/// it answers: the phones this one shares archives with were never told that
/// the link went, still have it, and need not be told that it is back.
class SilexgisOwnDocumentLinker {
  SilexgisOwnDocumentLinker({
    required AppDatabase db,
    required ChangeLogger logger,
    required SilexgisLocalStateRepository localState,
    required SilexgisDocumentCatalogueRepository catalogue,
    required SilexgisFileCopyRepository copies,
    required SilexgisDocumentLinker linker,
    required String profileUuid,
  }) : _db = db,
       _logger = logger,
       _localState = localState,
       _catalogue = catalogue,
       _copies = copies,
       _linker = linker,
       _profileUuid = profileUuid;

  final AppDatabase _db;
  final ChangeLogger _logger;
  final SilexgisLocalStateRepository _localState;
  final SilexgisDocumentCatalogueRepository _catalogue;
  final SilexgisFileCopyRepository _copies;
  final SilexgisDocumentLinker _linker;
  final String _profileUuid;

  /// Links each of the caver's own documents the installation holds to the
  /// catalogue's targets this device holds. Returns how many links it made.
  Future<int> linkOwn() async {
    final revisions = await _localState.readRevisions(_profileUuid);
    final held = <Uuid>[
      for (final entry in revisions.entries)
        if (entry.value.entityTable == SilexgisHeldDocumentUpdater.entityTable)
          entry.key,
    ];
    if (held.isEmpty) return 0;
    final fetched = await _copies.fetchedFromServer();
    var linked = 0;
    await _logger.runSuspended(() async {
      await _db.transaction(() async {
        for (final id in held) {
          if (fetched.contains(id)) continue;
          final links = await _catalogue.linksOf(_profileUuid, id);
          if (links.isEmpty) continue;
          final row = await (_db.select(
            _db.documentationFiles,
          )..where((t) => t.uuid.equalsValue(id))).getSingleOrNull();
          if (row == null || row.deletedAt != null) continue;
          linked += await _linker.linkDocument(id, links);
        }
      });
    });
    return linked;
  }
}
