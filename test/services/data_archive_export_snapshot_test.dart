import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/data_archive_service.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';
import 'package:speleoloc/utils/contained_path.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

/// The database in an export is taken while the app keeps writing, from
/// drift's own isolate; the copy must still be one committed state, whole.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory docs;
  late Directory out;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('speleoloc_snapshot_');
    docs = await Directory(p.join(tempDir.path, 'docs')).create();
    out = await Directory(p.join(tempDir.path, 'out')).create();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => docs.path,
        );
    appDatabase = AppDatabase.file(File(p.join(docs.path, databaseFileName)));
  });

  tearDown(() async {
    await appDatabase.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('an export taken during writes holds an intact database in which '
      'every transaction is whole', () async {
    // Large enough that copying the file takes a while, as a real one
    // with years of trips does.
    const rows = 30000;
    const last = rows - 1;
    await appDatabase.customStatement(
      'CREATE TABLE write_load (id INTEGER PRIMARY KEY, n INTEGER, pad BLOB)',
    );
    await appDatabase.customStatement(
      'WITH RECURSIVE c(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM c '
      'WHERE i < $last) '
      'INSERT INTO write_load SELECT i, 0, zeroblob(1500) FROM c',
    );

    var writing = true;
    // Each transaction moves the first and the last row on together, and
    // they sit at both ends of the file: a copy that catches a commit
    // half-way shows them apart.
    final load = () async {
      while (writing) {
        await appDatabase.customStatement(
          'UPDATE write_load SET n = n + 1 WHERE id IN (0, $last)',
        );
      }
    }();

    final service = DataArchiveService(DataExportImportRepository(appDatabase));
    try {
      for (var run = 0; run < 8; run++) {
        final archive = await service.exportArchive(
          settings: const ExportSettings(
            includeDocumentationFiles: false,
            includeRasterMaps: false,
          ),
          outputDir: out.path,
        );
        final entry = ZipDecoder()
            .decodeBytes(await File(archive.path).readAsBytes())
            .findFile(databaseFileName)!;
        final copy = File(p.join(tempDir.path, 'copy_$run.sqlite'))
          ..writeAsBytesSync(entry.content as List<int>);
        await File(archive.path).delete();

        final db = sqlite3.open(copy.path);
        try {
          expect(
            db.select('PRAGMA integrity_check').first.values.first,
            'ok',
            reason: 'run $run',
          );
          expect(
            db
                .select(
                  'SELECT COUNT(DISTINCT n) AS c FROM write_load '
                  'WHERE id IN (0, $last)',
                )
                .first['c'],
            1,
            reason: 'run $run',
          );
          expect(
            db.select('SELECT COUNT(*) AS c FROM write_load').first['c'],
            rows,
            reason: 'run $run',
          );
        } finally {
          db.close();
        }
      }
    } finally {
      writing = false;
      await load;
    }
  });
}
