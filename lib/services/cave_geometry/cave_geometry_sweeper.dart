import 'dart:io';

import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_files.dart';
import 'package:speleoloc/services/cave_model/cave_model_locator.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/coalescing_runner.dart';
import 'package:speleoloc/utils/contained_path.dart';
import 'package:speleoloc/utils/file_digest.dart';

/// Removes the cached geometry of survey files that no document holds any
/// more.
///
/// An entry draws the whole cave, so it must not outlast a document that a
/// server withdrew, a peer or the caver deleted, or a replaced database no
/// longer has. Those go by different ways, some of which write to the
/// database directly, so the rule looks at what is left rather than at what
/// went.
class CaveGeometrySweeper {
  CaveGeometrySweeper({
    required AppDatabase db,
    required Future<Directory> Function() directory,
    required Future<Directory> Function() documentsDirectory,
  }) : _db = db,
       _directory = directory,
       _documentsDirectory = documentsDirectory;

  final AppDatabase _db;
  final Future<Directory> Function() _directory;
  final Future<Directory> Function() _documentsDirectory;
  late final CoalescingRunner _runner = CoalescingRunner(_sweep);

  static final _log = AppLogger.of('CaveGeometrySweeper');

  /// Completes once a sweep that started after this call is over. Never
  /// throws: what is not removed now is looked at again next time.
  Future<void> sweep() => _runner.request();

  Future<void> _sweep() async {
    try {
      final folder = await _directory();
      if (!await folder.exists()) return;
      // Before the documents are read: an entry made meanwhile, for a
      // document that has just come, is then not among these.
      final entries = <String, List<File>>{};
      await for (final entity in folder.list(followLinks: false)) {
        final hash = CaveGeometryFiles.hashIn(entity.path);
        if (entity is File && hash != null) {
          entries.putIfAbsent(hash, () => []).add(entity);
        }
      }
      if (entries.isEmpty) return;
      final unheld = await _withoutDocument(entries.keys.toSet());
      for (final hash in unheld) {
        for (final file in entries[hash]!) {
          await _delete(file);
        }
      }
      if (unheld.isNotEmpty) {
        _log.info('Removed the geometry of ${unheld.length} survey file(s)');
      }
    } catch (e, st) {
      // Whether a document is left is then not known, so everything stays.
      _log.warning('Cached cave geometry could not be swept', e, st);
    }
  }

  Future<Set<String>> _withoutDocument(Set<String> hashes) async {
    // A row a peer deleted may stay, marked, and its file with it.
    final documents = await (_db.select(
      _db.documentationFiles,
    )..where((d) => d.deletedAt.isNull())).get();
    final left = {...hashes};
    for (final document in documents) {
      left.remove(document.fileHash?.toLowerCase());
    }
    if (left.isEmpty) return left;
    // Older and imported rows can lack the hash or hold one of an earlier
    // content, so before anything goes the files themselves are asked.
    final base = (await _documentsDirectory()).path;
    for (final document in documents) {
      if (SurveyModelFormat.fromFileName(document.fileName) == null &&
          document.fileType != CaveModelLocator.fileType) {
        continue;
      }
      final path = containedDocumentsPath(base, document.fileName);
      if (path == null || !await File(path).exists()) continue;
      left.remove((await FileDigest.of(path)).sha256Hex);
      if (left.isEmpty) break;
    }
    return left;
  }

  static Future<void> _delete(File file) async {
    try {
      await file.delete();
    } on FileSystemException catch (e) {
      _log.fine('could not delete a cached file', e);
    }
  }
}
