import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/utils/app_logger.dart';

final _log = AppLogger.of('TileCacheLocation');

/// The name of the online tile cache's folder.
const String tileCacheFolderName = 'tile_cache';

/// The folder the online tile cache lives in on [platform].
///
/// On iOS the application support folder goes into the device's backups,
/// and a cache of tiles any phone can fetch again has no place there; the
/// caches folder is left out of them. The cache earlier versions kept in the
/// support folder is removed (it is only a cache), and [onRemovingEarlier] is
/// handed that removal for a caller that waits for it. Android keeps no
/// backup of this app, so there the cache stays
/// where it was rather than in a folder the system empties when space runs
/// short.
Future<Directory> tileCacheRoot({
  required TargetPlatform platform,
  required Future<Directory> Function() supportDir,
  required Future<Directory> Function() cachesDir,
  void Function(Future<void> removedEarlier)? onRemovingEarlier,
}) async {
  final inSupport = Directory(
    p.join((await supportDir()).path, tileCacheFolderName),
  );
  if (platform != TargetPlatform.iOS) return inSupport;
  // Not waited for: a large cache takes a while to remove, and the map
  // needs only the new folder.
  final removal = _removeEarlier(inSupport);
  onRemovingEarlier?.call(removal);
  return Directory(p.join((await cachesDir()).path, tileCacheFolderName));
}

Future<void> _removeEarlier(Directory earlier) async {
  try {
    if (await earlier.exists()) await earlier.delete(recursive: true);
  } on FileSystemException catch (e, st) {
    // Left where it was, it only takes space.
    _log.warning('the earlier tile cache was not removed', e, st);
  }
}
