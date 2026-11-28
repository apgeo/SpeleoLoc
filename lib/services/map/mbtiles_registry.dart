import 'dart:async';
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/services/map/mbtiles_reader.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/name_order.dart';

/// Why an MBTiles import could not complete. Carried by
/// [MbTilesImportException] so the UI can show a specific message and, for
/// [alreadyExists], offer to overwrite.
enum MbTilesImportError { wrongExtension, notReadable, alreadyExists }

class MbTilesImportException implements Exception {
  final MbTilesImportError error;
  final String? fileName;

  const MbTilesImportException(this.error, {this.fileName});

  @override
  String toString() => 'MbTilesImportException($error, $fileName)';
}

/// Summary of one discovered `.mbtiles` file: enough to list it in the
/// layer picker and settings without keeping the SQLite handle open.
class MbTilesDescriptor {
  final String fileName;
  final String path;
  final MbTilesMetadata metadata;

  const MbTilesDescriptor({
    required this.fileName,
    required this.path,
    required this.metadata,
  });

  /// Display name: the metadata `name` when present, else the file name.
  String get displayName => (metadata.name?.trim().isNotEmpty ?? false)
      ? metadata.name!.trim()
      : fileName;
}

/// A file in the scan folder was replaced or removed. Whoever holds a
/// reader on [path] must drop it: after a replace the handle still reads the
/// old content, after a removal it pins disk space nobody can see.
class MbTilesFileChange {
  final String path;
  final bool removed;

  const MbTilesFileChange({required this.path, required this.removed});

  String get fileName => p.basename(path);
}

/// Discovers MBTiles files dropped into the app-managed `mbtiles/` folder
/// inside the application documents directory (next to the app database).
/// See docs/workflows/mbtiles-layers.md for the user-facing workflow.
class MbTilesRegistry {
  MbTilesRegistry({
    @visibleForTesting Future<void> Function(String from, String to)? copyFile,
  }) : _copyFile = copyFile ?? _defaultCopy;

  static const String directoryName = 'mbtiles';

  /// Suffix of the file an import copies into before renaming it into
  /// place. Scans never list it, so a half-written copy is never opened.
  static const String partSuffix = '.part';

  static Future<void> _defaultCopy(String from, String to) async {
    await File(from).copy(to);
  }

  final Future<void> Function(String from, String to) _copyFile;
  final _log = AppLogger.of('MbTilesRegistry');
  final _changes = StreamController<MbTilesFileChange>.broadcast();

  /// Paths of `.part` files an import of this process is writing right
  /// now, which a scan must not mistake for leftovers.
  final Set<String> _partsInFlight = {};

  /// Emits after an import replaced a file or a file was removed.
  Stream<MbTilesFileChange> get changes => _changes.stream;

  void dispose() {
    unawaited(_changes.close());
  }

  void _emit(MbTilesFileChange change) {
    if (!_changes.isClosed) _changes.add(change);
  }

  /// Returns the scan folder, creating it on first use so users can find
  /// it via a file manager even before dropping any file in.
  Future<Directory> ensureDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(
      '${docs.path}${Platform.pathSeparator}$directoryName',
    );
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  /// Scans the folder for `*.mbtiles` files and reads each one's metadata.
  /// Unreadable/corrupt files are skipped with a warning rather than
  /// failing the whole scan.
  Future<List<MbTilesDescriptor>> scan() async {
    final dir = await ensureDirectory();
    final result = <MbTilesDescriptor>[];
    for (final entity in dir.listSync()) {
      if (entity is! File) continue;
      if (entity.path.toLowerCase().endsWith('.mbtiles$partSuffix')) {
        _removeLeftoverPart(entity);
        continue;
      }
      if (!entity.path.toLowerCase().endsWith('.mbtiles')) continue;
      final fileName = entity.uri.pathSegments.last;
      try {
        final reader = MbTilesReader.open(entity.path);
        try {
          result.add(
            MbTilesDescriptor(
              fileName: fileName,
              path: entity.path,
              metadata: reader.metadata,
            ),
          );
        } finally {
          reader.dispose();
        }
      } catch (e, st) {
        _log.warning('Skipping unreadable MBTiles file $fileName', e, st);
      }
    }
    result.sort((a, b) => compareNames(a.displayName, b.displayName));
    return result;
  }

