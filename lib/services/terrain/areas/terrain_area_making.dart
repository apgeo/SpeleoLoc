import 'dart:io';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:sqlite3/sqlite3.dart';

/// What the download of an area has in common, whichever source it is from:
/// room for it, a draft that is always cleared away, and failures of the disk
/// told as a [TerrainDownloadException].
class TerrainAreaMaking {
  const TerrainAreaMaking({
    required TerrainAreaStore store,
    required Future<int?> Function() freeBytes,
  }) : _store = store,
       _freeBytes = freeBytes;

  final TerrainAreaStore _store;
  final Future<int?> Function() _freeBytes;

  static const int _sqliteFull = 13;

  /// The same number on Android, iOS and Linux.
  static const int _noSpaceLeft = 28;

  /// Runs [make] on a draft of the area [key].
  Future<T> run<T>(
    TerrainAreaKey key, {
    required int neededBytes,
    required Future<T> Function(TerrainAreaDraft draft) make,
  }) async {
    try {
      final free = await _freeBytes();
      if (free != null && free < neededBytes) {
        throw const TerrainDownloadException(TerrainDownloadProblem.diskFull);
      }
      final draft = await _store.beginDraft(key);
      try {
        return await make(draft);
      } finally {
        await draft.end();
      }
    } on TerrainDownloadException {
      rethrow;
    } on SqliteException catch (e) {
      throw TerrainDownloadException(
        e.resultCode == _sqliteFull
            ? TerrainDownloadProblem.diskFull
            : TerrainDownloadProblem.storage,
        e,
      );
    } on FileSystemException catch (e) {
      throw TerrainDownloadException(
        e.osError?.errorCode == _noSpaceLeft
            ? TerrainDownloadProblem.diskFull
            : TerrainDownloadProblem.storage,
        e,
      );
    }
  }

  /// Puts the finished file of [draft] in the store.
  Future<void> publish(TerrainAreaDraft draft, DownloadCancel cancel) async {
    if (await draft.publish(cancel)) return;
    throw TerrainDownloadException(
      cancel.isCancelled
          ? TerrainDownloadProblem.cancelled
          : TerrainDownloadProblem.storage,
    );
  }
}
