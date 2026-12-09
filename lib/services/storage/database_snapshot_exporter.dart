import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/storage/database_file_export_service.dart';

/// Saves a snapshot of the database the app has open, wherever the caver
/// picks. Bound to that database so a screen can offer the export without
/// holding the database itself.
class DatabaseSnapshotExporter {
  final AppDatabase _database;
  final DatabaseFileExportService _files;

  const DatabaseSnapshotExporter(
    this._database, {
    DatabaseFileExportService files = const DatabaseFileExportService(),
  }) : _files = files;

  /// Returns where the copy went, or null when the caver cancelled. See
  /// [DatabaseFileExportService.exportSnapshot].
  Future<String?> export({
    required String folderDialogTitle,
    required String saveDialogTitle,
  }) => _files.exportSnapshot(
    _database,
    folderDialogTitle: folderDialogTitle,
    saveDialogTitle: saveDialogTitle,
  );
}
