import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:drift/drift.dart';
import 'package:speleoloc/services/cave_model/model_links_cleanup.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/delete_cascades.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_exceptions.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';

class CavePlaceRepository implements ICavePlaceRepository {
  final AppDatabase _database;
  final CurrentUserService _currentUser;
  final ChangeLogger _logger;
  final Clock _clock;
  final _log = AppLogger.of('CavePlaceRepository');

  CavePlaceRepository(
    this._database,
    this._currentUser,
    this._logger, {
    Clock clock = const SystemClock(),
  }) : _clock = clock;

  @override
  Future<List<CavePlace>> getCavePlaces(Uuid caveUuid) async {
    try {
      return await (_database.select(
        _database.cavePlaces,
      )..where((cp) => cp.caveUuid.equalsValue(caveUuid))).get();
    } catch (e, st) {
      _log.severe('Failed to load cave places', e, st);
      throw DbException('Failed to load cave places', cause: e, stackTrace: st);
    }
  }

  @override
  Stream<List<CavePlace>> watchCavePlaces(Uuid caveUuid) {
    return (_database.select(
      _database.cavePlaces,
    )..where((cp) => cp.caveUuid.equalsValue(caveUuid))).watch();
  }

  @override
  Future<void> addCavePlace(
    Uuid caveUuid,
    String title, {
    bool isEntrance = false,
    bool isMainEntrance = false,
  }) async {
    try {
      final now = _clock.nowMs();
      final author = await _currentUser.currentOrSystem();
      final newUuid = Uuid.v7();
      await _database
          .into(_database.cavePlaces)
          .insert(
            CavePlacesCompanion.insert(
              uuid: newUuid,
              title: title,
              caveUuid: caveUuid,
              isEntrance: Value(isEntrance ? 1 : 0),
              isMainEntrance: Value(isEntrance && isMainEntrance ? 1 : 0),
              createdAt: Value(now),
              updatedAt: Value(now),
              createdByUserUuid: Value(author),
              lastModifiedByUserUuid: Value(author),
            ),
          );
      await _logger.logInsert('cave_places', newUuid);
    } catch (e, st) {
      _log.severe('Failed to add cave place', e, st);
      throw DbException('Failed to add cave place', cause: e, stackTrace: st);
    }
  }

  @override
  Future<Uuid> addCavePlaceFromCompanion(CavePlacesCompanion companion) async {
    try {
      final now = _clock.nowMs();
      final author = await _currentUser.currentOrSystem();
      final newUuid = companion.uuid.present ? companion.uuid.value : Uuid.v7();
      final stamped = companion.copyWith(
        uuid: Value(newUuid),
        createdAt: companion.createdAt.present
            ? companion.createdAt
            : Value(now),
        updatedAt: companion.updatedAt.present
            ? companion.updatedAt
            : Value(now),
        createdByUserUuid: companion.createdByUserUuid.present
            ? companion.createdByUserUuid
            : Value(author),
        lastModifiedByUserUuid: companion.lastModifiedByUserUuid.present
            ? companion.lastModifiedByUserUuid
            : Value(author),
      );
      await _database.into(_database.cavePlaces).insert(stamped);
      await _logger.logInsert('cave_places', newUuid);
      return newUuid;
    } catch (e, st) {
      _log.severe('Failed to add cave place', e, st);
      throw DbException('Failed to add cave place', cause: e, stackTrace: st);
    }
  }

