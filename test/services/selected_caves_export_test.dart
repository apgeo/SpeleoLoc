import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/cave_trip_store.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/archive/selected_caves_database.dart';
import 'package:speleoloc/services/data_archive_service.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';
import 'package:speleoloc/services/database_swap/database_file_validator.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/sync/sync_table_registry.dart';
import 'package:speleoloc/utils/contained_path.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

import '../support/populated_cave.dart';
import '../support/protection_marks.dart';
import '../support/pump_app.dart';
import '../support/sync_assertions.dart';
import '../support/sync_device.dart';

/// An export of selected caves: it holds those caves whole and nothing of any
/// other, it can only be merged, and merging it deletes nothing. Every
/// record here is invented.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Written into every text of the cave that must not be exported.
  const marker = 'zzOTHERzz';

  late Directory root;
  late Directory docs;
  late Directory out;

  setUp(() {
    root = Directory.systemTemp.createTempSync('selected_caves_test_');
    docs = Directory(p.join(root.path, 'docs'))..createSync();
    out = Directory(p.join(root.path, 'out'))..createSync();
    mockPathProvider(documents: docs, temporary: root);
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<SyncTestDevice> phone(String name) async {
    final d = await SyncTestDevice.create(
      executor: NativeDatabase(File(p.join(root.path, '$name.sqlite'))),
    );
    addTearDown(d.dispose);
    return d;
  }

  Future<ExportedArchive> export(
    SyncTestDevice d,
    Set<Uuid> caves, {
    bool diffOnly = false,
    FtpProfileRepository? profiles,
  }) {
    appDatabase = d.db;
    return DataArchiveService(DataExportImportRepository(d.db)).exportArchive(
      settings: ExportSettings(
        caveIds: caves,
        diffOnly: diffOnly,
        includeFtpPasswords: profiles != null,
      ),
      outputDir: out.path,
      profileRepository: profiles,
    );
  }

  Future<SyncImportReport> merge(SyncTestDevice d, String zip) {
    appDatabase = d.db;
    return DataArchiveService(
      DataExportImportRepository(d.db),
    ).importArchiveMerge(zipPath: zip, merger: d.sync);
  }

  Map<String, List<int>> entriesOf(String zip) => {
    for (final f in ZipDecoder().decodeBytes(File(zip).readAsBytesSync()))
      f.name: f.content as List<int>,
  };

  /// The archive's database, opened outside drift so it is seen as written.
  Database databaseOf(String zip) {
    final file = File(p.join(root.path, 'exported.sqlite'))
      ..writeAsBytesSync(entriesOf(zip)[selectedCavesDatabaseFileName]!);
    final db = sqlite3.open(file.path);
    addTearDown(db.close);
    return db;
  }

  Set<Uuid> uuidsIn(Database db, String table) => {
    for (final r in db.select('SELECT uuid FROM $table'))
      Uuid.fromBytes(r['uuid'] as Uint8List),
  };

  Future<Uuid> document(SyncTestDevice d, String title) =>
      d.db.insertDocumentationFile(
        companion: DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: title,
          fileName: 'documentation_files/$title.txt',
          fileSize: 1,
          fileType: 'text_document',
        ),
      );

  Future<void> attach(
    SyncTestDevice d,
    Uuid document,
    Uuid target, [
    GeofeatureType type = GeofeatureType.cave,
  ]) => d.db.insertDocumentationLink(
    documentationFileUuid: document,
    link: DocumentationGeofeatureLink(type: type, geofeatureUuid: target),
  );

  /// Every uuid of every table that has one.
  Future<Map<String, Set<Uuid>>> allRows(AppDatabase db) async => {
    for (final table in db.allTables)
      if (table.columnsByName.containsKey('uuid'))
        table.actualTableName: {
          for (final r
              in await db
                  .customSelect('SELECT uuid FROM ${table.actualTableName}')
                  .get())
            Uuid.fromBytes(r.read<Uint8List>('uuid')),
        },
  };

  /// Writes [marker] into every text of the [rows] that takes free text.
  Future<void> mark(AppDatabase db, Map<String, Set<Uuid>> rows) async {
    for (final MapEntry(key: table, value: ids) in rows.entries) {
      final columns = [
        for (final c
            in await db.customSelect('PRAGMA table_info($table)').get())
          if (c.read<String>('type').startsWith('TEXT') &&
              !const {
                'map_type',
                'geofeature_type',
                'beacon_type',
                'entity_table',
                'field_name',
              }.contains(c.read<String>('name')))
            c.read<String>('name'),
      ];
      if (columns.isEmpty) continue;
      for (final id in ids) {
        await db.customStatement(
          'UPDATE $table SET '
          '${columns.map((c) => "$c = '$marker' || hex(uuid)").join(', ')} '
          'WHERE uuid = ?',
          [id.bytes],
        );
      }
    }
  }

  /// Puts a row naming [cave] into every table the export does not write:
  /// settings, profiles, the club server's tables, sensor history and
  /// whatever a later schema adds.
  Future<void> fillOtherTables(AppDatabase db, Uuid cave) async {
    await db.customStatement('PRAGMA foreign_keys = OFF');
    for (final table in db.allTables) {
      final name = table.actualTableName;
      if (SelectedCavesDatabaseWriter.tables.contains(name)) continue;
      final columns = await db.customSelect('PRAGMA table_info($name)').get();
      final values = <String, Object?>{
        for (final c in columns)
          if (!(name == 'configurations' && c.read<String>('name') == 'id'))
            c.read<String>('name'): switch (c.read<String>('type')) {
              final t when t.startsWith('TEXT') => marker,
              'BLOB' => cave.bytes,
              _ => 1,
            },
      };
      await db.customStatement(
        'INSERT INTO $name (${values.keys.join(', ')}) '
        'VALUES (${List.filled(values.length, '?').join(', ')})',
        values.values.toList(),
      );
    }
    await db.customStatement('PRAGMA foreign_keys = ON');
  }

  bool holds(List<int> bytes, List<int> wanted) {
    outer:
    for (var i = 0; i + wanted.length <= bytes.length; i++) {
      for (var j = 0; j < wanted.length; j++) {
        if (bytes[i + j] != wanted[j]) continue outer;
      }
      return true;
    }
    return false;
  }

  test('writes every synced table but the templates and settings', () async {
    // A new synced table belongs to a cave or does not: decide which, and
    // copy it in SelectedCavesDatabaseWriter or name it here.
    final d = await phone('a');
    final synced = SyncTableRegistry(d.db).tables().map((t) => t.name).toSet();
    expect(
      SelectedCavesDatabaseWriter.tables.toSet(),
      synced.difference({'trip_report_templates', 'configurations'}),
    );
  });

  test('nothing of another cave is in the archive', () async {
    final d = await phone('a');
    final chosen = await PopulatedCave.build(d, title: 'Alpha Cave');
    final before = await allRows(d.db);

    // The other cave's author wrote nothing in the chosen one, but is the
    // one who added its author.
    final otherAuthor = Uuid.v7();
    await d.db
        .into(d.db.users)
        .insert(
          UsersCompanion.insert(uuid: otherAuthor, username: 'other author'),
        );
    await d.db.customStatement(
      'UPDATE users SET created_by_user_uuid = ? WHERE uuid = ?',
      [otherAuthor.bytes, d.author.bytes],
    );
    final other = await PopulatedCave.build(d, title: 'Beta Cave');
    await d.db.customStatement(
      'UPDATE caves SET created_by_user_uuid = ? WHERE uuid = ?',
      [otherAuthor.bytes, other.cave.bytes],
    );
    final after = await allRows(d.db);
    final others = {
      for (final MapEntry(:key, :value) in after.entries)
        key: value.difference(before[key]!),
    };
    await mark(d.db, others);
    await fillOtherTables(d.db, other.cave);
    // A change of the chosen cave whose old value names the other one.
    await d.caves.updateCave(
      chosen.cave,
      'Alpha Cave renamed',
      surfaceAreaUuid: chosen.surfaceArea,
    );
    await d.db.customStatement(
      "UPDATE change_log_field SET old_value_short = '$marker'",
    );
    // Every file named by any record exists.
    for (final table in ['documentation_files', 'raster_maps']) {
      for (final r
          in await d.db.customSelect('SELECT file_name FROM $table').get()) {
        File(p.join(docs.path, r.read<String>('file_name')))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(r.read<String>('file_name'));
      }
    }

    final zip = (await export(d, {chosen.cave})).path;

    final entries = entriesOf(zip);
    expect(entries.keys.toSet(), {
      selectedCavesDatabaseFileName,
      'manifest.json',
      'invented_plan.png',
      'invented_recording.txt',
      'invented_photo.txt',
      'invented_survey.txt',
    });
    final foreign = <Uuid>{for (final ids in others.values) ...ids};
    expect(foreign, hasLength(greaterThan(20)));

    final db = databaseOf(zip);
    final tables = [
      for (final r in db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      ))
        r['name'] as String,
    ];
    expect(tables, containsAll(d.db.allTables.map((t) => t.actualTableName)));
    for (final table in tables) {
      for (final row in db.select('SELECT * FROM $table')) {
        for (final MapEntry(key: column, :value) in row.entries) {
          final where = '$table.$column';
          if (value is Uint8List) {
            for (final id in foreign) {
              expect(holds(value, id.bytes), isFalse, reason: where);
            }
          } else if (value is String) {
            expect(value, isNot(contains(marker)), reason: where);
            for (final id in foreign) {
              expect(value, isNot(contains('$id')), reason: where);
            }
          }
        }
      }
      if (!SelectedCavesDatabaseWriter.tables.contains(table) &&
          table != 'sqlite_sequence') {
        expect(db.select('SELECT 1 FROM $table'), isEmpty, reason: table);
      }
    }
    // Not only in the rows: nowhere in the bytes, free pages included.
    for (final MapEntry(key: name, value: bytes) in entries.entries) {
      expect(holds(bytes, utf8.encode(marker)), isFalse, reason: name);
      expect(holds(bytes, other.cave.bytes), isFalse, reason: name);
      expect(holds(bytes, utf8.encode('${other.cave}')), isFalse, reason: name);
    }

    // And the chosen cave is all there.
    for (final MapEntry(key: table, value: ids) in chosen.rows.entries) {
      expect(uuidsIn(db, table), ids, reason: table);
    }
    expect(uuidsIn(db, 'surface_areas'), {chosen.surfaceArea});
    expect(uuidsIn(db, 'users'), {d.author});
    expect(uuidsIn(db, 'documentation_files'), hasLength(3));
    final manifest = jsonDecode(utf8.decode(entries['manifest.json']!)) as Map;
    expect(manifest['caveIds'], ['${chosen.cave}']);
  });

  test('several caves go together, with what they share', () async {
    final d = await phone('a');
    final one = await PopulatedCave.build(d, title: 'Alpha Cave');
    final two = await PopulatedCave.build(d, title: 'Beta Cave');
    await PopulatedCave.build(d, title: 'Gamma Cave');
    final shared = await document(d, 'shared');
    await attach(d, shared, one.cave);
    await attach(d, shared, two.cave);

    final archive = await export(d, {one.cave, two.cave});

    final db = databaseOf(archive.path);
    expect(uuidsIn(db, 'caves'), {one.cave, two.cave});
    expect(uuidsIn(db, 'documentation_files'), contains(shared));
    expect(uuidsIn(db, 'documentation_files'), hasLength(7));
    expect(archive.leftOutDocuments, 0);
    expect(archive.leftOutTrips, 0);
    expect(p.basename(archive.path), endsWith('_selected.zip'));
  });

  test('a trip or document that also concerns another cave stays out, and '
      'is counted', () async {
    final d = await phone('a');
    final chosen = await PopulatedCave.build(d, title: 'Alpha Cave');
    final other = await PopulatedCave.build(d, title: 'Beta Cave');
    final store = CaveTripStore(d.db);

    final both = await document(d, 'on_both_caves');
    await attach(d, both, chosen.cave);
    await attach(d, both, other.cave);
    final atOtherPlace = await document(d, 'at_a_place_of_the_other');
    await attach(d, atOtherPlace, chosen.cave);
    await attach(d, atOtherPlace, other.pinnedPlace, GeofeatureType.cavePlace);
    final onOtherTrip = await document(d, 'on_a_trip_of_the_other');
    await attach(d, onOtherTrip, chosen.cave);
    await store.linkDocumentToTrip(
      onOtherTrip,
      other.trip,
      authorUuid: d.author,
    );
    final onlyOnServer = await document(d, 'on_both_caves_on_the_server');
    await attach(d, onlyOnServer, chosen.cave);
    await d.db.customStatement(
      'INSERT INTO silexgis_document_link '
      '(profile_uuid, link_id, document_id, target_kind, target_id) '
      "VALUES ('p', 'l', ?, 'cave', ?)",
      [onlyOnServer.bytes, other.cave.bytes],
    );

    // A trip of the chosen cave that went on into the other one.
    final crossing = await store.insertCaveTrip(
      caveUuid: chosen.cave,
      title: 'Crossing trip',
      startedAt: 1700000000000,
      authorUuid: d.author,
    );
    final here = await store.insertTripPoint(
      tripUuid: crossing,
      cavePlaceUuid: chosen.pinnedPlace,
      authorUuid: d.author,
    );
    final there = await store.insertTripPoint(
      tripUuid: crossing,
      cavePlaceUuid: other.pinnedPlace,
      authorUuid: d.author,
    );
    final photoThere = await document(d, 'photo_there');
    await attach(d, photoThere, chosen.cave);
    await store.linkDocumentToTripPoint(
      photoThere,
      there,
      authorUuid: d.author,
    );
    final report = await document(d, 'report_of_the_crossing');
    await store.linkDocumentToTrip(report, crossing, authorUuid: d.author);
    // Taken on that trip, but at a place of the chosen cave.
    final photoHere = await document(d, 'photo_here');
    await attach(d, photoHere, chosen.pinnedPlace, GeofeatureType.cavePlace);
    await store.linkDocumentToTripPoint(photoHere, here, authorUuid: d.author);

    final archive = await export(d, {chosen.cave});

    final db = databaseOf(archive.path);
    final inside = uuidsIn(db, 'documentation_files');
    for (final (name, id) in [
      ('both', both),
      ('other place', atOtherPlace),
      ('other trip', onOtherTrip),
      ('server link', onlyOnServer),
      ('photo there', photoThere),
      ('report', report),
    ]) {
      expect(inside, isNot(contains(id)), reason: name);
    }
    expect(inside, hasLength(4));
    expect(inside, contains(photoHere));
    expect(uuidsIn(db, 'cave_trips'), {chosen.trip});
    expect(uuidsIn(db, 'cave_trip_points'), chosen.rows['cave_trip_points']);
    expect(archive.leftOutTrips, 1);
    expect(archive.leftOutDocuments, 6);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('a server\'s stand-in for a file stays here, and so do records '
      'removed or attached to nothing', () async {
    final d = await phone('a');
    final chosen = await PopulatedCave.build(d, title: 'Alpha Cave');
    final standIn = await document(d, 'location_free');
    await attach(d, standIn, chosen.cave);
    File(p.join(docs.path, 'documentation_files', 'location_free.txt'))
      ..parent.createSync()
      ..writeAsStringSync('x');
    await SilexgisFileCopyRepository(d.db).register(
      SilexgisFileCopyEntry(
        documentUuid: standIn,
        heldAs: SilexgisHeldAs.locationFree,
        origin: SilexgisCopyOrigin.server,
      ),
    );
    final loose = await document(d, 'loose');
    await d.db.customStatement('UPDATE cave_place_beacons SET deleted_at = 5');

    final archive = await export(d, {chosen.cave});

    final db = databaseOf(archive.path);
    expect(
      uuidsIn(db, 'documentation_files').intersection({standIn, loose}),
      isEmpty,
    );
    expect(uuidsIn(db, 'cave_place_beacons'), isEmpty);
    expect(
      entriesOf(archive.path).keys,
      isNot(contains('documentation_files/location_free.txt')),
    );
    expect(archive.leftOutDocuments, 0);
  });

  test('never carries passwords, never is a partial set of files and never '
      'becomes the baseline of later exports', () async {
    final d = await phone('a');
    final chosen = await PopulatedCave.build(d, title: 'Alpha Cave');
    File(p.join(docs.path, 'invented_photo.txt')).writeAsStringSync('x');
    final repository = DataExportImportRepository(d.db);
    await repository.setLastExportTimestamp(4102444800000);

    final archive = await export(
      d,
      {chosen.cave},
      diffOnly: true,
      profiles: FtpProfileRepository(d.db),
    );

    final entries = entriesOf(archive.path);
    expect(entries.keys, isNot(contains('ftp_credentials.json')));
    expect(entries.keys, contains('invented_photo.txt'));
    final manifest = jsonDecode(utf8.decode(entries['manifest.json']!)) as Map;
    expect(manifest['isDiff'], isFalse);
    expect(manifest['includesFtpPasswords'], isFalse);
    await DataArchiveService(repository).recordDelivered(archive);
    expect(await repository.getLastExportTimestamp(), 4102444800000);
  });

  test(
    'a database lacking a column the schema declares still exports',
    () async {
      final d = await phone('a');
      final chosen = await PopulatedCave.build(d, title: 'Alpha Cave');
      await d.db.customStatement('ALTER TABLE cave_trips DROP COLUMN log');

      final archive = await export(d, {chosen.cave});

      expect(uuidsIn(databaseOf(archive.path), 'cave_trips'), {chosen.trip});
    },
  );

  test('a cave deleted since it was chosen makes no archive', () async {
    final d = await phone('a');
    await PopulatedCave.build(d, title: 'Alpha Cave');

    await expectLater(export(d, {Uuid.v7()}), throwsStateError);

    expect(out.listSync(), isEmpty);
  });

  group('merging it', () {
    test('into an empty phone brings the cave whole', () async {
      final a = await phone('a');
      final chosen = await PopulatedCave.build(a, title: 'Alpha Cave');
      await PopulatedCave.build(a, title: 'Beta Cave');
      File(p.join(docs.path, 'invented_plan.png')).writeAsStringSync('plan');
      final zip = (await export(a, {chosen.cave})).path;
      File(p.join(docs.path, 'invented_plan.png')).deleteSync();

      final b = await phone('b');
      final report = await merge(b, zip);

      expect(report.deletesApplied, 0);
      expect(report.decisionsPending, 0);
      expect(report.filesCopied, 1);
      expect(docs.listSync().map((f) => p.basename(f.path)), [
        'invented_plan.png',
      ]);
      await expectNoOrphans(b.db);
      final sent = await syncedContent(a.db);
      final got = await syncedContent(b.db);
      for (final MapEntry(key: table, value: ids) in chosen.rows.entries) {
        expect(await b.uuidsOf(table), ids, reason: table);
        expect(sent[table], containsAll(got[table]!), reason: table);
      }
      expect(got['documentation_files'], hasLength(3));
      expect(
        sent['documentation_files'],
        containsAll(got['documentation_files']!),
      );
    });

    test('brings the marks of guarded positions, and none of another '
        'cave', () async {
      final a = await phone('a');
      final chosen = await PopulatedCave.build(a, title: 'Alpha Cave');
      final other = await PopulatedCave.build(a, title: 'Beta Cave');
      final place = chosen.rows['cave_places']!.first;
      final going = {chosen.cave, chosen.surfaceArea, place};
      for (final id in {...going, other.cave, other.surfaceArea}) {
        await markProtection(a.db, id);
      }

      final zip = (await export(a, {chosen.cave})).path;
      final b = await phone('b');
      await merge(b, zip);

      final marks = await b.db.select(b.db.locationProtection).get();
      expect(marks.map((m) => m.entityUuid).toSet(), going);
      expect(marks.every((m) => m.isProtected), isTrue);
      expect(
        (await ProtectedCavesService(
          b.db,
        ).protectedCavesIn(const LeavingEverything())).map((c) => c.uuid),
        [chosen.cave],
      );
    });

    test('into a filled phone leaves its own caves, and what the sender '
        'deleted in the cave, as they were', () async {
      final a = await phone('a');
      final chosen = await PopulatedCave.build(a, title: 'Alpha Cave');
      final other = await PopulatedCave.build(a, title: 'Beta Cave');
      // The receiver already has both caves, and one of its own.
      final b = await phone('b');
      await a.sendTo(b, root, 'both.zip');
      final own = await PopulatedCave.build(b, title: 'Gamma Cave');
      final before = await syncedContent(b.db);
      await tick();
      // The sender deletes the other cave and a trip of the chosen one, and
      // renames the chosen cave.
      await a.caves.deleteCave(other.cave);
      await a.trips.deleteCaveTrip(chosen.trip);
      await a.caves.updateCave(
        chosen.cave,
        'Alpha renamed',
        surfaceAreaUuid: chosen.surfaceArea,
      );

      final report = await merge(b, (await export(a, {chosen.cave})).path);

      expect(report.deletesApplied, 0);
      await expectNoOrphans(b.db);
      final after = await syncedContent(b.db);
      for (final table in before.keys) {
        if (table == 'caves') continue;
        expect(after[table], before[table], reason: table);
      }
      expect(await b.uuidsOf('caves'), {chosen.cave, other.cave, own.cave});
      final titles = (await b.db.select(b.db.caves).get()).map((c) => c.title);
      expect(titles, {'Alpha renamed', 'Beta Cave', 'Gamma Cave'});
    });
  });

  group('it can only be merged', () {
    late SyncTestDevice a;
    late String zip;

    setUp(() async {
      a = await phone('a');
      final chosen = await PopulatedCave.build(a, title: 'Alpha Cave');
      zip = (await export(a, {chosen.cave})).path;
    });

    test('a replace import refuses it and changes nothing', () async {
      final b = await phone('b');
      await PopulatedCave.build(b, title: 'Gamma Cave');
      final before = await syncedContent(b.db);
      appDatabase = b.db;
      final service = DataArchiveService(DataExportImportRepository(b.db));

      expect(await service.selectedCaveCount(zip), 1);
      await expectLater(
        service.importArchiveReplace(zipPath: zip, silexgisTokens: _NoTokens()),
        throwsA(isA<SelectedCavesArchiveException>()),
      );

      expect(appDatabase, same(b.db));
      expect(await syncedContent(b.db), before);
    });

    test('its database is refused as a replacement for the live one, taken '
        'out of the archive too', () async {
      final file = File(p.join(root.path, 'taken_out.sqlite'))
        ..writeAsBytesSync(entriesOf(zip)[selectedCavesDatabaseFileName]!);

      await expectLater(
        validateDatabaseFile(file, supportedVersion: a.db.schemaVersion),
        throwsA(
          isA<InvalidDatabaseFileException>().having(
            (e) => e.reason,
            'reason',
            InvalidDatabaseFileReason.selectedCavesOnly,
          ),
        ),
      );
    });

    test('an older app finds no database in it, which is what makes it '
        'refuse', () {
      // Every earlier version looks for this one name in either import mode
      // and stops before touching anything when it is missing.
      expect(entriesOf(zip).keys, isNot(contains(databaseFileName)));
    });

    test('file and server sync do not take it for a sync archive', () async {
      final b = await phone('b');
      await expectLater(b.sync.importFromZip(zip), throwsFormatException);
      expect(await b.uuidsOf('caves'), isEmpty);
    });

    test('a whole export is not one of selected caves', () async {
      appDatabase = a.db;
      final service = DataArchiveService(DataExportImportRepository(a.db));
      final whole = await service.exportArchive(
        settings: const ExportSettings(),
        outputDir: out.path,
      );
      expect(await service.selectedCaveCount(whole.path), isNull);
      expect(entriesOf(whole.path).keys, contains(databaseFileName));
      expect(p.basename(whole.path), isNot(contains('selected')));
    });
  });
}

class _NoTokens implements SilexgisRefreshTokenStore {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('no sign-in may be touched');
}
