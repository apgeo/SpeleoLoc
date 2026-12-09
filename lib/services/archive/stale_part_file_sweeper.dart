import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/part_file_write.dart';

/// Deletes the `.part` files that a run killed mid-write left beside the
/// documentation files, map images and beacon photos.
///
/// The next write of the same file overwrites its `.part`, but one for a
/// file that no later archive carries would stay for good. Run it only
/// while nothing in this process writes those folders, as at start-up; the
/// age threshold covers a write in another process, since a live write
/// keeps touching its file. Only the folders themselves are looked at, not
/// their subfolders, and names starting with a dot are left alone: server
/// fetches gather resumable partials there under such names, and keep them
/// for days by rules of their own.
class StalePartFileSweeper {
  const StalePartFileSweeper({
    Clock clock = const SystemClock(),
    this.olderThan = const Duration(days: 1),
  }) : _clock = clock;

  final Clock _clock;
  final Duration olderThan;

  static final _log = AppLogger.of('StalePartFileSweeper');

  /// The folders under the documents folder that hold written-through
  /// files, besides the `cave_<uuid>` folders of map images.
  static const List<String> _folders = ['documentation_files', 'beacon_photos'];
  static const String _caveFolderPrefix = 'cave_';

  /// Sweeps the folders under the documents folder [documents] resolves.
  /// Returns how many files went. Never throws: a file that cannot be
  /// deleted now is tried again next time.
  Future<int> sweep(Future<Directory> Function() documents) async {
    try {
      final base = await documents();
      if (!await base.exists()) return 0;
      final before = _clock.now().subtract(olderThan);
      var swept = 0;
      for (final folder in await _foldersUnder(base)) {
        swept += await _sweepFolder(folder, before);
      }
      if (swept > 0) _log.info('Deleted $swept stale .part file(s)');
      return swept;
    } catch (e, st) {
      _log.warning('Stale .part files could not be swept', e, st);
      return 0;
    }
  }

  static Future<List<Directory>> _foldersUnder(Directory base) async {
    final folders = [
      for (final name in _folders) Directory(p.join(base.path, name)),
    ];
    await for (final entity in base.list(followLinks: false)) {
      if (entity is Directory &&
          p.basename(entity.path).startsWith(_caveFolderPrefix)) {
        folders.add(entity);
      }
    }
    return folders;
  }

  static Future<int> _sweepFolder(Directory folder, DateTime before) async {
    if (!await folder.exists()) return 0;
    var swept = 0;
    await for (final entity in folder.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is! File ||
          name.startsWith('.') ||
          !name.endsWith(partFileSuffix)) {
        continue;
      }
      try {
        if ((await entity.lastModified()).isBefore(before)) {
          await entity.delete();
          swept++;
        }
      } on FileSystemException catch (e) {
        _log.fine('could not sweep ${entity.path}', e);
      }
    }
    return swept;
  }
}
