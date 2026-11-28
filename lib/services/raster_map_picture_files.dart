import 'dart:io';

import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/contained_path.dart';

/// Removes raster map pictures that no record names any more.
///
/// A map's picture is a scan that easily runs to a hundred megabytes, and
/// once its map is deleted, or shows another picture, nothing else ever
/// reads or removes it. Two maps of one cave can share a picture (one per map
/// type), and a documentation file may name the same path, so a file goes
/// only when no row of either table names it.
///
/// Call [removeUnnamed] only once the change that let go of the names has
/// committed: a file removed under a transaction that then rolls back would
/// leave a map without its picture.
class RasterMapPictureFiles {
  RasterMapPictureFiles(
    this._db, {
    required Future<Directory> Function() baseDir,
  }) : _baseDir = baseDir;

  final AppDatabase _db;
  final Future<Directory> Function() _baseDir;
  final _log = AppLogger.of('RasterMapPictureFiles');

  /// Every file name a raster map names now.
  Future<Set<String>> named() async {
    final rows = await _db
        .customSelect('SELECT DISTINCT file_name FROM raster_maps')
        .get();
    return <String>{for (final row in rows) row.read<String>('file_name')};
  }

  /// Deletes each of [fileNames] that no raster map or documentation file
  /// names. Never throws: the records are already gone, and a file left
  /// behind only takes space.
  Future<void> removeUnnamed(Iterable<String> fileNames) async {
    final candidates = fileNames.toSet();
    if (candidates.isEmpty) return;
    final String base;
    try {
      base = (await _baseDir()).path;
    } on Exception catch (e, st) {
      _log.warning('the documents folder could not be found', e, st);
      return;
    }
    for (final name in candidates) {
      try {
        if (await _isNamed(name)) continue;
        final path = containedDocumentsPath(base, name);
        if (path == null) continue;
        final file = File(path);
        if (await file.exists()) await file.delete();
      } on Exception catch (e, st) {
        _log.warning('a raster map picture was not removed', e, st);
      }
    }
  }

  Future<bool> _isNamed(String fileName) async {
    final row = await _db
        .customSelect(
          'SELECT 1 FROM raster_maps WHERE file_name = ?1 '
          'UNION ALL SELECT 1 FROM documentation_files WHERE file_name = ?1 '
          'LIMIT 1',
          variables: [Variable<String>(fileName)],
        )
        .getSingleOrNull();
    return row != null;
  }
}
