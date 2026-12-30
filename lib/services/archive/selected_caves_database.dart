import 'dart:io';

import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_map_picture_copies.dart';

/// Name, inside an archive, of the database of an export of selected caves.
///
/// Not the name a full export uses, on purpose: every app version refuses an
/// archive without that one before it touches anything, so a version that
/// does not know partial archives can never take one for a whole dataset and
/// replace the phone's data with it.
const String selectedCavesDatabaseFileName = 'speleo_loc_selected_caves.sqlite';

/// SQLite's application id of such a database ("SLsc"), so that the file is
/// still recognised once taken out of its archive.
const int selectedCavesApplicationId = 0x534C7363;

/// What [SelectedCavesDatabaseWriter] put in, and what it left out.
class SelectedCavesContent {
  const SelectedCavesContent({
    required this.caves,
    required this.documentFiles,
    required this.mapFiles,
    required this.leftOutTrips,
    required this.leftOutDocuments,
  });

  final Set<Uuid> caves;

  /// The files the records name, relative to the documents folder.
  final List<String> documentFiles;
  final List<String> mapFiles;

  /// Trips and documents of the caves that concern another cave as well.
  final int leftOutTrips;
  final int leftOutDocuments;
}

/// Writes a database holding some caves, and what belongs to them, out of a
/// copy of the whole one.
///
/// The result starts empty and each record is copied in for a stated reason,
/// rather than the rest being deleted from a full copy: a table nobody
/// thought of here stays out, and no page of the file ever held another
/// cave's data.
///
/// - The caves, their areas, places, beacons, raster maps and pins go in.
/// - A trip goes in with its points, unless one of them is at a place of
///   another cave: its log names that place, so the whole trip stays out.
/// - A document goes in when it is attached to something that goes in, and
///   to nothing in another cave. Its links, the stations mapped in it and the
///   choice of it as a cave's model go with it.
/// - Copies that a server handed down in place of the file stay on the
///   device, as in every archive.
/// - Of the users, those a record going in names as its author; of the
///   surface areas, those the caves lie in.
/// - What a server says of the guarded position of a cave, area or place goes
///   with it, so that the phone receiving it warns as well.
/// - Nothing else: no settings or profiles, and no change history. A history
///   entry keeps old values, which can name another cave, and a deletion in
///   it would delete on the phone that imports the archive.
class SelectedCavesDatabaseWriter {
  const SelectedCavesDatabaseWriter();

  /// The tables written, parents first.
  static const List<String> tables = <String>[
    'users',
    'surface_areas',
    'caves',
    'cave_areas',
    'cave_places',
    'cave_place_beacons',
    'raster_maps',
    'cave_place_to_raster_map_definitions',
    'cave_trips',
    'cave_trip_points',
    'documentation_files',
    'documentation_files_to_geofeatures',
    'documentation_files_to_cave_trips',
    'documentation_files_to_cave_trip_points',
    'cave_place_model_stations',
    'cave_default_survey_models',
  ];

  /// Writes [target], a file that does not exist yet, from [snapshot], a
  /// copy of the live database that may be modified. Throws a [StateError]
  /// when none of [caves] is there any more.
  Future<SelectedCavesContent> write({
    required File snapshot,
    required Set<Uuid> caves,
    required File target,
  }) async {
    final serverCopies = await _serverCopies(snapshot);
    final out = AppDatabase.file(target);
    try {
      // Opening creates the tables; foreign keys are checked at the end.
      await out.customStatement('PRAGMA foreign_keys = OFF');
      await out.customStatement('ATTACH DATABASE ? AS src', [snapshot.path]);
      final content = await out.transaction(() async {
        await _fillIds(out, 'picked', caves);
        await _fillIds(out, 'server_document', serverCopies.documents);
        await _fillIds(out, 'server_map', serverCopies.maps);
        await _copyRecords(out);
        await _clearDanglingReferences(out);
        return _describe(out, serverCopies.fileNames);
      });
      await out.customStatement('DETACH DATABASE src');
      if (content.caves.isEmpty) {
        throw StateError('none of the selected caves is in the database');
      }
      final broken = await out.customSelect('PRAGMA foreign_key_check').get();
      if (broken.isNotEmpty) {
        throw StateError(
          'the selected caves refer to records left out, in '
          '${broken.map((r) => r.data['table']).toSet().join(', ')}',
        );
      }
      await out.customStatement(
        'PRAGMA application_id = $selectedCavesApplicationId',
      );
      await out.customStatement('VACUUM');
      return content;
    } finally {
      await out.close();
    }
  }

