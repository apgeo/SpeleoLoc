import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show TableUpdateQuery, UpdateKind;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_sweeper.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement_repository.dart';

/// Finds the folder cached cave geometry is kept in.
///
/// Never under the documents folder: exports and archives take their files
/// from there, and these draw a whole cave. For the same reason it is one
/// that no backup copies.
final caveGeometryDirectoryProvider = Provider<Future<Directory> Function()>((
  ref,
) {
  final storage = ref.watch(deviceStorageProvider);
  return () async => Directory(
    p.join((await storage.noBackupDirectory()).path, 'cave_geometry'),
  );
});

/// One for the app: it keeps two reads of one file apart.
final caveGeometryCacheProvider = Provider<CaveGeometryCache>(
  (ref) =>
      CaveGeometryCache(directory: ref.watch(caveGeometryDirectoryProvider)),
);

final caveGeometrySweeperProvider = Provider<CaveGeometrySweeper>(
  (ref) => CaveGeometrySweeper(
    db: ref.watch(appDatabaseProvider),
    directory: ref.watch(caveGeometryDirectoryProvider),
    documentsDirectory: getApplicationDocumentsDirectory,
  ),
);

/// Sweeps the cached geometry after every FTP or SilexGIS sync run, either of
/// which can take survey models away, and when a document is deleted here.
/// Read once at start to keep it listening.
final caveGeometrySyncSweepProvider = Provider<void>((ref) {
  void sweep() => unawaited(ref.read(caveGeometrySweeperProvider).sweep());
  void afterRun(bool? wasRunning, bool running) {
    if (wasRunning == true && !running) sweep();
  }

  // From the database and not from whoever deletes, which are several. Sweeps
  // asked for in a burst are folded into two at most.
  StreamSubscription<void>? deletions;
  ref.onDispose(() => deletions?.cancel());
  ref.listen<AppDatabase>(appDatabaseProvider, (_, db) {
    unawaited(deletions?.cancel());
    deletions = db
        .tableUpdates(
          TableUpdateQuery.onTable(
            db.documentationFiles,
            limitUpdateKind: UpdateKind.delete,
          ),
        )
        .listen((_) => sweep());
  }, fireImmediately: true);

  ref.listen<bool>(
    ftpSyncControllerProvider.select((c) => c.isRunning),
    afterRun,
  );
  ref.listen<bool>(
    silexgisSyncControllerProvider.select((c) => c.isRunning),
    afterRun,
  );
});

final entrancePlacementRepositoryProvider =
    Provider<EntrancePlacementRepository>(
      (ref) => EntrancePlacementRepository(
        ref.watch(appDatabaseProvider),
        places: ref.watch(cavePlaceRepositoryProvider),
        mappings: ref.watch(placeStationMappingRepositoryProvider),
        clock: ref.watch(clockProvider),
      ),
    );
