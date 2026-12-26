import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:speleoloc/utils/app_logger.dart';

/// Removes the folder development builds cached cave geometry in, before it
/// moved to one that no backup copies. It is only a cache, so nothing is
/// brought over. Never throws: a folder left behind is tried again next time.
Future<void> removeEarlierCaveGeometry(
  Future<Directory> Function() supportDir,
) async {
  try {
    final folder = Directory(
      p.join((await supportDir()).path, 'cave_geometry'),
    );
    if (await folder.exists()) await folder.delete(recursive: true);
  } on FileSystemException catch (e, st) {
    AppLogger.of(
      'EarlierCaveGeometry',
    ).warning('The earlier cave geometry was not removed', e, st);
  }
}