  /// The documents and maps whose file is a server's stand-in for the real
  /// one, and the names of those files. Opening the snapshot also brings its
  /// tables to the current schema.
  Future<({Set<Uuid> documents, Set<Uuid> maps, Set<String> fileNames})>
  _serverCopies(File snapshot) async {
    final source = AppDatabase.file(snapshot);
    try {
      final documents = await SilexgisFileCopyRepository(
        source,
      ).serverOnlyCopies();
      final maps = (await SilexgisMapPictureCopies(
        source,
      ).serverOnlyPictures()).keys.toSet();
      return (
        documents: documents,
        maps: maps,
        fileNames: <String>{
          for (final d in await source.select(source.documentationFiles).get())
            if (documents.contains(d.uuid)) d.fileName,
          for (final m in await source.select(source.rasterMaps).get())
            if (maps.contains(m.uuid)) m.fileName,
        },
      );
    } finally {
      await source.close();
    }
  }

  Future<void> _fillIds(AppDatabase out, String name, Set<Uuid> ids) async {
    await out.customStatement(
      'CREATE TEMP TABLE $name (uuid BLOB PRIMARY KEY NOT NULL)',
    );
    for (final id in ids) {
      await out.customStatement('INSERT INTO temp.$name VALUES (?)', [
        id.bytes,
      ]);
    }
  }

