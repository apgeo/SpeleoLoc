import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';

import '../../support/schema_snapshots.dart';

/// Functional coverage for the step from 38 to 39: a phone that synced with a
/// SilexGIS installation before the app kept the protection mark has its
/// caves and a cursor past them, so the step has to send the feature download
/// back to the beginning, and nothing else. Values are invented.
void main() {
  late Directory tmp;
  late AppDatabase db;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('v38_to_v39_');
    final file = createDatabaseAtVersion(
      p.join(tmp.path, 'speleo_loc.sqlite'),
      38,
      seed: (d) => d
        ..execute(
          'INSERT INTO silexgis_sync_state '
          '(profile_uuid, set_id, cursor, set_revision, last_synced_at) '
          "VALUES ('p-1', 'set-1', 'past-everything', 4, 1000), "
          "('p-2', 'set-9', 'elsewhere', 2, 2000)",
        )
        ..execute(
          'INSERT INTO silexgis_stream_cursor '
          '(profile_uuid, set_id, stream, cursor, set_revision) '
          "VALUES ('p-1', 'set-1', 'documents', 'documents-cursor', 4)",
        )
        ..execute(
          'INSERT INTO silexgis_deferred_row '
          '(profile_uuid, set_id, row_id, position, row_json) '
          "VALUES ('p-1', 'set-1', 'row-1', 0, '{}')",
        )
        ..execute(
          'INSERT INTO silexgis_row_revision '
          '(profile_uuid, entity_uuid, entity_table, revision) '
          "VALUES ('p-1', x'01', 'caves', '2026-08-20T09:00:00.000Z')",
        ),
    );
    db = AppDatabase.forTesting(NativeDatabase(file));
    await db.customSelect('SELECT 1').get();
  });

  tearDown(() async {
    await db.close();
    await tmp.delete(recursive: true);
  });

  test('adds the table of marks, empty', () async {
    expect(await db.select(db.locationProtection).get(), isEmpty);
  });

  test('has every set read again from the beginning', () async {
    final states = await db.select(db.silexgisSyncState).get();
    expect(states, hasLength(2));
    expect(states.map((s) => s.cursor), everyElement(isNull));
    expect(states.map((s) => s.setRevision), unorderedEquals([4, 2]));
    expect(await db.select(db.silexgisDeferredRow).get(), isEmpty);
  });

  test('leaves the other streams and the row revisions where they '
      'were', () async {
    final streams = await db.select(db.silexgisStreamCursor).get();
    expect(streams.single.cursor, 'documents-cursor');
    final revisions = await db
        .customSelect('SELECT revision FROM silexgis_row_revision')
        .get();
    expect(revisions, hasLength(1));
  });
}
