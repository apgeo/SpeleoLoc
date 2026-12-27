import 'package:speleoloc/data/source/database/app_database.dart';

/// The names this phone holds for places a scan or a pin points at, so a
/// comparison names a place rather than showing its identifier.
class SilexgisPlaceTitles {
  const SilexgisPlaceTitles(this._db);

  final AppDatabase _db;

  /// The titles of those of [ids] this phone holds, by lowercase identifier.
  Future<Map<String, String>> of(Iterable<Object?> ids) async {
    final uuids = <Uuid>[
      for (final id in ids)
        if (id is String)
          if (Uuid.tryParse(id) case final Uuid uuid) uuid,
    ];
    if (uuids.isEmpty) return const <String, String>{};
    final places = await (_db.select(
      _db.cavePlaces,
    )..where((t) => t.uuid.isInValues(uuids))).get();
    return <String, String>{
      for (final place in places)
        place.uuid.toString().toLowerCase(): place.title,
    };
  }
}