  /// A `.part` file no import is writing was left by a copy the app did
  /// not live to finish; it can be hundreds of megabytes on a phone.
  void _removeLeftoverPart(File part) {
    if (_partsInFlight.contains(part.path)) return;
    try {
      part.deleteSync();
    } catch (e, st) {
      _log.warning('Could not remove leftover ${part.path}', e, st);
    }
  }

  /// Removes [fileName] from the scan folder and reports it on [changes],
  /// so whoever holds a reader on it closes that reader. A file that is
  /// already gone is not an error.
  Future<void> delete(String fileName) async {
    // The name comes from a scan; anything else must not reach outside
    // the folder or remove a file the folder does not list.
    if (p.basename(fileName) != fileName ||
        !fileName.toLowerCase().endsWith('.mbtiles')) {
      throw ArgumentError.value(fileName, 'fileName', 'not an MBTiles name');
    }
    final dir = await ensureDirectory();
    final file = File(p.join(dir.path, fileName));
    if (file.existsSync()) await file.delete();
    _emit(MbTilesFileChange(path: file.path, removed: true));
  }

  /// Copies the `.mbtiles` file at [sourcePath] into the scan folder.
  ///
  /// [sourcePath] is the cached copy handed back by the system document
  /// picker, so the copy needs no storage permission (the picker granted
  /// per-file access) and the destination is app-private storage. This is
  /// the supported way to add files on Android/iOS, where the scan folder
  /// itself is not reachable by a file manager — especially for
  /// debug/sideloaded installs.
  ///
  /// Throws [MbTilesImportException] when the file is not an `.mbtiles`
  /// file, is not a readable MBTiles database, or already exists and
  /// [overwrite] is false. Returns the imported file's descriptor.
  Future<MbTilesDescriptor> importFromPath(
    String sourcePath, {
    bool overwrite = false,
  }) async => importIntoDirectory(
    await ensureDirectory(),
    sourcePath,
    overwrite: overwrite,
  );

  /// Directory-explicit core of [importFromPath], separated so it can be
  /// exercised without the `path_provider` platform channel.
  @visibleForTesting
  Future<MbTilesDescriptor> importIntoDirectory(
    Directory dir,
    String sourcePath, {
    bool overwrite = false,
  }) async {
    final fileName = p.basename(sourcePath);
    if (!fileName.toLowerCase().endsWith('.mbtiles')) {
      throw MbTilesImportException(
        MbTilesImportError.wrongExtension,
        fileName: fileName,
      );
    }

    // Validate it is a readable MBTiles database before copying, so a bad
    // file never lands in the folder to be skipped on every later scan.
    final MbTilesMetadata metadata;
    try {
      final reader = MbTilesReader.open(sourcePath);
      try {
        metadata = reader.metadata;
      } finally {
        reader.dispose();
      }
    } catch (e, st) {
      _log.warning('Rejected unreadable MBTiles import $fileName', e, st);
      throw MbTilesImportException(
        MbTilesImportError.notReadable,
        fileName: fileName,
      );
    }

    final target = File(p.join(dir.path, fileName));
    if (target.existsSync() && !overwrite) {
      throw MbTilesImportException(
        MbTilesImportError.alreadyExists,
        fileName: fileName,
      );
    }

    // The copy lands under a name no scan lists and is renamed into place
    // only once complete, so an interrupted copy never leaves a truncated
    // file that later opens as a corrupt map. The rename also keeps a
    // reader that is still open on the old file safe: on Android and iOS
    // its handle stays on the old content instead of watching the file
    // being rewritten under it.
    final part = File('${target.path}$partSuffix');
    _partsInFlight.add(part.path);
    try {
      await _copyFile(sourcePath, part.path);
      await part.rename(target.path);
    } catch (_) {
      try {
        if (part.existsSync()) part.deleteSync();
      } catch (e, st) {
        _log.warning('Could not remove ${part.path}', e, st);
      }
      rethrow;
    } finally {
      _partsInFlight.remove(part.path);
    }
    _emit(MbTilesFileChange(path: target.path, removed: false));
    return MbTilesDescriptor(
      fileName: fileName,
      path: target.path,
      metadata: metadata,
    );
  }
}
