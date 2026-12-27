import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/name_order.dart';

/// What is about to leave the phone.
sealed class LeavingSelection {
  const LeavingSelection();
}

/// The whole database, as an archive or a database copy carries it.
class LeavingEverything extends LeavingSelection {
  const LeavingEverything();
}

/// Whole caves, with everything inside them.
class LeavingCaves extends LeavingSelection {
  const LeavingCaves(this.caves);
  final Set<Uuid> caves;
}

/// Single places, and nothing else of their caves.
class LeavingPlaces extends LeavingSelection {
  const LeavingPlaces(this.places);
  final Set<Uuid> places;
}

/// A trip: its report or its map, which can show any part of its cave.
class LeavingTrip extends LeavingSelection {
  const LeavingTrip(this.trip);
  final Uuid trip;
}

/// A copy of one document.
class LeavingDocument extends LeavingSelection {
  const LeavingDocument(this.document);
  final Uuid document;
}

/// A cave whose exact location is guarded, or that holds a place whose is.
typedef ProtectedCave = ({Uuid uuid, String title});

/// Answers whether what is about to leave the phone holds caves whose exact
/// location a SilexGIS installation guards.
///
/// The one place that decides it, so that every way out asks about the same
/// caves and the mark on a cave's page appears exactly when an export of that
/// cave would ask.
///
/// Protection is inherited along containment, as on the server: a guarded
/// surface area, cave or cave area guards what is inside it here, even a
/// place made on this phone that no installation has seen.
class ProtectedCavesService {
  ProtectedCavesService(this._db);

  final AppDatabase _db;

  static const _guarded =
      '(SELECT entity_uuid FROM location_protection WHERE is_protected = 1)';

  /// The protected caves [selection] holds, by name; empty when none is.
  Future<List<ProtectedCave>> protectedCavesIn(
    LeavingSelection selection,
  ) async {
    final found = <Uuid, String>{};
    void add(Iterable<ProtectedCave> caves) {
      for (final cave in caves) {
        found[cave.uuid] = cave.title;
      }
    }

    switch (selection) {
      case LeavingEverything():
        add(await _caves());
      case LeavingCaves(:final caves):
        add(await _caves(among: caves));
      case LeavingPlaces(:final places):
        add(await _cavesOfPlaces(places));
      case LeavingTrip(:final trip):
        add(await _caves(among: await _cavesOfTrips([trip])));
        add(await _cavesOfPlaces(await _placesOfTrip(trip)));
      case LeavingDocument(:final document):
        final (caves, places) = await _shownBy(document);
        add(await _caves(among: caves));
        add(await _cavesOfPlaces(places));
    }
    return [
      for (final MapEntry(:key, :value) in found.entries)
        (uuid: key, title: value),
    ]..sort((a, b) => compareNames(a.title, b.title));
  }

  /// Whether an export of [cave] would ask, now and after each change of the
  /// marks.
  Stream<bool> watchCave(Uuid cave) async* {
    Future<bool> check() async =>
        (await protectedCavesIn(LeavingCaves({cave}))).isNotEmpty;
    yield await check();
    await for (final _ in _db.tableUpdates(
      TableUpdateQuery.onTable(_db.locationProtection),
    )) {
      yield await check();
    }
  }

  /// The protected caves, of [among] when given.
  Future<List<ProtectedCave>> _caves({Set<Uuid>? among}) async {
    if (among != null && among.isEmpty) return const [];
    final rows = await _db
        .customSelect(
          'SELECT c.uuid, c.title FROM caves c '
          'WHERE c.uuid IN $_guarded '
          'OR c.surface_area_uuid IN $_guarded '
          'OR EXISTS (SELECT 1 FROM cave_areas a '
          'WHERE a.cave_uuid = c.uuid AND a.uuid IN $_guarded) '
          'OR EXISTS (SELECT 1 FROM cave_places p '
          'WHERE p.cave_uuid = c.uuid AND p.uuid IN $_guarded)',
        )
        .get();
    return [
      for (final row in rows)
        if (_uuid(row, 'uuid') case final uuid
            when among == null || among.contains(uuid))
          (uuid: uuid, title: row.read<String>('title')),
    ];
  }

  /// The caves of those of [places] whose own position is guarded.
  Future<List<ProtectedCave>> _cavesOfPlaces(Set<Uuid> places) async {
    if (places.isEmpty) return const [];
    final rows = await _db
        .customSelect(
          'SELECT p.uuid AS place, c.uuid, c.title FROM cave_places p '
          'JOIN caves c ON c.uuid = p.cave_uuid '
          'WHERE p.uuid IN $_guarded OR p.cave_area_uuid IN $_guarded '
          'OR c.uuid IN $_guarded OR c.surface_area_uuid IN $_guarded',
        )
        .get();
    return [
      for (final row in rows)
        if (places.contains(_uuid(row, 'place')))
          (uuid: _uuid(row, 'uuid'), title: row.read<String>('title')),
    ];
  }

  Future<Set<Uuid>> _cavesOfTrips(List<Uuid> trips) async => {
    for (final trip in trips)
      ...await _uuids('SELECT cave_uuid AS u FROM cave_trips WHERE uuid = ?', [
        trip,
      ]),
  };

  Future<Set<Uuid>> _placesOfTrip(Uuid trip) => _uuids(
    'SELECT cave_place_uuid AS u FROM cave_trip_points '
    'WHERE cave_trip_uuid = ? AND cave_place_uuid IS NOT NULL',
    [trip],
  );

  /// The caves and the single places [document] is about: a survey, a
  /// photograph with its position inside, a written description all say where
  /// what they are linked to is, whatever their format.
  Future<(Set<Uuid>, Set<Uuid>)> _shownBy(Uuid document) async {
    const linked =
        'SELECT geofeature_uuid FROM documentation_files_to_geofeatures '
        'WHERE documentation_file_uuid = ? AND deleted_at IS NULL';
    final caves = await _uuids(
      'SELECT uuid AS u FROM caves WHERE uuid IN ($linked) '
      'OR surface_area_uuid IN ($linked) '
      'UNION SELECT t.cave_uuid AS u FROM cave_trips t '
      'JOIN documentation_files_to_cave_trips d ON d.cave_trip_uuid = t.uuid '
      'WHERE d.documentation_file_uuid = ? AND d.deleted_at IS NULL',
      [document, document, document],
    );
    final places = await _uuids(
      'SELECT uuid AS u FROM cave_places WHERE uuid IN ($linked) '
      'OR cave_area_uuid IN ($linked) '
      'UNION SELECT s.cave_place_uuid AS u FROM cave_place_model_stations s '
      'WHERE s.documentation_file_uuid = ? '
      'UNION SELECT t.cave_place_uuid AS u FROM cave_trip_points t '
      'JOIN documentation_files_to_cave_trip_points d '
      'ON d.cave_trip_point_uuid = t.uuid '
      'WHERE d.documentation_file_uuid = ? AND d.deleted_at IS NULL '
      'AND t.cave_place_uuid IS NOT NULL',
      [document, document, document, document],
    );
    return (caves, places);
  }

  Future<Set<Uuid>> _uuids(String sql, List<Uuid> args) async => {
    for (final row
        in await _db
            .customSelect(
              sql,
              variables: [for (final u in args) Variable<Uint8List>(u.bytes)],
            )
            .get())
      _uuid(row, 'u'),
  };

  static Uuid _uuid(QueryRow row, String column) =>
      Uuid.fromBytes(row.read<Uint8List>(column));
}
