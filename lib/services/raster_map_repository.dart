import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/raster_map_picture_files.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';

class RasterMapRepository implements IRasterMapRepository {
  final AppDatabase _database;
  final CurrentUserService _currentUser;
  final ChangeLogger _logger;
  final Clock _clock;

  /// Removes a picture once no map names it any more; null leaves the files
  /// alone.
  final RasterMapPictureFiles? _pictures;
  final _log = AppLogger.of('RasterMapRepository');

  RasterMapRepository(
    this._database,
    this._currentUser,
    this._logger, {
    RasterMapPictureFiles? pictures,
    Clock clock = const SystemClock(),
  }) : _pictures = pictures,
       _clock = clock;

  @override
  Future<List<RasterMap>> getRasterMaps(Uuid caveUuid) async {
    try {
      return await (_database.select(_database.rasterMaps)
            ..where((rm) => rm.caveUuid.equalsValue(caveUuid))
            ..orderBy([(rm) => OrderingTerm.asc(rm.orderIndex)]))
          .get();
    } catch (e, st) {
      _log.severe('Failed to load raster maps', e, st);
      throw DbException('Failed to load raster maps', cause: e, stackTrace: st);
    }
  }

  @override
  Future<List<CavePlaceWithDefinition>>
  getCavePlacesWithDefinitionsForRasterMap(
    Uuid caveUuid,
    Uuid rasterMapUuid,
  ) async {
    try {
      return await _database.getCavePlacesWithDefinitionsForRasterMap(
        caveUuid,
        rasterMapUuid,
      );
    } catch (e, st) {
      _log.severe('Failed to load definitions', e, st);
      throw DbException('Failed to load definitions', cause: e, stackTrace: st);
    }
  }

  @override
  Future<void> addRasterMap(RasterMapsCompanion companion) async {
    try {
      final now = _clock.nowMs();
      final author = await _currentUser.currentOrSystem();
      final stamped = companion.copyWith(
        createdAt: Value(now),
        updatedAt: Value(now),
        createdByUserUuid: Value(author),
        lastModifiedByUserUuid: Value(author),
      );
      await _database.into(_database.rasterMaps).insert(stamped);
      if (stamped.uuid.present) {
        await _logger.logInsert('raster_maps', stamped.uuid.value);
      }
    } catch (e, st) {
      _log.severe('Failed to add raster map', e, st);
      throw DbException('Failed to add raster map', cause: e, stackTrace: st);
    }
  }