  Future<void> _copyRecords(AppDatabase out) async {
    Future<void> copy(String table, String where) async {
      Future<Set<String>> columnsIn(String schema) async => {
        for (final row
            in await out
                .customSelect('PRAGMA $schema.table_info($table)')
                .get())
          row.read<String>('name'),
      };
      // A database brought up from an old version need not have every
      // column the schema declares.
      final columns = (await columnsIn(
        'main',
      )).intersection(await columnsIn('src')).join(', ');
      await out.customStatement(
        'INSERT INTO main.$table ($columns) '
        'SELECT $columns FROM src.$table AS r WHERE $where',
      );
    }

    await copy(
      'caves',
      'r.uuid IN (SELECT uuid FROM temp.picked) AND r.deleted_at IS NULL',
    );
    const inCave =
        'r.cave_uuid IN (SELECT uuid FROM main.caves) '
        'AND r.deleted_at IS NULL';
    await copy(
      'surface_areas',
      'r.uuid IN (SELECT surface_area_uuid FROM main.caves)',
    );
    await copy('cave_areas', inCave);
    await copy('cave_places', inCave);
    await copy(
      'cave_place_beacons',
      '$inCave AND r.cave_place_uuid IN (SELECT uuid FROM main.cave_places)',
    );
    await copy(
      'raster_maps',
      '$inCave AND r.uuid NOT IN (SELECT uuid FROM temp.server_map)',
    );
    await copy(
      'cave_place_to_raster_map_definitions',
      'r.deleted_at IS NULL '
          'AND r.cave_place_uuid IN (SELECT uuid FROM main.cave_places) '
          'AND r.raster_map_uuid IN (SELECT uuid FROM main.raster_maps)',
    );

    // Everything of the chosen caves that a trip point or a document can
    // refer to, soft-deleted or not; any other target is another cave's, or
    // cannot be told from it.
    await out.customStatement('''
      CREATE TEMP TABLE inside AS
        SELECT uuid FROM main.caves
        UNION SELECT uuid FROM src.cave_areas
          WHERE cave_uuid IN (SELECT uuid FROM main.caves)
        UNION SELECT uuid FROM src.cave_places
          WHERE cave_uuid IN (SELECT uuid FROM main.caves)
        UNION SELECT uuid FROM src.cave_trips
          WHERE cave_uuid IN (SELECT uuid FROM main.caves)
      ''');
    await out.customStatement('''
      INSERT INTO temp.inside
        SELECT uuid FROM src.cave_trip_points
        WHERE cave_trip_uuid IN (SELECT uuid FROM temp.inside)
          AND (cave_place_uuid IS NULL
               OR cave_place_uuid IN (SELECT uuid FROM temp.inside))
      ''');
    await out.customStatement(
      'CREATE UNIQUE INDEX temp.inside_uuid ON inside(uuid)',
    );

    await copy(
      'cave_trips',
      '$inCave AND NOT EXISTS (SELECT 1 FROM src.cave_trip_points p '
          'WHERE p.cave_trip_uuid = r.uuid '
          'AND p.uuid NOT IN (SELECT uuid FROM temp.inside))',
    );
    await copy(
      'cave_trip_points',
      'r.deleted_at IS NULL '
          'AND r.cave_trip_uuid IN (SELECT uuid FROM main.cave_trips)',
    );

    await _collectDocumentTargets(out);
    await copy(
      'documentation_files',
      'r.deleted_at IS NULL '
          'AND r.uuid NOT IN (SELECT uuid FROM temp.server_document) '
          'AND r.uuid IN (SELECT document FROM temp.document_target '
          'WHERE target IN (SELECT uuid FROM main.caves '
          'UNION SELECT uuid FROM main.cave_areas '
          'UNION SELECT uuid FROM main.cave_places '
          'UNION SELECT uuid FROM main.cave_trips '
          'UNION SELECT uuid FROM main.cave_trip_points)) '
          'AND r.uuid NOT IN (SELECT document FROM temp.document_target '
          'WHERE target NOT IN (SELECT uuid FROM temp.inside))',
    );
    const ofDocument =
        'r.documentation_file_uuid IN '
        '(SELECT uuid FROM main.documentation_files)';
    await copy(
      'documentation_files_to_geofeatures',
      '$ofDocument AND r.deleted_at IS NULL '
          'AND r.geofeature_uuid IN (SELECT uuid FROM main.caves '
          'UNION SELECT uuid FROM main.cave_areas '
          'UNION SELECT uuid FROM main.cave_places)',
    );
    await copy(
      'documentation_files_to_cave_trips',
      '$ofDocument AND r.deleted_at IS NULL '
          'AND r.cave_trip_uuid IN (SELECT uuid FROM main.cave_trips)',
    );
    await copy(
      'documentation_files_to_cave_trip_points',
      '$ofDocument AND r.deleted_at IS NULL '
          'AND r.cave_trip_point_uuid IN '
          '(SELECT uuid FROM main.cave_trip_points)',
    );
    await copy(
      'cave_place_model_stations',
      '$ofDocument AND r.cave_uuid IN (SELECT uuid FROM main.caves) '
          'AND r.cave_place_uuid IN (SELECT uuid FROM main.cave_places)',
    );
    await copy(
      'cave_default_survey_models',
      '$ofDocument AND r.cave_uuid IN (SELECT uuid FROM main.caves)',
    );

    await copy(
      'location_protection',
      'r.entity_uuid IN (SELECT uuid FROM main.surface_areas '
          'UNION SELECT uuid FROM main.caves '
          'UNION SELECT uuid FROM main.cave_areas '
          'UNION SELECT uuid FROM main.cave_places)',
    );

    await copy(
      'users',
      'r.uuid IN (${[
        for (final table in tables)
          if (table != 'users') ...['SELECT created_by_user_uuid FROM main.$table', 'SELECT last_modified_by_user_uuid FROM main.$table'],
      ].join(' UNION ')})',
    );
  }

  /// Lists what each document is attached to, in `document_target`. What a
  /// server says of a document counts too when it names a record here: a
  /// document fetched for one cave can hang on another one there.
  Future<void> _collectDocumentTargets(AppDatabase out) async {
    await out.customStatement('''
      CREATE TEMP TABLE document_target AS
        SELECT documentation_file_uuid AS document, geofeature_uuid AS target
          FROM src.documentation_files_to_geofeatures
          WHERE deleted_at IS NULL AND geofeature_uuid IS NOT NULL
        UNION SELECT documentation_file_uuid, cave_trip_uuid
          FROM src.documentation_files_to_cave_trips WHERE deleted_at IS NULL
        UNION SELECT documentation_file_uuid, cave_trip_point_uuid
          FROM src.documentation_files_to_cave_trip_points
          WHERE deleted_at IS NULL
        UNION SELECT documentation_file_uuid, cave_place_uuid
          FROM src.cave_place_model_stations
        UNION SELECT documentation_file_uuid, cave_uuid
          FROM src.cave_place_model_stations
        UNION SELECT documentation_file_uuid, cave_uuid
          FROM src.cave_default_survey_models
        UNION SELECT document, target FROM (
          SELECT document_id AS document, target_id AS target
            FROM src.silexgis_document_link
          UNION SELECT document_uuid, target_id FROM src.silexgis_server_link
          UNION SELECT document_id, cave_id FROM src.silexgis_survey_model)
          WHERE target IN (SELECT uuid FROM src.caves
            UNION SELECT uuid FROM src.cave_areas
            UNION SELECT uuid FROM src.cave_places)
      ''');
  }

  /// Empties the optional references to records left out: a soft-deleted
  /// area or place, and the author of a user who is not an author of
  /// anything here.
  Future<void> _clearDanglingReferences(AppDatabase out) async {
    Future<void> clear(String table, String column, String parent) =>
        out.customStatement(
          'UPDATE main.$table SET $column = NULL WHERE $column IS NOT NULL '
          'AND $column NOT IN (SELECT uuid FROM main.$parent)',
        );
    for (final table in tables) {
      await clear(table, 'created_by_user_uuid', 'users');
      await clear(table, 'last_modified_by_user_uuid', 'users');
    }
    await clear('caves', 'surface_area_uuid', 'surface_areas');
    await clear('cave_places', 'cave_area_uuid', 'cave_areas');
    await clear('raster_maps', 'cave_area_uuid', 'cave_areas');
    await clear('cave_trip_points', 'cave_place_uuid', 'cave_places');
    // Opening the new database recorded its timestamp conversion there.
    await out.customStatement('DELETE FROM main.configurations');
  }

  Future<SelectedCavesContent> _describe(
    AppDatabase out,
    Set<String> serverFileNames,
  ) async {
    Future<List<String>> files(String table) async => [
      for (final row
          in await out
              .customSelect('SELECT DISTINCT file_name FROM main.$table')
              .get())
        if (row.read<String>('file_name') case final name
            when !serverFileNames.contains(name))
          name,
    ];
    Future<int> count(String sql) async =>
        (await out.customSelect('SELECT COUNT(*) AS n $sql').getSingle())
            .read<int>('n');

    return SelectedCavesContent(
      caves: {
        for (final row
            in await out.customSelect('SELECT uuid FROM main.caves').get())
          Uuid.fromBytes(row.read<Uint8List>('uuid')),
      },
      documentFiles: await files('documentation_files'),
      mapFiles: await files('raster_maps'),
      leftOutTrips: await count(
        'FROM src.cave_trips WHERE deleted_at IS NULL '
        'AND cave_uuid IN (SELECT uuid FROM main.caves) '
        'AND uuid NOT IN (SELECT uuid FROM main.cave_trips)',
      ),
      leftOutDocuments: await count(
        'FROM src.documentation_files WHERE deleted_at IS NULL '
        'AND uuid NOT IN (SELECT uuid FROM temp.server_document) '
        'AND uuid NOT IN (SELECT uuid FROM main.documentation_files) '
        'AND uuid IN (SELECT document FROM temp.document_target '
        'WHERE target IN (SELECT uuid FROM temp.inside))',
      ),
    );
  }
}
