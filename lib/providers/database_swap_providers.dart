import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/database_swap/database_file_restore.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';

/// The one way the app replaces its live database file.
///
/// Watches nothing built on the database: a swap invalidates those, and the
/// swap in progress must not be rebuilt under itself.
final liveDatabaseSwapProvider = Provider<LiveDatabaseSwap>(
  (ref) => LiveDatabaseSwap(
    isSyncRunning: () =>
        ref.read(ftpSyncControllerProvider).isRunning ||
        ref.read(silexgisSyncControllerProvider).isRunning,
    // The trip service is rebuilt on the new database with no trip active;
    // its stored trip is read once the device's own settings are back.
    onSettled: () {
      // Here and not when the new database is installed: its files are copied
      // in only after that. Not waited for: it may have files to hash.
      unawaited(ref.read(caveGeometrySweeperProvider).sweep());
      return ref.read(caveTripServiceProvider).initActiveTrip();
    },
  ),
);

final databaseFileRestoreProvider = Provider<DatabaseFileRestore>(
  (ref) => DatabaseFileRestore(
    swap: ref.watch(liveDatabaseSwapProvider),
    silexgisTokens: ref.watch(silexgisTokenStoreProvider),
    silexgisSignIns: ref.watch(silexgisAuthRegistryProvider),
    // Touches only the keystore, so the repository of whichever database is
    // open at the time will do.
    adoptFtpProfiles: (profileUuid) =>
        ref.read(ftpProfileRepositoryProvider).forgetSecrets(profileUuid),
  ),
);