  @override
  Future<void> updateRasterMap(RasterMap rasterMap) async {
    try {
      final now = _clock.nowMs();
      final author = await _currentUser.currentOrSystem();
      final old =
          await (_database.select(_database.rasterMaps)
                ..where((rm) => rm.uuid.equalsValue(rasterMap.uuid))
                ..limit(1))
              .getSingleOrNull();
      // The row is replaced whole, and callers build the edited map afresh,
      // so the creation stamps are carried from the stored row rather than
      // trusted from [rasterMap].
      final updated = rasterMap.copyWith(
        createdAt: Value(old?.createdAt ?? rasterMap.createdAt),
        createdByUserUuid: Value(
          old?.createdByUserUuid ?? rasterMap.createdByUserUuid,
        ),
        updatedAt: Value(now),
        lastModifiedByUserUuid: Value(author),
      );
      await _database.update(_database.rasterMaps).replace(updated);
      if (old != null) {
        await _logger.logUpdate(
          'raster_maps',
          rasterMap.uuid,
          oldValues: {
            'title': old.title,
            'map_type': old.mapType,
            'file_name': old.fileName,
            'file_hash': old.fileHash,
            'file_size': old.fileSize,
            'cave_uuid': old.caveUuid,
            'cave_area_uuid': old.caveAreaUuid,
          },
          newValues: {
            'title': rasterMap.title,
            'map_type': rasterMap.mapType,
            'file_name': rasterMap.fileName,
            'file_hash': rasterMap.fileHash,
            'file_size': rasterMap.fileSize,
            'cave_uuid': rasterMap.caveUuid,
            'cave_area_uuid': rasterMap.caveAreaUuid,
          },
        );
        // The picture the map showed before, once the row names another.
        if (old.fileName != rasterMap.fileName) {
          await _pictures?.removeUnnamed(<String>[old.fileName]);
        }
      }
    } catch (e, st) {
      _log.severe('Failed to update raster map', e, st);
      throw DbException(
        'Failed to update raster map',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> deleteRasterMap(Uuid id) async {
    try {
      final old =
          await (_database.select(_database.rasterMaps)
                ..where((rm) => rm.uuid.equalsValue(id))
                ..limit(1))
              .getSingleOrNull();
      await (_database.delete(
        _database.rasterMaps,
      )..where((rm) => rm.uuid.equalsValue(id))).go();
      if (old != null) {
        await _logger.logDelete(
          'raster_maps',
          id,
          oldValues: {
            'title': old.title,
            'map_type': old.mapType,
            'file_name': old.fileName,
            'cave_uuid': old.caveUuid,
          },
        );
        // Only reached once the row is gone; a map of another type may still
        // show the same picture, which the check keeps.
        await _pictures?.removeUnnamed(<String>[old.fileName]);
      }
    } catch (e, st) {
      _log.severe('Failed to delete raster map', e, st);
      throw DbException(
        'Failed to delete raster map',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Persists a new display order for raster maps.
  ///
  /// [orderedIds] must contain the UUIDs of all maps for a cave in the desired
  /// order (index 0 = first). Each map's `order_index` is set to its position
  /// in the list.  Only the `order_index` and `updated_at` columns are touched.
  @override
  Future<void> updateRasterMapOrder(List<Uuid> orderedIds) async {
    try {
      final now = _clock.nowMs();
      await _database.transaction(() async {
        for (var i = 0; i < orderedIds.length; i++) {
          await (_database.update(
            _database.rasterMaps,
          )..where((rm) => rm.uuid.equalsValue(orderedIds[i]))).write(
            RasterMapsCompanion(orderIndex: Value(i), updatedAt: Value(now)),
          );
        }
      });
    } catch (e, st) {
      _log.severe('Failed to update raster map order', e, st);
      throw DbException(
        'Failed to update raster map order',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<Map<Uuid, int>> getRasterMapCountsByCave() async {
    try {
      final rows = await _database.select(_database.rasterMaps).get();
      final counts = <Uuid, int>{};
      for (final rm in rows) {
        counts[rm.caveUuid] = (counts[rm.caveUuid] ?? 0) + 1;
      }
      return counts;
    } catch (e, st) {
      _log.severe('Failed to count raster maps by cave', e, st);
      throw DbException(
        'Failed to count raster maps by cave',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<List<RasterMap>> findRasterMapsByTitleAndType({
    required Uuid caveUuid,
    required String title,
    required String mapType,
  }) async {
    try {
      return await (_database.select(_database.rasterMaps)..where(
            (rm) =>
                rm.caveUuid.equalsValue(caveUuid) &
                rm.title.equals(title) &
                rm.mapType.equals(mapType),
          ))
          .get();
    } catch (e, st) {
      _log.severe('Failed to find raster maps by title/type', e, st);
      throw DbException('Failed to find raster maps', cause: e, stackTrace: st);
    }
  }

  @override
  Future<List<RasterMap>> findRasterMapsByHash({
    required Uuid caveUuid,
    required String hash,
  }) async {
    try {
      return await (_database.select(_database.rasterMaps)..where(
            (rm) =>
                rm.caveUuid.equalsValue(caveUuid) & rm.fileHash.equals(hash),
          ))
          .get();
    } catch (e, st) {
      _log.severe('Failed to find raster maps by hash', e, st);
      throw DbException(
        'Failed to find raster maps by hash',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<bool> hasAnyRasterMaps() async {
    try {
      final row = await _database
          .customSelect(
            'SELECT COUNT(*) AS cnt FROM raster_maps WHERE deleted_at IS NULL',
          )
          .getSingle();
      return row.read<int>('cnt') > 0;
    } catch (e, st) {
      _log.severe('hasAnyRasterMaps failed', e, st);
      throw DbException('hasAnyRasterMaps failed', cause: e, stackTrace: st);
    }
  }
}
