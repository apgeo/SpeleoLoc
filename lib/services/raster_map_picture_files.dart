import 'dart:async';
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
/// only when no row of either table names it. The same check serves a
/// documentation file's earlier content, which a sync leaves to no one.
///
/// Call [removeUnnamed] only once the change that let go of the names has
/// committed: a file removed under a transaction that then rolls back would
/// leave a map without its picture. A caller whose own transaction holds
/// changes that ask for removals runs it under [deferringRemovals].
class RasterMapPictureFiles {
  RasterMapPictureFiles(
    this._db, {
    required Future<Directory> Function() baseDir,
  }) : _baseDir = baseDir;

  final AppDatabase _db;
  final Future<Directory> Function() _baseDir;
  static final _log = AppLogger.of('RasterMapPictureFiles');

  // Keyed on the zone rather than on an instance: the repositories that ask
  // for removals inside someone else's transaction hold instances of their
  // own, and the caller that owns the transaction needs none.
  static final Object _deferredKey = Object();

  /// Runs [action], holding back every removal asked for inside it until it
  /// has finished, committed or not. Wrap a transaction in it, not the other
  /// way round. A held-back removal checks the names afresh, so a change
  /// that rolled back keeps its files.
  static Future<T> deferringRemovals<T>(Future<T> Function() action) async {
    final deferred = <Future<void> Function()>[];
    try {
      return await runZoned(action, zoneValues: {_deferredKey: deferred});
    } finally {
      // Back in the caller's zone: an enclosing scope takes them over.
      // A removal only tidies up after [action], so whatever one throws
      // (an Error too, from a database closed meanwhile) must neither
      // replace the outcome of [action] nor keep the others from running.
      for (final removal in deferred) {
        await _afterCommit(removal).catchError((Object e, StackTrace st) {
          _log.warning('a held-back file removal failed', e, st);
        });
      }
    }
  }

  static Future<void> _afterCommit(Future<void> Function() removal) async {
    final deferred = Zone.current[_deferredKey];
    if (deferred is List<Future<void> Function()>) {
      deferred.add(removal);
    } else {
      await removal();
    }
  }

  /// The folder a cave's pictures are stored in, relative to the documents
  /// folder.
  static String caveFolder(Uuid caveUuid) => 'cave_$caveUuid';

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
    await _afterCommit(() => _removeUnnamed(candidates));
  }

  /// Removes the picture folder of a deleted cave once nothing is left in
  /// it; a file a record still names keeps it. Never throws.
  Future<void> removeCaveFolderIfEmpty(Uuid caveUuid) => _afterCommit(() async {
    try {
      final base = (await _baseDir()).path;
      final path = containedDocumentsPath(base, caveFolder(caveUuid));
      if (path == null) return;
      final folder = Directory(path);
      if (!await folder.exists() || !await folder.list().isEmpty) return;
      await folder.delete();
    } on Exception catch (e, st) {
      _log.warning('a cave\'s picture folder was not removed', e, st);
    }
  });

  Future<void> _removeUnnamed(Set<String> candidates) async {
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
        _log.warning('a stored file was not removed', e, st);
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
