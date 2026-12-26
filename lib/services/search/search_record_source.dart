import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/search/search_models.dart';

/// Reads what can be searched by name or description from the app's
/// database: places, caves, areas, trips and documents.
class SearchRecordSource {
  const SearchRecordSource(this._db);

  final AppDatabase _db;

  Future<List<SearchRecord>> readAll() async => [
    ...await _caves(),
    ...await _areas(),
    ...await _places(),
    ...await _trips(),
    ...await _documents(),
  ];

  Future<List<SearchRecord>> _caves() async {
    final rows = await _db.customSelect('''
      SELECT c.uuid, c.title, c.description, c.cave_local_index AS code,
             a.title AS surface_area
      FROM caves c
      LEFT JOIN surface_areas a
        ON a.uuid = c.surface_area_uuid AND a.deleted_at IS NULL
      WHERE c.deleted_at IS NULL
      ''').get();
    return [
      for (final row in rows)
        SearchRecord(
          kind: SearchKind.cave,
          uuid: row.uuid('uuid'),
          caveUuid: row.uuid('uuid'),
          title: row.read('title'),
          codes: row.text('code'),
          // In the body too, so a surface area's name finds its caves.
          body: _join([row.text('description'), row.text('surface_area')]),
          context: row.text('surface_area'),
        ),
    ];
  }

  Future<List<SearchRecord>> _areas() async {
    final rows = await _db.customSelect('''
      SELECT a.uuid, a.title, a.description, a.cave_uuid, c.title AS cave
      FROM cave_areas a JOIN caves c ON c.uuid = a.cave_uuid
      WHERE a.deleted_at IS NULL AND c.deleted_at IS NULL
      ''').get();
    return [
      for (final row in rows)
        SearchRecord(
          kind: SearchKind.area,
          uuid: row.uuid('uuid'),
          caveUuid: row.uuid('cave_uuid'),
          title: row.read('title'),
          body: row.text('description'),
          context: row.text('cave'),
        ),
    ];
  }

  Future<List<SearchRecord>> _places() async {
    final rows = await _db.customSelect('''
      SELECT p.uuid, p.title, p.description, p.cave_uuid,
             p.place_code_identifier AS place_code,
             p.qr_code_resource_identifier AS qr_code,
             c.title AS cave, a.title AS area
      FROM cave_places p
      JOIN caves c ON c.uuid = p.cave_uuid
      LEFT JOIN cave_areas a
        ON a.uuid = p.cave_area_uuid AND a.deleted_at IS NULL
      WHERE p.deleted_at IS NULL AND c.deleted_at IS NULL
      ''').get();
    return [
      for (final row in rows)
        SearchRecord(
          kind: SearchKind.place,
          uuid: row.uuid('uuid'),
          caveUuid: row.uuid('cave_uuid'),
          title: row.read('title'),
          codes: {row.text('place_code'), row.text('qr_code')}.join(' ').trim(),
          body: row.text('description'),
          context: _names([row.text('cave'), row.text('area')]),
        ),
    ];
  }

  Future<List<SearchRecord>> _trips() async {
    final rows = await _db.customSelect('''
      SELECT t.uuid, t.title, t.description, t.log, t.cave_uuid,
             t.trip_started_at, c.title AS cave,
             (SELECT group_concat(n.notes, char(10)) FROM cave_trip_points n
              WHERE n.cave_trip_uuid = t.uuid AND n.deleted_at IS NULL)
               AS notes
      FROM cave_trips t JOIN caves c ON c.uuid = t.cave_uuid
      WHERE t.deleted_at IS NULL AND c.deleted_at IS NULL
      ''').get();
    return [
      for (final row in rows)
        SearchRecord(
          kind: SearchKind.trip,
          uuid: row.uuid('uuid'),
          caveUuid: row.uuid('cave_uuid'),
          title: row.read('title'),
          body: _join([
            row.text('description'),
            row.text('log'),
            row.text('notes'),
          ]),
          context: _names([
            row.text('cave'),
            _day(row.read<int>('trip_started_at')),
          ]),
        ),
    ];
  }

  Future<List<SearchRecord>> _documents() async {
    final owners = await _documentOwners();
    final rows = await _db.customSelect('''
      SELECT uuid, title, description FROM documentation_files
      WHERE deleted_at IS NULL
      ''').get();
    return [
      for (final row in rows)
        SearchRecord(
          kind: SearchKind.document,
          uuid: row.uuid('uuid'),
          caveUuid: owners[row.uuid('uuid')]?.caveUuid,
          title: row.read('title'),
          body: row.text('description'),
          context: _names(owners[row.uuid('uuid')]?.names ?? const {}),
        ),
    ];
  }

  /// What each document is attached to: its cave, and every name on the way.
  Future<Map<Uuid, ({Uuid caveUuid, Set<String> names})>>
  _documentOwners() async {
    final rows = await _db.customSelect('''
      SELECT l.documentation_file_uuid AS document, c.uuid AS cave_uuid,
             c.title AS cave, NULL AS name
      FROM documentation_files_to_geofeatures l
      JOIN caves c ON l.geofeature_type = 'cave' AND c.uuid = l.geofeature_uuid
      WHERE l.deleted_at IS NULL AND c.deleted_at IS NULL
      UNION ALL
      SELECT l.documentation_file_uuid, c.uuid, c.title, p.title
      FROM documentation_files_to_geofeatures l
      JOIN cave_places p
        ON l.geofeature_type = 'cave_place' AND p.uuid = l.geofeature_uuid
      JOIN caves c ON c.uuid = p.cave_uuid
      WHERE l.deleted_at IS NULL AND p.deleted_at IS NULL
        AND c.deleted_at IS NULL
      UNION ALL
      SELECT l.documentation_file_uuid, c.uuid, c.title, a.title
      FROM documentation_files_to_geofeatures l
      JOIN cave_areas a
        ON l.geofeature_type = 'cave_area' AND a.uuid = l.geofeature_uuid
      JOIN caves c ON c.uuid = a.cave_uuid
      WHERE l.deleted_at IS NULL AND a.deleted_at IS NULL
        AND c.deleted_at IS NULL
      UNION ALL
      SELECT l.documentation_file_uuid, c.uuid, c.title, t.title
      FROM documentation_files_to_cave_trips l
      JOIN cave_trips t ON t.uuid = l.cave_trip_uuid
      JOIN caves c ON c.uuid = t.cave_uuid
      WHERE l.deleted_at IS NULL AND t.deleted_at IS NULL
        AND c.deleted_at IS NULL
      ''').get();
    final owners = <Uuid, ({Uuid caveUuid, Set<String> names})>{};
    for (final row in rows) {
      owners
          .putIfAbsent(
            row.uuid('document'),
            () => (caveUuid: row.uuid('cave_uuid'), names: <String>{}),
          )
          .names
          .addAll([
            row.text('cave'),
            if (row.text('name') case final name when name.isNotEmpty) name,
          ]);
    }
    return owners;
  }

  String _day(int milliseconds) => DateTime.fromMillisecondsSinceEpoch(
    milliseconds,
  ).toIso8601String().substring(0, 10);

  String _join(List<String> parts) =>
      parts.where((s) => s.isNotEmpty).join('\n');

  String _names(Iterable<String> names) =>
      names.where((s) => s.isNotEmpty).join(' · ');
}

extension on QueryRow {
  Uuid uuid(String column) => Uuid.fromBytes(read<Uint8List>(column));

  String text(String column) => readNullable<String>(column) ?? '';
}
