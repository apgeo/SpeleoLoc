import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/model/sync_feature_row.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_address.dart';
import 'package:speleoloc/services/sync/sync_serializer.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Stores what each SilexGIS installation says about the position of the
/// caves, areas and places on this phone: guarded or not.
///
/// The mark only ever comes from an installation, straight from its download
/// or by way of another phone's archive. Nothing here is an edit: it is not
/// change-logged and it is never sent back.
class LocationProtectionRepository {
  LocationProtectionRepository(this._db);

  final AppDatabase _db;
  static const _serializer = SyncValueSerializer();
  static final _log = AppLogger.of('LocationProtectionRepository');

  /// The key the installation of [profileUuid] has on every phone.
  ///
  /// A profile that is no longer listed has no address to go by; its own
  /// identifier then keeps its marks apart from any installation's.
  Future<String> serverKeyOf(String profileUuid) async {
    final row =
        await (_db.select(_db.configurations)
              ..where((t) => t.title.equals(ConfigKey.silexgisProfiles)))
            .getSingleOrNull();
    final address = _addressOf(profileUuid, row?.value);
    return sha256
        .convert(
          utf8.encode(
            address == null
                ? profileUuid
                : SilexgisServerAddress.identityOf(address),
          ),
        )
        .toString();
  }

  static String? _addressOf(String profileUuid, String? stored) {
    if (stored == null || stored.isEmpty) return null;
    try {
      final decoded = jsonDecode(stored);
      if (decoded is! List) return null;
      for (final entry in decoded.whereType<Map<String, Object?>>()) {
        final profile = SilexgisProfile.fromJson(entry);
        if (profile.profileUuid == profileUuid) return profile.baseUrl;
      }
    } on Exception catch (e, st) {
      _log.warning('the stored SilexGIS profiles could not be read', e, st);
    }
    return null;
  }

  /// Records what the installation just said about [rows]. Its own word, read
  /// now, replaces whatever is stored for it, in both directions.
  Future<void> storeServed(
    String serverKey,
    Map<Uuid, SyncFeatureRow> rows,
  ) async {
    if (rows.isEmpty) return;
    await _db.batch((batch) {
      batch.insertAllOnConflictUpdate(_db.locationProtection, [
        for (final MapEntry(key: uuid, value: row) in rows.entries)
          LocationProtectionCompanion.insert(
            entityUuid: uuid,
            serverKey: serverKey,
            isProtected: row.protectedEffective,
            serverUpdatedAt:
                DateTime.tryParse(row.updatedAt)?.microsecondsSinceEpoch ?? 0,
          ),
      ]);
    });
  }

  /// Forgets what the installation said about [uuids], which it no longer
  /// has.
  Future<void> forget(String serverKey, Iterable<Uuid> uuids) async {
    for (final uuid in uuids) {
      await (_db.delete(_db.locationProtection)..where(
            (t) =>
                t.entityUuid.equalsValue(uuid) & t.serverKey.equals(serverKey),
          ))
          .go();
    }
  }

  /// Hands what is known of [from] on to [into], which takes its place. Where
  /// an installation has spoken about [into] itself, that stands.
  Future<void> move(Uuid from, Uuid into) async {
    await _db.customUpdate(
      'UPDATE OR IGNORE location_protection SET entity_uuid = ? '
      'WHERE entity_uuid = ?',
      variables: [
        Variable<Uint8List>(into.bytes),
        Variable<Uint8List>(from.bytes),
      ],
      updates: {_db.locationProtection},
      updateKind: UpdateKind.update,
    );
    await (_db.delete(
      _db.locationProtection,
    )..where((t) => t.entityUuid.equalsValue(from))).go();
  }

  /// The marks of every record on this phone, in the JSON shape an archive
  /// carries. A mark that outlived its record stays behind.
  Future<List<Map<String, dynamic>>> dump() async {
    final here = <Uuid>{
      for (final row
          in await _db
              .customSelect(
                'SELECT uuid FROM surface_areas UNION SELECT uuid FROM caves '
                'UNION SELECT uuid FROM cave_areas '
                'UNION SELECT uuid FROM cave_places',
              )
              .get())
        Uuid.fromBytes(row.read<Uint8List>('uuid')),
    };
    return [
      for (final mark in await _db.select(_db.locationProtection).get())
        if (here.contains(mark.entityUuid))
          mark.toJson(serializer: _serializer),
    ];
  }

  /// Takes in the marks another phone sent, as [dump] shapes them.
  ///
  /// Of two entries of one installation the one it made later stands, and at
  /// the same stamp the one that says guarded: a warning too many costs less
  /// than one that never came. A mark whose record is not here is kept too,
  /// as the record may be waiting for a decision.
  Future<void> mergeReceived(List<Map<String, dynamic>> rows) async {
    final marks = <LocationProtectionData>[];
    for (final row in rows) {
      try {
        marks.add(
          LocationProtectionData.fromJson(row, serializer: _serializer),
        );
      } on Object catch (e) {
        // An entry this app cannot read must not cost the import.
        _log.warning('skipping an unreadable protection mark: $e');
      }
    }
    if (marks.isEmpty) return;
    // The comparison is the database's: a whole register's marks come with
    // every archive, and reading each one first takes seconds.
    await _db.batch((batch) {
      batch.insertAll(
        _db.locationProtection,
        marks,
        onConflict:
            DoUpdate<LocationProtection, LocationProtectionData>.withExcluded(
              (_, received) => LocationProtectionCompanion.custom(
                isProtected: received.isProtected,
                serverUpdatedAt: received.serverUpdatedAt,
              ),
              where: (known, received) =>
                  received.serverUpdatedAt.isBiggerThan(known.serverUpdatedAt) |
                  (received.serverUpdatedAt.equalsExp(known.serverUpdatedAt) &
                      received.isProtected &
                      known.isProtected.not()),
            ),
      );
    });
  }
}
