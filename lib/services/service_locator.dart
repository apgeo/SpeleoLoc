/// Legacy global accessors, kept while code migrates to Riverpod providers.
///
/// New code should depend on the matching Riverpod provider from
/// [lib/providers/providers.dart](providers.dart) via `ref.read`/`ref.watch`.
/// These top-level accessors are a stop-gap so imperative services and
/// non-widget code (e.g. [CaveTripService.instance]) can still reach
/// repositories during migration. They resolve against the root
/// [ProviderContainer] created in `main.dart`.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/cave_trip_service.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/place_code/place_code_service.dart';
import 'package:speleoloc/services/place_code/batch/place_code_batch_runner.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/app_logger.dart';

/// Root [ProviderContainer] assigned once in `main.dart` and shared with the
/// widget tree via `UncontrolledProviderScope`. Throws if accessed before
/// [initRootContainer] has run.
ProviderContainer get rootContainer {
  final c = _rootContainer;
  if (c == null) {
    throw StateError(
      'rootContainer accessed before initRootContainer() was called.',
    );
  }
  return c;
}

ProviderContainer? _rootContainer;

void initRootContainer(ProviderContainer container) {
  _rootContainer = container;
}

/// Swaps the process-wide [appDatabase] after a restore/import/reinitialize.
///
/// Never reassign the [appDatabase] global directly for a swap:
/// [appDatabaseProvider] (and everything built on it — repositories,
/// services, drift-backed streams) caches the instance captured at first
/// read and would keep serving the old, closed database. This chokepoint
/// assigns the global and invalidates the provider so all dependents are
/// rebuilt against the new instance on their next use.
void replaceAppDatabase(AppDatabase newDb) {
  installAppDatabaseBeforeStart(newDb);
  for (final callback in List.of(_onAppDatabaseReplaced)) {
    try {
      callback();
    } catch (e, st) {
      // A broken listener must not abort the swap mid-restore.
      AppLogger.of(
        'service_locator',
      ).warning('onAppDatabaseReplaced listener failed', e, st);
    }
  }
}

/// Installs [newDb] like [replaceAppDatabase], without telling the
/// [onAppDatabaseReplaced] listeners: for a database opened again after the
/// app failed to start. The listeners restart what runs on the started app's
/// data, and the app has not started; what they would start then runs under
/// the failure screen, against a database that may not open, and alongside
/// the start-up being retried.
void installAppDatabaseBeforeStart(AppDatabase newDb) {
  appDatabase = newDb;
  _rootContainer?.invalidate(appDatabaseProvider);
}

final List<void Function()> _onAppDatabaseReplaced = [];

/// Registers [callback] to run after every [replaceAppDatabase] swap.
///
/// For long-lived imperative singletons whose drift `watch()` streams are
/// bound to the old instance: provider dependents rewire themselves via the
/// invalidation above, but a plain subscription must re-subscribe itself.
void onAppDatabaseReplaced(void Function() callback) {
  _onAppDatabaseReplaced.add(callback);
}

// Convenience shortcuts matching the previous `service_locator.dart` globals.
// Prefer `ref.read(xxxProvider)` inside widgets; use these only in code that
// has no access to a `Ref`.
ICaveRepository get caveRepository =>
    rootContainer.read(caveRepositoryProvider);
ICavePlaceRepository get cavePlaceRepository =>
    rootContainer.read(cavePlaceRepositoryProvider);
BeaconRepository get beaconRepository =>
    rootContainer.read(beaconRepositoryProvider);
PlaceCodeService get placeCodeService =>
    rootContainer.read(placeCodeServiceProvider);
PlaceCodeBatchRunner get placeCodeBatchRunner =>
    rootContainer.read(placeCodeBatchRunnerProvider);
IRasterMapRepository get rasterMapRepository =>
    rootContainer.read(rasterMapRepositoryProvider);
IDefinitionRepository get definitionRepository =>
    rootContainer.read(definitionRepositoryProvider);
ICaveTripRepository get caveTripRepository =>
    rootContainer.read(caveTripRepositoryProvider);
IDocumentationRepository get documentationRepository =>
    rootContainer.read(documentationRepositoryProvider);
CaveTripService get caveTripService =>
    rootContainer.read(caveTripServiceProvider);
IUserRepository get userRepository =>
    rootContainer.read(userRepositoryProvider);
CurrentUserService get currentUserService =>
    rootContainer.read(currentUserServiceProvider);

/// Configuration repository accessor with a test-friendly fallback.
///
/// Most callers go through the provider; widget tests that pump
/// [SpeleoLocApp] directly (without an [UncontrolledProviderScope]) cannot
/// resolve through [rootContainer]. To preserve the behaviour from before
/// the provider migration for those tests — and any imperative bootstrap code that runs before
/// [initRootContainer] — fall back to a fresh repository backed by the
/// global [appDatabase]. Both code paths target the same database, so
/// behaviour is observationally identical.
IConfigurationRepository get configurationRepository {
  final c = _rootContainer;
  if (c == null) return ConfigurationRepository(appDatabase);
  return c.read(configurationRepositoryProvider);
}

ChangeLogger get changeLogger => rootContainer.read(changeLoggerProvider);
