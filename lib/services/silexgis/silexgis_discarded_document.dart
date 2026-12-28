import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_file_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_staged_upload_repository.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/contained_path.dart';

/// What one document left on the device, read before its rows go.
class SilexgisDocumentRemains {
  const SilexgisDocumentRemains({required this.documentUuid, this.fileName});

  final Uuid documentUuid;

  /// The stored file, fetched from a server or the caver's own.
  final String? fileName;
}

/// Clears what a document thrown away on this device leaves behind: the
/// stored file, its entry among the server copies, and bytes staged for it on
/// the installation.
///
/// The caver's own file goes too: the question they answered says that
/// deleting removes it from the device, and without its record nothing in the
/// app would lead to the file again. A file another document names stays.
class SilexgisDiscardedDocument {
  SilexgisDiscardedDocument({
    required AppDatabase db,
    required SilexgisFileCopyRepository copies,
    required SilexgisStagedUploadRepository staged,
    required Future<Directory> Function() baseDir,
  }) : _db = db,
       _copies = copies,
       _staged = staged,
       _baseDir = baseDir;

  final AppDatabase _db;
  final SilexgisFileCopyRepository _copies;
  final SilexgisStagedUploadRepository _staged;
  final Future<Directory> Function() _baseDir;
  final _log = AppLogger.of('SilexgisDiscardedDocument');

  /// What [documentUuid] holds now. Read before its rows are deleted.
  Future<SilexgisDocumentRemains> of(Uuid documentUuid) async {
    final row = await (_db.select(
      _db.documentationFiles,
    )..where((t) => t.uuid.equalsValue(documentUuid))).getSingleOrNull();
    return SilexgisDocumentRemains(
      documentUuid: documentUuid,
      fileName: row?.fileName,
    );
  }

  /// Clears [remains] once the document's rows are gone.
  Future<void> clear(
    String profileUuid,
    SilexgisDocumentRemains remains,
  ) async {
    await _staged.abandon(profileUuid, remains.documentUuid);
    await _copies.forget(remains.documentUuid);
    if (remains.fileName case final name?) {
      await _deleteUnlessNamed(name);
    }
  }

  Future<void> _deleteUnlessNamed(String fileName) async {
    // Two records can share one stored file after a merge, and a deleted
    // record kept for sync still points at its file.
    final others =
        await (_db.select(_db.documentationFiles)
              ..where((t) => t.fileName.equals(fileName))
              ..limit(1))
            .get();
    if (others.isNotEmpty) return;
    final base = await _baseDir();
    final path = containedDocumentsPath(base.path, fileName);
    final folder = p.join(base.path, SilexgisDocumentFileStore.storageSubDir);
    if (path == null || !p.isWithin(folder, path)) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e) {
      // The record is gone already; a file left behind only takes space.
      _log.warning('a discarded file was not deleted: ${e.message}');
    }
  }
}
