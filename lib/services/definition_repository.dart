import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';

/// Repository for [CavePlaceToRasterMapDefinition] — querying and persisting
/// the image-space coordinates that link a cave place to a raster map.
class DefinitionRepository implements IDefinitionRepository {
  final AppDatabase _database;
  final CurrentUserService _currentUser;
  final ChangeLogger _logger;
  final Clock _clock;
  final _log = AppLogger.of('DefinitionRepository');

  DefinitionRepository(
    this._database,
    this._currentUser,
    this._logger, {
    Clock clock = const SystemClock(),
  }) : _clock = clock;

  @override
  Future<CavePlaceToRasterMapDefinition?> findDefinition(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
  ) async {
    try {
      return await _database.getDefinition(cavePlaceUuid, rasterMapUuid);
    } catch (e, st) {
      _log.severe('findDefinition error', e, st);
      throw DbException('Failed to find definition', cause: e, stackTrace: st);
    }
  }

  @override
  Future<Set<Uuid>> mapUuidsPinning(Uuid cavePlaceUuid) async {
    try {
      final rows = await (_database.select(
        _database.cavePlaceToRasterMapDefinitions,
      )..where((d) => d.cavePlaceUuid.equalsValue(cavePlaceUuid))).get();
      return {for (final row in rows) row.rasterMapUuid};
    } catch (e, st) {
      _log.severe('mapUuidsPinning error', e, st);
      throw DbException(
        'Failed to load the maps pinning a place',
        cause: e,
        stackTrace: st,
      );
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
      _log.severe('getCavePlacesWithDefinitionsForRasterMap error', e, st);
      throw DbException(
        'Failed to load cave-place definitions',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Upsert a definition. Returns the persisted [CavePlaceToRasterMapDefinition].
  ///
  /// Wrapped in a transaction to prevent duplicate inserts from concurrent
  /// saves for the same (cavePlaceUuid, rasterMapUuid) pair.
  @override
  Future<CavePlaceToRasterMapDefinition> saveDefinition(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
    double imageX,
    double imageY,
  ) async {
    try {
      return await _database.transaction(() async {
        final now = _clock.nowMs();
        final author = await _currentUser.currentOrSystem();
        final existing = await findDefinition(cavePlaceUuid, rasterMapUuid);
        if (existing != null) {
          await (_database.update(
            _database.cavePlaceToRasterMapDefinitions,
          )..where((d) => d.uuid.equalsValue(existing.uuid))).write(
            CavePlaceToRasterMapDefinitionsCompanion(
              xCoordinate: Value(imageX.toInt()),
              yCoordinate: Value(imageY.toInt()),
              updatedAt: Value(now),
              lastModifiedByUserUuid: Value(author),
            ),
          );
          await _logger.logUpdate(
            'cave_place_to_raster_map_definitions',
            existing.uuid,
            oldValues: {
              'x_coordinate': existing.xCoordinate,
              'y_coordinate': existing.yCoordinate,
            },
            newValues: {
              'x_coordinate': imageX.toInt(),
              'y_coordinate': imageY.toInt(),
            },
          );
          return (await findDefinition(cavePlaceUuid, rasterMapUuid))!;
        } else {
          final newUuid = Uuid.v7();
          final companion = CavePlaceToRasterMapDefinitionsCompanion.insert(
            uuid: newUuid,
            xCoordinate: Value(imageX.toInt()),
            yCoordinate: Value(imageY.toInt()),
            cavePlaceUuid: cavePlaceUuid,
            rasterMapUuid: rasterMapUuid,
            createdAt: Value(now),
            updatedAt: Value(now),
            createdByUserUuid: Value(author),
            lastModifiedByUserUuid: Value(author),
          );
          await _database
              .into(_database.cavePlaceToRasterMapDefinitions)
              .insert(companion);
          await _logger.logInsert(
            'cave_place_to_raster_map_definitions',
            newUuid,
          );
          return (await findDefinition(cavePlaceUuid, rasterMapUuid))!;
        }
      });
    } catch (e, st) {
      _log.severe('saveDefinition error', e, st);
      throw DbException('Failed to save definition', cause: e, stackTrace: st);
    }
  }

  /// Delete the definition that links [cavePlaceUuid] to [rasterMapUuid].
  /// Returns `true` when a row was actually deleted.
  @override
  Future<bool> deleteDefinition(Uuid cavePlaceUuid, Uuid rasterMapUuid) async {
    try {
      final old =
          await (_database.select(_database.cavePlaceToRasterMapDefinitions)
                ..where(
                  (d) =>
                      d.cavePlaceUuid.equalsValue(cavePlaceUuid) &
                      d.rasterMapUuid.equalsValue(rasterMapUuid),
                )
                ..limit(1))
              .getSingleOrNull();
      final rows =
          await (_database.delete(_database.cavePlaceToRasterMapDefinitions)
                ..where(
                  (d) =>
                      d.cavePlaceUuid.equalsValue(cavePlaceUuid) &
                      d.rasterMapUuid.equalsValue(rasterMapUuid),
                ))
              .go();
      if (rows > 0 && old != null) {
        await _logger.logDelete(
          'cave_place_to_raster_map_definitions',
          old.uuid,
          oldValues: {
            'cave_place_uuid': old.cavePlaceUuid,
            'raster_map_uuid': old.rasterMapUuid,
            'x_coordinate': old.xCoordinate,
            'y_coordinate': old.yCoordinate,
          },
        );
      }
      return rows > 0;
    } catch (e, st) {
      _log.severe('deleteDefinition error', e, st);
      throw DbException(
        'Failed to delete definition',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> restoreDefinition(CavePlaceToRasterMapDefinition earlier) async {
    try {
      await _database.transaction(() async {
        final now = _clock.nowMs();
        final author = await _currentUser.currentOrSystem();
        final existing = await findDefinition(
          earlier.cavePlaceUuid,
          earlier.rasterMapUuid,
        );
        if (existing == null) {
          // Stamped now, not as it was: a peer keeps a record that returned
          // only when it is newer than the deletion it heard of.
          await _database
              .into(_database.cavePlaceToRasterMapDefinitions)
              .insert(
                earlier.copyWith(
                  updatedAt: Value(now),
                  lastModifiedByUserUuid: Value(author),
                ),
              );
          await _logger.logInsert(
            'cave_place_to_raster_map_definitions',
            earlier.uuid,
          );
          return;
        }
        await (_database.update(
          _database.cavePlaceToRasterMapDefinitions,
        )..where((d) => d.uuid.equalsValue(existing.uuid))).write(
          CavePlaceToRasterMapDefinitionsCompanion(
            xCoordinate: Value(earlier.xCoordinate),
            yCoordinate: Value(earlier.yCoordinate),
            updatedAt: Value(now),
            lastModifiedByUserUuid: Value(author),
          ),
        );
        await _logger.logUpdate(
          'cave_place_to_raster_map_definitions',
          existing.uuid,
          oldValues: {
            'x_coordinate': existing.xCoordinate,
            'y_coordinate': existing.yCoordinate,
          },
          newValues: {
            'x_coordinate': earlier.xCoordinate,
            'y_coordinate': earlier.yCoordinate,
          },
        );
      });
    } catch (e, st) {
      _log.severe('restoreDefinition error', e, st);
      throw DbException(
        'Failed to restore definition',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Stream<void> watchDefinitionChanges() => _database.tableUpdates(
    TableUpdateQuery.onTable(_database.cavePlaceToRasterMapDefinitions),
  );

  @override
  Future<int> countDefinitionsForRasterMap(Uuid rasterMapUuid) async {
    try {
      final rows = await (_database.select(
        _database.cavePlaceToRasterMapDefinitions,
      )..where((d) => d.rasterMapUuid.equalsValue(rasterMapUuid))).get();
      return rows.length;
    } catch (e, st) {
      _log.severe('countDefinitionsForRasterMap error', e, st);
      throw DbException(
        'Failed to count definitions',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<int> deleteAllDefinitionsForRasterMap(Uuid rasterMapUuid) async {
    try {
      final all = await (_database.select(
        _database.cavePlaceToRasterMapDefinitions,
      )..where((d) => d.rasterMapUuid.equalsValue(rasterMapUuid))).get();
      final count = await (_database.delete(
        _database.cavePlaceToRasterMapDefinitions,
      )..where((d) => d.rasterMapUuid.equalsValue(rasterMapUuid))).go();
      for (final row in all) {
        await _logger.logDelete(
          'cave_place_to_raster_map_definitions',
          row.uuid,
          oldValues: {
            'cave_place_uuid': row.cavePlaceUuid,
            'raster_map_uuid': row.rasterMapUuid,
            'x_coordinate': row.xCoordinate,
            'y_coordinate': row.yCoordinate,
          },
        );
      }
      return count;
    } catch (e, st) {
      _log.severe('deleteAllDefinitionsForRasterMap error', e, st);
      throw DbException(
        'Failed to delete all definitions for raster map',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// All or nothing: a picture with half its points moved would be wrong in
  /// a way no later look at the map could tell apart.
  @override
  Future<int> scaleDefinitionsForRasterMap(
    Uuid rasterMapUuid, {
    required double scaleX,
    required double scaleY,
  }) async {
    try {
      return await _database.transaction(() async {
        final now = _clock.nowMs();
        final author = await _currentUser.currentOrSystem();
        final rows = await (_database.select(
          _database.cavePlaceToRasterMapDefinitions,
        )..where((d) => d.rasterMapUuid.equalsValue(rasterMapUuid))).get();
        var moved = 0;
        for (final row in rows) {
          final (x, y) = (row.xCoordinate, row.yCoordinate);
          if (x == null || y == null) continue;
          final newX = (x * scaleX).round();
          final newY = (y * scaleY).round();
          if (newX == x && newY == y) continue;
          await (_database.update(
            _database.cavePlaceToRasterMapDefinitions,
          )..where((d) => d.uuid.equalsValue(row.uuid))).write(
            CavePlaceToRasterMapDefinitionsCompanion(
              xCoordinate: Value(newX),
              yCoordinate: Value(newY),
              updatedAt: Value(now),
              lastModifiedByUserUuid: Value(author),
            ),
          );
          await _logger.logUpdate(
            'cave_place_to_raster_map_definitions',
            row.uuid,
            oldValues: {'x_coordinate': x, 'y_coordinate': y},
            newValues: {'x_coordinate': newX, 'y_coordinate': newY},
          );
          moved++;
        }
        return moved;
      });
    } catch (e, st) {
      _log.severe('scaleDefinitionsForRasterMap error', e, st);
      throw DbException('Failed to move the points', cause: e, stackTrace: st);
    }
  }

  @override
  Future<List<CavePlaceToRasterMapDefinition>> getDefinitionsForRasterMaps(
    Iterable<Uuid> rasterMapUuids,
  ) async {
    final ids = rasterMapUuids.toList(growable: false);
    if (ids.isEmpty) return const <CavePlaceToRasterMapDefinition>[];
    try {
      return await (_database.select(
        _database.cavePlaceToRasterMapDefinitions,
      )..where((d) => d.rasterMapUuid.isInValues(ids))).get();
    } catch (e, st) {
      _log.severe('getDefinitionsForRasterMaps error', e, st);
      throw DbException(
        'Failed to load definitions for raster maps',
        cause: e,
        stackTrace: st,
      );
    }
  }
}
