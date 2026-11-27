import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_model/model_links_cleanup.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';

/// Thin wrapper around the documentation-file helpers that currently live
/// on [AppDatabase].
///
/// Created as part of PR 2 so screens (document editors, documentation
/// list pages) can stop importing the global `appDatabase` symbol just to
/// build a [DocumentationGeofeatureLink]. The body simply delegates to
/// the existing helper to keep behaviour byte-identical; bigger
/// migrations of the write paths will land in later PR-2 slices.
class DocumentationRepository implements IDocumentationRepository {
  DocumentationRepository(
    this._database,
    this._logger,
    this._currentUser, {
    Clock clock = const SystemClock(),
  }) : _clock = clock;

  final AppDatabase _database;
  final ChangeLogger _logger;
  final CurrentUserService _currentUser;
  final Clock _clock;
  final _log = AppLogger.of('DocumentationRepository');

  @override
  Future<DocumentationGeofeatureLink?> getDocumentationParentLink({
    Uuid? caveUuid,
    Uuid? cavePlaceUuid,
    Uuid? caveAreaUuid,
  }) async {
    try {
      return await _database.getDocumentationParentLink(
        caveUuid: caveUuid,
        cavePlaceUuid: cavePlaceUuid,
        caveAreaUuid: caveAreaUuid,
      );
    } catch (e, st) {
      _log.severe('getDocumentationParentLink failed', e, st);
      rethrow;
    }
  }

