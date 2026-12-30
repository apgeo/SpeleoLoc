import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:speleoloc/app.dart';
import 'package:speleoloc/app_bootstrap.dart';
import 'package:speleoloc/providers/active_trip_reconciler_provider.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/database_swap_providers.dart';
import 'package:speleoloc/providers/ftp_sync_attendance_provider.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/services/archive/stale_part_file_sweeper.dart';
import 'package:speleoloc/services/cave_geometry/earlier_cave_geometry.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';
import 'package:speleoloc/services/database_swap/set_aside_database_pruner.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/startup/startup_recovery.dart';
import 'package:speleoloc/services/startup/startup_sequence.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_seed.dart';
import 'package:speleoloc/services/terrain_scene/terrain_licences.dart';
import 'package:speleoloc/state/theme_mode_notifier.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/app_start_counter.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/crash_reporting_options.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/navigator_key.dart';
import 'package:speleoloc/widgets/app_global_menu.dart';
import 'package:speleoloc/widgets/beacon_detection_screen_host.dart';

// DSN is injected at build time: --dart-define=SENTRY_DSN=https://...
// An empty DSN means Sentry.init is a no-op, so debug/CI builds without
// a DSN work normally without any changes here.
const _sentryDsn = String.fromEnvironment('SENTRY_DSN');

void main() async {
  const sentryDsn = _sentryDsn;

  await SentryFlutter.init(
    (options) => configureCrashReporting(options, dsn: sentryDsn),
    appRunner: () => _runApp(),
  );
}

Future<void> _runApp() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize unified logging facade before anything else emits output.
  // The AppLogger listener forwards WARNING+ records to Sentry automatically.
  AppLogger.init();

  // A release built without a DSN ships with no crash reporting at all —
  // surface the omission in the device log so it gets noticed.
  if (kReleaseMode && _sentryDsn.isEmpty) {
    AppLogger.of(
      'Main',
    ).warning('SENTRY_DSN is empty: crash reporting is disabled');
  }

  // Create the root Riverpod container. The same instance is shared with the
  // widget tree via `UncontrolledProviderScope`, and with imperative services
  // (e.g. [CaveTripService]) via [rootContainer] from service_locator.dart.
  final container = ProviderContainer();
  initRootContainer(container);
  registerTerrainLicences(() => container.read(bundledAssetLoaderProvider));

  final beaconScreens = BeaconDetectionScreenHost(
    navigator: navigatorKey,
    trips: () => container.read(caveTripServiceProvider),
    rasterMaps: () => container.read(rasterMapRepositoryProvider),
    definitions: () => container.read(definitionRepositoryProvider),
    lastLocated: container.read(lastLocatedPlaceProvider),
  );
  container.read(beaconDetectionServiceProvider).attach(beaconScreens);
  container
      .read(beaconAlertNotifierProvider)
      .attachPlaceOpener(beaconScreens.openPlacePage);

  final swap = container.read(liveDatabaseSwapProvider);
  await startApp(
    start: () => _startServices(container, swap),
    prepareRetry: swap.reopenLiveDatabase,
    recovery: DatabaseStartupRecovery(swap),
    app: () => UncontrolledProviderScope(
      container: container,
      child: const SpeleoLocApp(),
    ),
  );
}

/// Everything that must be ready before the first screen. Any step may
/// throw; [startApp] then shows the start-up failure screen.
Future<void> _startServices(
  ProviderContainer container,
  LiveDatabaseSwap swap,
) => runStartupSequence(
  loadStrings: LocServ.inst.load,
  prepareFiles: () => _prepareFiles(swap),
  countStart: _countStart,
  readLanguage: () => _readSavedLanguage(container),
  applyLanguage: LocServ.inst.setLocale,
  startServices: () => _startDatabaseServices(container),
);

Future<void> _prepareFiles(LiveDatabaseSwap swap) async {
  // Before anything opens the database: a swap cut short by a kill left the
  // caver's previous database aside, and it goes back now.
  await swap.recoverInterruptedSwap();
  // Only after the recovery, which may have set a copy aside just now.
  await const SetAsideDatabasePruner().prune(await swap.liveDatabaseFile());
  // Before anything can start writing files, so no write of this run is
  // taken for a stale one.
  await const StalePartFileSweeper().sweep(getApplicationDocumentsDirectory);
}

/// Only statistics: a full disk must not stop the app over it.
Future<void> _countStart() async {
  try {
    await AppStartCounter.increment();
  } catch (e, st) {
    AppLogger.of('Main').warning('Start count could not be saved', e, st);
  }
}

/// The saved language, applied before the widget tree is built.
Future<String?> _readSavedLanguage(ProviderContainer container) async {
  try {
    return await container
        .read(configurationRepositoryProvider)
        .readString(appLanguageKey);
  } catch (e, st) {
    // A database that does not open fails again in the steps after this
    // one, and those stop the start; the default locale serves until then.
    AppLogger.of('Main').warning(
      'Saved language preference could not be loaded; using default locale',
      e,
      st,
    );
    return null;
  }
}

/// Read before the first frame, so a caver who chose dark is not shown a
/// light screen first. A failed read leaves the default theme; the
/// provider reports it and the setting can be chosen again.
Future<void> _loadThemeMode(ProviderContainer container) async {
  try {
    await container.read(themeModeProvider.future);
  } catch (e, st) {
    AppLogger.of(
      'Main',
    ).warning('Saved theme could not be loaded; using the light one', e, st);
  }
}

/// The steps that need the database open and the strings loaded.
Future<void> _startDatabaseServices(ProviderContainer container) async {
  // Load persisted menu mode preference (popup vs drawer).
  await initAppMenuMode();
  await _loadThemeMode(container);

  // Ensure device + current-user identity is loaded before anything can
  // record a change_log row (attribution + device filtering depend on it).
  // The provider kicks this off fire-and-forget; awaiting the same cached
  // future here guarantees it has actually finished.
  await container.read(currentUserServiceProvider).initialize();

  await container.read(caveTripServiceProvider).initActiveTrip();
  container.read(activeTripSyncReconcilerProvider);
  container.read(ftpSyncAttendanceProvider);
  container.read(caveGeometrySyncSweepProvider);
  // Not waited for: it may have files to hash, and nothing needs it done.
  unawaited(container.read(caveGeometrySweeperProvider).sweep());
  unawaited(removeEarlierCaveGeometry(getApplicationSupportDirectory));
  unawaited(container.read(terrainAreaStoreProvider).sweep());

  // Builds that bake in a shared sync endpoint install it here; a build
  // without one does nothing. Failure must not block startup — the user can
  // always configure the endpoint by hand.
  try {
    await ensureSeededFtpProfile(
      container.read(ftpProfileRepositoryProvider),
      hostKeys: container.read(ftpHostKeyStoreProvider),
    );
  } catch (e, st) {
    AppLogger.of(
      'Main',
    ).warning('Seeding the built-in FTP profile failed', e, st);
  }
}
