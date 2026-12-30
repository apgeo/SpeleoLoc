import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/database_file_version.dart';
import 'package:sqlite3/sqlite3.dart' show Database, sqlite3;

/// Development builds stamped 37, and then 38, for a few hours before the
/// steps from 35 to 38 were folded into one step to 37. A file stamped 37
/// then lacks what the later of those steps added, and one stamped 38 what
/// the present step to 38 adds. Values are invented.
void main() {
  late Directory tmp;
  late File file;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('pre_fold_v37_');
    file = File(p.join(tmp.path, 'speleo_loc.sqlite'));
    final db = AppDatabase.file(file);
    await ConfigurationRepository(db).writeString('invented_key', 'kept');
    await db.close();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Set<String> namesOf(String type) {
    final raw = sqlite3.open(file.path);
    try {
      return {
        for (final row in raw.select(
          'SELECT name FROM sqlite_master WHERE type = ?',
          [type],
        ))
          row['name'] as String,
      };
    } finally {
      raw.close();
    }
  }

  void onRaw(void Function(Database raw) change) {
    final raw = sqlite3.open(file.path);
    try {
      change(raw);
    } finally {
      raw.close();
    }
  }

  for (final (stamp, lacking) in const [
    (37, ['cave_model_placement', 'archive_held_row']),
    (38, ['cave_model_placement']),
  ]) {
    test('a file stamped $stamp before the fold is completed when it '
        'opens', () async {
      onRaw((raw) {
        for (final table in lacking) {
          raw.execute('DROP TABLE $table');
        }
        raw.execute('DROP INDEX idx_documentation_files_hash');
        // A device-only key an import of that time could have flagged synced.
        raw.execute(
          "UPDATE configurations SET is_synced = 1 "
          "WHERE title = 'invented_key'",
        );
        raw.userVersion = stamp;
      });

      final db = AppDatabase.file(file);
      try {
        await db.customSelect('SELECT 1').get();
        expect(await db.select(db.archiveHeldRow).get(), isEmpty);
        expect(await db.select(db.caveModelPlacement).get(), isEmpty);
        expect(
          await ConfigurationRepository(db).readString('invented_key'),
          'kept',
        );
        final synced = await db
            .customSelect(
              "SELECT is_synced FROM configurations "
              "WHERE title = 'invented_key'",
            )
            .getSingle();
        expect(synced.read<int>('is_synced'), 0);
      } finally {
        await db.close();
      }
      expect(namesOf('index'), contains('idx_documentation_files_hash'));
      expect(readDatabaseFileVersion(file), 40);
    });
  }

  test('a whole file at 38 takes only the steps after it', () async {
    final before = namesOf('table');
    // The steps to 37 would clear this; they are not to run.
    onRaw((raw) {
      raw
        ..execute(
          "UPDATE configurations SET is_synced = 1 "
          "WHERE title = 'invented_key'",
        )
        ..execute('DROP TABLE location_protection')
        ..userVersion = 38;
    });

    final db = AppDatabase.file(file);
    await db.customSelect('SELECT 1').get();
    await db.close();

    expect(namesOf('table'), before);
    onRaw(
      (raw) => expect(
        raw
            .select(
              "SELECT is_synced FROM configurations "
              "WHERE title = 'invented_key'",
            )
            .single['is_synced'],
        1,
      ),
    );
  });
}