  @override
  Future<DocumentationFile?> findById(Uuid uuid) async {
    return (_database.select(
      _database.documentationFiles,
    )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
  }

  @override
  Future<List<DocumentationFile>> findDuplicates({
    required int fileSize,
    required String fileHash,
  }) async {
    return (_database.select(_database.documentationFiles)..where(
          (t) => t.fileSize.equals(fileSize) & t.fileHash.equals(fileHash),
        ))
        .get();
  }

  @override
  Future<Uuid> insertDocumentationFile({
    required DocumentationFilesCompanion companion,
    DocumentationGeofeatureLink? parentLink,
  }) async {
    try {
      // Every new file records who made it, whichever screen or service
      // inserted it; a caller that already knows the author keeps its value.
      final stamped = companion.createdByUserUuid.present
          ? companion
          : companion.copyWith(
              createdByUserUuid: Value(await _currentUser.currentOrSystem()),
            );
      return await _database.insertDocumentationFile(
        companion: stamped,
        parentLink: parentLink,
      );
    } catch (e, st) {
      _log.severe('insertDocumentationFile failed', e, st);
      rethrow;
    }
  }

  @override
  Future<void> updateDocumentationFile({
    required Uuid uuid,
    required DocumentationFilesCompanion companion,
  }) async {
    try {
      await _database.updateDocumentationFile(uuid: uuid, companion: companion);
    } catch (e, st) {
      _log.severe('updateDocumentationFile failed', e, st);
      rethrow;
    }
  }

  @override
  Future<bool> renameDocumentationFile({
    required Uuid uuid,
    required String title,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty ||
        trimmed.runes.length > IDocumentationRepository.maxTitleLength) {
      throw ArgumentError.value(title, 'title');
    }
    try {
      return await _database.transaction(() async {
        final old = await findById(uuid);
        if (old == null || old.title == trimmed) return false;
        // The new updated_at is what makes both syncs see an edit: archive
        // merge keeps the newer row, and a SilexGIS upload sends a row whose
        // stamp no longer agrees with the one the server last acknowledged.
        await _database.updateDocumentationFile(
          uuid: uuid,
          companion: DocumentationFilesCompanion(
            title: Value(trimmed),
            updatedAt: Value(_clock.nowMs()),
            lastModifiedByUserUuid: Value(await _currentUser.currentOrSystem()),
          ),
        );
        await _logger.logUpdate(
          'documentation_files',
          uuid,
          oldValues: {'title': old.title},
          newValues: {'title': trimmed},
        );
        return true;
      });
    } catch (e, st) {
      _log.severe('renameDocumentationFile failed', e, st);
      rethrow;
    }
  }

  @override
  Future<void> replaceDocumentationFile(DocumentationFile updated) async {
    try {
      await _database.update(_database.documentationFiles).replace(updated);
    } catch (e, st) {
      _log.severe('replaceDocumentationFile failed', e, st);
      rethrow;
    }
  }

  @override
  Future<List<DocumentationFile>> getDocumentationFiles({
    DocumentationGeofeatureLink? parentLink,
  }) async {
    try {
      return await _database.getDocumentationFiles(parentLink: parentLink);
    } catch (e, st) {
      _log.severe('getDocumentationFiles failed', e, st);
      rethrow;
    }
  }

  @override
  Future<Map<Uuid, List<DocumentationFile>>> documentationFilesByGeofeature(
    GeofeatureType type,
    Iterable<Uuid> geofeatureUuids,
  ) async {
    final wanted = geofeatureUuids.toSet().toList(growable: false);
    if (wanted.isEmpty) return const <Uuid, List<DocumentationFile>>{};
    final links = _database.documentationFilesToGeofeatures;
    final files = _database.documentationFiles;
    try {
      final rows =
          await (_database.select(links).join(<Join>[
                  innerJoin(
                    files,
                    files.uuid.equalsExp(links.documentationFileUuid),
                  ),
                ])
                ..where(
                  links.geofeatureType.equals(type.dbValue) &
                      links.geofeatureUuid.isInValues(wanted),
                )
                // The order one geofeature's own read gives.
                ..orderBy(<OrderingTerm>[OrderingTerm.asc(files.rowId)]))
              .get();
      final byGeofeature = <Uuid, List<DocumentationFile>>{};
      for (final row in rows) {
        final owner = row.readTable(links).geofeatureUuid;
        if (owner == null) continue;
        final file = row.readTable(files);
        final list = byGeofeature.putIfAbsent(
          owner,
          () => <DocumentationFile>[],
        );
        // A file linked twice to one geofeature is listed once, as there.
        if (list.every((f) => f.uuid != file.uuid)) list.add(file);
      }
      return byGeofeature;
    } catch (e, st) {
      _log.severe('documentationFilesByGeofeature failed', e, st);
      rethrow;
    }
  }

  @override
  Future<void> deleteDocumentationFile(Uuid uuid) async {
    try {
      await _database.transaction(() async {
        // Snapshot the rows the cascade will remove, then log a tombstone
        // for every one of them: sync propagates deletes per-uuid via
        // change_log, so a missing link tombstone leaves orphaned rows on
        // peers (and fails their deferred-FK check on import).
        final file = await findById(uuid);
        final geoLinks = await (_database.select(
          _database.documentationFilesToGeofeatures,
        )..where((t) => t.documentationFileUuid.equalsValue(uuid))).get();
        final tripLinks = await (_database.select(
          _database.documentationFilesToCaveTrips,
        )..where((t) => t.documentationFileUuid.equalsValue(uuid))).get();
        final pointLinks = await (_database.select(
          _database.documentationFilesToCaveTripPoints,
        )..where((t) => t.documentationFileUuid.equalsValue(uuid))).get();

        await deleteModelLinks(_database, _logger, documentationFileUuid: uuid);
        await _database.deleteDocumentationFileByUuid(uuid);

        if (file != null) {
          await _logger.logDelete(
            'documentation_files',
            uuid,
            oldValues: {'title': file.title, 'file_name': file.fileName},
          );
        }
        for (final l in geoLinks) {
          await _logger.logDelete(
            'documentation_files_to_geofeatures',
            l.uuid,
            oldValues: {
              'documentation_file_uuid': l.documentationFileUuid,
              'geofeature_uuid': l.geofeatureUuid,
              'geofeature_type': l.geofeatureType,
            },
          );
        }
        for (final l in tripLinks) {
          await _logger.logDelete(
            'documentation_files_to_cave_trips',
            l.uuid,
            oldValues: {
              'documentation_file_uuid': l.documentationFileUuid,
              'cave_trip_uuid': l.caveTripUuid,
            },
          );
        }
        for (final l in pointLinks) {
          await _logger.logDelete(
            'documentation_files_to_cave_trip_points',
            l.uuid,
            oldValues: {
              'documentation_file_uuid': l.documentationFileUuid,
              'cave_trip_point_uuid': l.caveTripPointUuid,
            },
          );
        }
      });
    } catch (e, st) {
      _log.severe('deleteDocumentationFile failed', e, st);
      rethrow;
    }
  }

  @override
  Future<bool> hasAnyDocumentationFiles() async {
    try {
      final row =
          await (_database.select(_database.documentationFiles)
                ..where((t) => t.deletedAt.isNull())
                ..limit(1))
              .getSingleOrNull();
      return row != null;
    } catch (e, st) {
      _log.severe('hasAnyDocumentationFiles failed', e, st);
      rethrow;
    }
  }

  @override
  Future<List<DocumentationGeofeatureLink>> geofeatureLinksOf(
    Uuid documentationFileUuid,
  ) async {
    final rows =
        await (_database.select(_database.documentationFilesToGeofeatures)
              ..where(
                (t) =>
                    t.documentationFileUuid.equalsValue(documentationFileUuid),
              ))
            .get();
    return [
      for (final r in rows)
        if ((GeofeatureType.fromDbValue(r.geofeatureType), r.geofeatureUuid)
            case (final type?, final uuid?))
          DocumentationGeofeatureLink(type: type, geofeatureUuid: uuid),
    ];
  }
}