  @override
  Future<void> updateCavePlace(Uuid id, CavePlacesCompanion patch) async {
    try {
      await _database.transaction(() async {
        final old =
            await (_database.select(_database.cavePlaces)
                  ..where((cp) => cp.uuid.equalsValue(id))
                  ..limit(1))
                .getSingleOrNull();
        if (old == null) {
          throw DbException('Cave place $id not found');
        }
        final now = _clock.nowMs();
        final author = await _currentUser.currentOrSystem();
        final stamped = patch.copyWith(
          updatedAt: Value(now),
          lastModifiedByUserUuid: Value(author),
        );
        await (_database.update(
          _database.cavePlaces,
        )..where((cp) => cp.uuid.equalsValue(id))).write(stamped);

        // Build new values map only for fields the caller actually set.
        final newValues = <String, Object?>{};
        final oldValues = <String, Object?>{};
        void cmp<T>(String col, Value<T> v, T oldVal) {
          if (v.present) {
            newValues[col] = v.value;
            oldValues[col] = oldVal;
          }
        }

        cmp('title', patch.title, old.title);
        cmp('description', patch.description, old.description);
        cmp('depth_in_cave', patch.depthInCave, old.depthInCave);
        cmp(
          'place_code_identifier',
          patch.placeCodeIdentifier,
          old.placeCodeIdentifier,
        );
        cmp(
          'qr_code_resource_identifier',
          patch.qrCodeResourceIdentifier,
          old.qrCodeResourceIdentifier,
        );
        cmp('latitude', patch.latitude, old.latitude);
        cmp('longitude', patch.longitude, old.longitude);
        cmp('altitude', patch.altitude, old.altitude);
        cmp('cave_area_uuid', patch.caveAreaUuid, old.caveAreaUuid);
        cmp('cave_uuid', patch.caveUuid, old.caveUuid);
        cmp('is_entrance', patch.isEntrance, old.isEntrance);
        cmp('is_main_entrance', patch.isMainEntrance, old.isMainEntrance);

        await _logger.logUpdate(
          'cave_places',
          id,
          oldValues: oldValues,
          newValues: newValues,
        );
      });
    } catch (e, st) {
      _log.severe('Failed to update cave place', e, st);
      throw DbException(
        'Failed to update cave place',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> deleteCavePlace(Uuid id) => deleteCavePlaces([id]);

  @override
  Future<void> deleteCavePlaces(List<Uuid> ids) async {
    if (ids.isEmpty) return;
    try {
      await _database.transaction(() async {
        final olds = await (_database.select(
          _database.cavePlaces,
        )..where((cp) => cp.uuid.isInValues(ids))).get();

        // Captured before the physical delete so the tombstones carry the
        // identity peers need to remove the same rows on sync import.
        final beacons = await (_database.select(
          _database.cavePlaceBeacons,
        )..where((b) => b.cavePlaceUuid.isInValues(ids))).get();

        await deletePlaceMapDefinitions(_database, _logger, placeUuids: ids);
        await detachTripPointsFromPlaces(
          _database,
          _logger,
          placeUuids: ids,
          now: _clock.nowMs(),
          author: await _currentUser.currentOrSystem(),
        );
        await deleteGeofeatureLinks(
          _database,
          _logger,
          GeofeatureType.cavePlace,
          ids,
        );

        for (final id in ids) {
          await deleteModelLinks(_database, _logger, cavePlaceUuid: id);
        }

        // Unregistering a beacon is a soft delete, so both active and
        // already-unregistered rows still hold the FK into cave_places;
        // clear them all before removing the place rows.
        await (_database.delete(
          _database.cavePlaceBeacons,
        )..where((b) => b.cavePlaceUuid.isInValues(ids))).go();

        await (_database.delete(
          _database.cavePlaces,
        )..where((cp) => cp.uuid.isInValues(ids))).go();

        for (final b in beacons) {
          await _logger.logDelete(
            'cave_place_beacons',
            b.uuid,
            oldValues: {
              'cave_place_uuid': b.cavePlaceUuid.toString(),
              'proximity_uuid': b.proximityUuid,
              'major': b.major,
              'minor': b.minor,
            },
          );
        }

        for (final old in olds) {
          await _logger.logDelete(
            'cave_places',
            old.uuid,
            oldValues: {
              'title': old.title,
              'description': old.description,
              'cave_uuid': old.caveUuid,
              'cave_area_uuid': old.caveAreaUuid,
            },
          );
        }
      });
    } catch (e, st) {
      _log.severe('Failed to delete cave places', e, st);
      throw DbException(
        'Failed to delete cave place',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<CavePlace?> findById(Uuid id) async {
    try {
      return await (_database.select(
        _database.cavePlaces,
      )..where((cp) => cp.uuid.equalsValue(id))).getSingleOrNull();
    } catch (e, st) {
      _log.severe('Failed to find cave place', e, st);
      throw DbException('Failed to find cave place', cause: e, stackTrace: st);
    }
  }

  @override
  Future<CavePlace?> findCavePlaceByCode(String code, Uuid caveUuid) async {
    try {
      final results =
          await (_database.select(_database.cavePlaces)..where(
                (cp) =>
                    (cp.placeCodeIdentifier.equals(code) |
                        cp.qrCodeResourceIdentifier.equals(code)) &
                    cp.caveUuid.equalsValue(caveUuid),
              ))
              .get();
      return results.firstOrNull;
    } catch (e, st) {
      _log.severe('Failed to find cave place by code', e, st);
      throw DbException(
        'Failed to find cave place by code',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<CavePlace?> findCavePlaceByTitle(Uuid caveUuid, String title) async {
    try {
      // A title is unique per cave area, so places in different areas of
      // one cave may share it.
      final rows =
          await (_database.select(_database.cavePlaces)
                ..where(
                  (cp) =>
                      cp.caveUuid.equalsValue(caveUuid) &
                      cp.title.equals(title),
                )
                ..orderBy([(cp) => OrderingTerm.asc(cp.uuid)])
                ..limit(1))
              .get();
      return rows.firstOrNull;
    } catch (e, st) {
      _log.severe('Failed to find cave place by title', e, st);
      throw DbException(
        'Failed to find cave place by title',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<CavePlace?> findTitleHolder(
    Uuid caveUuid,
    String title, {
    Uuid? caveAreaUuid,
    Uuid? excludeUuid,
  }) async {
    try {
      return await (_database.select(_database.cavePlaces)
            ..where((cp) {
              var match =
                  cp.caveUuid.equalsValue(caveUuid) & cp.title.equals(title);
              match &= caveAreaUuid == null
                  ? cp.caveAreaUuid.isNull()
                  : cp.caveAreaUuid.equalsValue(caveAreaUuid);
              if (excludeUuid != null) {
                match &= cp.uuid.equalsValue(excludeUuid).not();
              }
              return match;
            })
            ..limit(1))
          .getSingleOrNull();
    } catch (e, st) {
      _log.severe('Failed to look up a cave place title', e, st);
      throw DbException(
        'Failed to look up a cave place title',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<List<CavePlace>> findByIds(Iterable<Uuid> uuids) async {
    final ids = uuids.toList(growable: false);
    if (ids.isEmpty) return const <CavePlace>[];
    try {
      return await (_database.select(
        _database.cavePlaces,
      )..where((cp) => cp.uuid.isInValues(ids))).get();
    } catch (e, st) {
      _log.severe('Failed to find cave places by ids', e, st);
      throw DbException(
        'Failed to find cave places by ids',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<List<CavePlace>> findByPlaceCodeIdentifier(
    String code, {
    Uuid? caveUuid,
    Uuid? excludeUuid,
  }) async {
    try {
      return await (_database.select(_database.cavePlaces)..where(
            (cp) =>
                (caveUuid != null
                    ? cp.caveUuid.equalsValue(caveUuid)
                    : const Constant(true)) &
                cp.placeCodeIdentifier.equals(code) &
                (excludeUuid != null
                    ? cp.uuid.equalsValue(excludeUuid).not()
                    : const Constant(true)),
          ))
          .get();
    } catch (e, st) {
      _log.severe('Failed to find cave places by PCI', e, st);
      throw DbException(
        'Failed to find cave places by PCI',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<List<CavePlace>> findByQrCodeResourceIdentifier(
    String code, {
    Uuid? excludeUuid,
  }) async {
    try {
      return await (_database.select(_database.cavePlaces)..where(
            (cp) =>
                cp.qrCodeResourceIdentifier.equals(code) &
                (excludeUuid != null
                    ? cp.uuid.equalsValue(excludeUuid).not()
                    : const Constant(true)),
          ))
          .get();
    } catch (e, st) {
      _log.severe('Failed to find cave places by QCRI', e, st);
      throw DbException(
        'Failed to find cave places by QCRI',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<List<CavePlace>> findEntrances(
    Uuid caveUuid, {
    bool mainOnly = false,
    Uuid? excludeUuid,
  }) async {
    try {
      return await (_database.select(_database.cavePlaces)..where((cp) {
            final sameCave = cp.caveUuid.equalsValue(caveUuid);
            final flag = mainOnly
                ? cp.isMainEntrance.equals(1)
                : cp.isEntrance.equals(1);
            final notExcluded = excludeUuid != null
                ? cp.uuid.equalsValue(excludeUuid).not()
                : const Constant(true);
            return sameCave & flag & notExcluded;
          }))
          .get();
    } catch (e, st) {
      _log.severe('Failed to find entrances', e, st);
      throw DbException('Failed to find entrances', cause: e, stackTrace: st);
    }
  }

  @override
  Future<List<CavePlace>> getCavePlacesWithCoordinates() async {
    try {
      return await (_database.select(_database.cavePlaces)
            ..where((cp) => cp.latitude.isNotNull() & cp.longitude.isNotNull()))
          .get();
    } catch (e, st) {
      _log.severe('Failed to load cave places with coordinates', e, st);
      throw DbException(
        'Failed to load cave places with coordinates',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<Map<Uuid, int>> getEntranceCountsByCave() async {
    try {
      final rows = await _database
          .customSelect(
            'SELECT cave_uuid, COUNT(*) AS cnt FROM cave_places '
            'WHERE is_entrance = 1 OR is_main_entrance = 1 '
            'GROUP BY cave_uuid',
          )
          .get();
      return {
        for (final row in rows)
          Uuid.fromBytes(row.data['cave_uuid'] as List<int>):
              row.data['cnt'] as int,
      };
    } catch (e, st) {
      _log.severe('Failed to count entrances by cave', e, st);
      throw DbException(
        'Failed to count entrances by cave',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<Map<Uuid, int>> getCavePlaceCountsByCave() async {
    try {
      final rows = await _database
          .customSelect(
            'SELECT cave_uuid, COUNT(*) AS cnt FROM cave_places GROUP BY cave_uuid',
          )
          .get();
      return {
        for (final row in rows)
          Uuid.fromBytes(row.data['cave_uuid'] as List<int>):
              row.data['cnt'] as int,
      };
    } catch (e, st) {
      _log.severe('Failed to count cave places by cave', e, st);
      throw DbException(
        'Failed to count cave places by cave',
        cause: e,
        stackTrace: st,
      );
    }
  }
}
