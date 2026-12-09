import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/storage/database_file_export_service.dart';
import 'package:speleoloc/services/storage/database_snapshot_exporter.dart';

/// The exporter a screen reads snapshots the database it was built on,
/// with the dialog titles the screen passes. The database is empty and
/// in memory.
void main() {
  test('exports a snapshot of the bound database', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final files = _RecordingSnapshots();

    final saved = await DatabaseSnapshotExporter(
      db,
      files: files,
    ).export(folderDialogTitle: 'folder', saveDialogTitle: 'save');

    expect(saved, '/invented/export.sqlite');
    expect(files.databases.single, same(db));
    expect(files.titles.single, ('folder', 'save'));
  });
}

class _RecordingSnapshots implements DatabaseFileExportService {
  final databases = <AppDatabase>[];
  final titles = <(String, String)>[];

  @override
  Future<String?> exportSnapshot(
    AppDatabase database, {
    required String folderDialogTitle,
    required String saveDialogTitle,
  }) async {
    databases.add(database);
    titles.add((folderDialogTitle, saveDialogTitle));
    return '/invented/export.sqlite';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
