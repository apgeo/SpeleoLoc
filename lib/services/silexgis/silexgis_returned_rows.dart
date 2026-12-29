import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_documents.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_planner.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_removed_links.dart';

/// Finds what an installation removed that is on this device again, brought
/// back by the sync archive of a phone that still had it.
///
/// Nothing of it is sent, so the caver has to be able to see it and to say
/// otherwise. Only the outermost row is named: what is inside a row that is
/// not sent stays with it, under the one decision on that row.
class SilexgisReturnedRows {
  SilexgisReturnedRows({
    required AppDatabase db,
    required SilexgisHeldRowRepository heldRows,
  }) : _db = db,
       _heldRows = heldRows;

  final AppDatabase _db;
  final SilexgisHeldRowRepository _heldRows;

  /// Each feature table, with the columns naming what its rows sit in.
  static const Map<String, List<String>> _containers = <String, List<String>>{
    'surface_areas': <String>[],
    'caves': <String>['surface_area_uuid'],
    'cave_areas': <String>['cave_uuid'],
    'cave_places': <String>['cave_uuid', 'cave_area_uuid'],
  };

  /// The local table each kind of document link lives in, with the column
  /// naming what the document hangs on.
  static const Map<String, (String, String)> _linkTables =
      <String, (String, String)>{
        SyncDocumentLink.targetFeature: (
          SilexgisDocumentUploadPlanner.linkTable,
          'geofeature_uuid',
        ),
        SyncDocumentLink.targetTripRecording: (
          SilexgisDocumentUploadPlanner.recordingLinkTable,
          'cave_trip_uuid',
        ),
        SyncDocumentLink.targetTripPoint: (
          SilexgisDocumentUploadPlanner.scanLinkTable,
          'cave_trip_point_uuid',
        ),
      };

  /// Each returned item under the identifier and table of its local row.
  Future<List<SilexgisHeldItem>> read(String profileUuid) async {
    final held = await _heldRows.readAll(profileUuid);
    if (!held.any((item) => item.isRemovedThere)) {
      return const <SilexgisHeldItem>[];
    }
    final gone = <Uuid>{
      for (final item in held)
        if (item.section == SyncUploadSection.rows && item.isGoneThere)
          item.entityUuid,
    };
    return <SilexgisHeldItem>[
      ...await _features(profileUuid, gone),
      ...await _links(held, gone),
    ];
  }

  Future<List<SilexgisHeldItem>> _features(
    String profileUuid,
    Set<Uuid> gone,
  ) async {
    final returned = <SilexgisHeldItem>[];
    for (final MapEntry(key: table, value: containers) in _containers.entries) {
      final rows = await _db
          .customSelect(
            'SELECT ${<String>['r.uuid', for (final c in containers) 'r.$c'].join(', ')} '
            'FROM $table r JOIN silexgis_held_row h ON h.entity_uuid = r.uuid '
            'WHERE h.profile_uuid = ? AND h.section = ? AND h.outcome = ?',
            variables: <Variable<Object>>[
              Variable<String>(profileUuid),
              Variable<String>(SyncUploadSection.rows.wireName),
              const Variable<String>(
                SilexgisHeldRowRepository.removedThereOutcome,
              ),
            ],
          )
          .get();
      for (final row in rows) {
        final insideOne = containers.any(
          (column) => switch (row.readNullable<Uint8List>(column)) {
            final bytes? => gone.contains(Uuid.fromBytes(bytes)),
            null => false,
          },
        );
        if (insideOne) continue;
        returned.add(
          SilexgisHeldItem(
            section: SyncUploadSection.rows,
            entityUuid: Uuid.fromBytes(row.read<Uint8List>('uuid')),
            entityTable: table,
            reviewId: '',
            isRemovedThere: true,
          ),
        );
      }
    }
    return returned;
  }

  Future<List<SilexgisHeldItem>> _links(
    List<SilexgisHeldItem> held,
    Set<Uuid> gone,
  ) async {
    final removed = SilexgisRemovedLinks.of(held);
    final returned = <Uuid, SilexgisHeldItem>{};
    for (final link in removed.all) {
      if (gone.contains(link.targetId)) continue;
      final (table, target) = _linkTables[link.targetKind] ?? (null, null);
      if (table == null) continue;
      final rows = await _db
          .customSelect(
            'SELECT uuid, created_at FROM $table '
            'WHERE documentation_file_uuid = ? AND $target = ? '
            'AND deleted_at IS NULL',
            variables: <Variable<Object>>[
              Variable<Uint8List>(link.documentUuid.bytes),
              Variable<Uint8List>(link.targetId.bytes),
            ],
          )
          .get();
      for (final row in rows) {
        if (!removed.covers(link.key, row.readNullable<int>('created_at'))) {
          continue;
        }
        final uuid = Uuid.fromBytes(row.read<Uint8List>('uuid'));
        returned[uuid] = SilexgisHeldItem(
          section: SyncUploadSection.documentLinks,
          entityUuid: uuid,
          entityTable: table,
          reviewId: '',
          isRemovedThere: true,
        );
      }
    }
    return returned.values.toList(growable: false);
  }
}
