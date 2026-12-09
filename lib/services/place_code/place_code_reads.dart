import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';

/// The reads a place-code strategy allocates codes from.
///
/// One place is coded against the database; a batch is coded against rows
/// it loaded once and keeps current as it assigns codes. Both go through the
/// same allocation code, so a batch assigns exactly what coding the places
/// one at a time would.
abstract interface class PlaceCodeReads {
  Future<Cave?> cave(Uuid caveUuid);

  Future<List<Cave>> allCaves();

  /// The `general_area_identifier` of every surface area, by uuid.
  Future<Map<Uuid, String?>> areaIdentifiers();

  /// The `general_area_identifier` of one surface area; null when the area
  /// or its identifier is missing.
  Future<String?> areaIdentifier(Uuid surfaceAreaUuid);

  /// PCIs held by places of [caveUuid] other than [except]. Places without a
  /// PCI are left out.
  Future<List<String>> pcisInCave(Uuid caveUuid, {required Uuid except});

  /// PCIs held by places of every cave in [surfaceAreaUuid] other than
  /// [except]. Places without a PCI are left out.
  Future<List<String>> pcisInArea(Uuid surfaceAreaUuid, {required Uuid except});

  /// Non-empty PCIs starting with [prefix], held by places other than
  /// [except].
  Future<List<String>> pcisStartingWith(String prefix, {required Uuid except});

  /// Whether a place other than [except] holds [pci]; only places of
  /// [caveUuid] count when it is given.
  Future<bool> pciTaken(String pci, {required Uuid except, Uuid? caveUuid});
}

/// [PlaceCodeReads] answered by queries, for coding a single place.
class DatabasePlaceCodeReads implements PlaceCodeReads {
  final AppDatabase _db;

  const DatabasePlaceCodeReads(this._db);

  @override
  Future<Cave?> cave(Uuid caveUuid) =>
      (_db.select(_db.caves)
            ..where((c) => c.uuid.equalsValue(caveUuid))
            ..limit(1))
          .getSingleOrNull();

  @override
  Future<List<Cave>> allCaves() => _db.select(_db.caves).get();

  @override
  Future<Map<Uuid, String?>> areaIdentifiers() async {
    final areas = await _db.select(_db.surfaceAreas).get();
    return {for (final a in areas) a.uuid: a.generalAreaIdentifier};
  }

  @override
  Future<String?> areaIdentifier(Uuid surfaceAreaUuid) async {
    final area =
        await (_db.select(_db.surfaceAreas)
              ..where((a) => a.uuid.equalsValue(surfaceAreaUuid))
              ..limit(1))
            .getSingleOrNull();
    return area?.generalAreaIdentifier;
  }

  @override
  Future<List<String>> pcisInCave(Uuid caveUuid, {required Uuid except}) async {
    final rows =
        await (_db.select(_db.cavePlaces)..where(
              (cp) =>
                  cp.caveUuid.equalsValue(caveUuid) &
                  cp.uuid.equalsValue(except).not(),
            ))
            .get();
    return [
      for (final r in rows)
        if (r.placeCodeIdentifier != null) r.placeCodeIdentifier!,
    ];
  }

  @override
  Future<List<String>> pcisInArea(
    Uuid surfaceAreaUuid, {
    required Uuid except,
  }) async {
    final cavesInArea = _db.selectOnly(_db.caves)
      ..addColumns([_db.caves.uuid])
      ..where(_db.caves.surfaceAreaUuid.equalsValue(surfaceAreaUuid));
    final rows =
        await (_db.select(_db.cavePlaces)..where(
              (cp) =>
                  cp.caveUuid.isInQuery(cavesInArea) &
                  cp.uuid.equalsValue(except).not(),
            ))
            .get();
    return [
      for (final r in rows)
        if (r.placeCodeIdentifier != null) r.placeCodeIdentifier!,
    ];
  }

  @override
  Future<List<String>> pcisStartingWith(
    String prefix, {
    required Uuid except,
  }) async {
    final rows = await _db.select(_db.cavePlaces).get();
    return [
      for (final r in rows)
        if (r.uuid != except &&
            r.placeCodeIdentifier != null &&
            r.placeCodeIdentifier!.isNotEmpty &&
            r.placeCodeIdentifier!.startsWith(prefix))
          r.placeCodeIdentifier!,
    ];
  }

  @override
  Future<bool> pciTaken(
    String pci, {
    required Uuid except,
    Uuid? caveUuid,
  }) async {
    final query = _db.select(_db.cavePlaces)
      ..where(
        (cp) =>
            cp.uuid.equalsValue(except).not() &
            cp.placeCodeIdentifier.equals(pci),
      );
    if (caveUuid != null) {
      query.where((cp) => cp.caveUuid.equalsValue(caveUuid));
    }
    query.limit(1);
    return (await query.get()).isNotEmpty;
  }
}
