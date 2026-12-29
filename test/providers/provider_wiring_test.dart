import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/active_trip_reconciler_provider.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/database_swap_providers.dart';
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/document_format_providers.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/state/app_notifiers.dart';
import 'package:speleoloc/providers/trip_readiness_providers.dart';
import 'package:speleoloc/state/coordinate_format_notifier.dart';
import 'package:speleoloc/state/model_viewer_settings_notifier.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:speleoloc/utils/coordinate_formats.dart';

/// Providers that are checked elsewhere, or cannot be built without a
/// platform plugin or a family argument.
const _notReadHere = <String, String>{
  'cavePlacesStreamProvider': 'family: needs a cave uuid',
  'ruuviHistoryStreamProvider': 'family: needs a tag id',
  'rasterMapPictureProvider': 'family: needs a map and a size',
  'silexgisServerDocumentsProvider': 'family: needs a feature uuid',
  'silexgisCaverChoiceProvider': 'family: needs a user uuid',
  'caveModelsProvider': 'family: needs a cave uuid',
  'caveProtectedProvider': 'family: needs a cave uuid',
  'caveServerModelsProvider': 'family: needs a cave uuid',
  'tileDiskCacheProvider': 'opens the platform cache folder',
  'terrainAreasProvider': 'reads the folder the platform names',
  'appDatabaseProvider': 'overridden here',
  'clockProvider': 'overridden here',
};

/// Every provider the app exposes builds on top of an in-memory database
/// and a fixed clock, without a missing override and without a cycle. A new
/// provider that reaches for a global the tests do not set up fails here
/// rather than on the first screen that happens to read it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(FakeClock(DateTime.utc(2026, 1, 2))),
      ],
    );
  });

  tearDown(() async {
    // Services started while building may still be reading the database.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    container.dispose();
    await db.close();
  });

  final providers = <String, ProviderBase<Object?>>{
    'configurationRepositoryProvider': configurationRepositoryProvider,
    'caveRepositoryProvider': caveRepositoryProvider,
    'userRepositoryProvider': userRepositoryProvider,
    'currentUserServiceProvider': currentUserServiceProvider,
    'currentUserResolverProvider': currentUserResolverProvider,
    'changeLoggerProvider': changeLoggerProvider,
    'syncArchiveServiceProvider': syncArchiveServiceProvider,
    'dataExportImportRepositoryProvider': dataExportImportRepositoryProvider,
    'archiveHeldRowRepositoryProvider': archiveHeldRowRepositoryProvider,
    'syncMergeEngineProvider': syncMergeEngineProvider,
    'archiveSyncDecisionsServiceProvider': archiveSyncDecisionsServiceProvider,
    'ftpHostKeyStoreProvider': ftpHostKeyStoreProvider,
    'ftpProfileRepositoryProvider': ftpProfileRepositoryProvider,
    'ftpProtectedCavesConsentProvider': ftpProtectedCavesConsentProvider,
    'silexgisProtectedCavesConsentProvider':
        silexgisProtectedCavesConsentProvider,
    'protectedCavesServiceProvider': protectedCavesServiceProvider,
    'caveGuardCheckProvider': caveGuardCheckProvider,
    'ftpSyncControllerProvider': ftpSyncControllerProvider,
    'silexgisTokenStoreProvider': silexgisTokenStoreProvider,
    'silexgisAuthRegistryProvider': silexgisAuthRegistryProvider,
    'silexgisLocalStateProvider': silexgisLocalStateProvider,
    'silexgisServerPresenceProvider': silexgisServerPresenceProvider,
    'silexgisHeldRowsProvider': silexgisHeldRowsProvider,
    'silexgisPeopleRepositoryProvider': silexgisPeopleRepositoryProvider,
    'silexgisDocumentCatalogueProvider': silexgisDocumentCatalogueProvider,
    'documentationByteEditServiceProvider':
        documentationByteEditServiceProvider,
    'silexgisFileCopyRepositoryProvider': silexgisFileCopyRepositoryProvider,
    'silexgisServerLinksProvider': silexgisServerLinksProvider,
    'silexgisPartialFilesProvider': silexgisPartialFilesProvider,
    'silexgisDocumentsServiceProvider': silexgisDocumentsServiceProvider,
    'silexgisPeopleServiceProvider': silexgisPeopleServiceProvider,
    'silexgisTripOriginServiceProvider': silexgisTripOriginServiceProvider,
    'silexgisDecisionsServiceProvider': silexgisDecisionsServiceProvider,
    'silexgisVersionComparisonProvider': silexgisVersionComparisonProvider,
    'silexgisProfileRepositoryProvider': silexgisProfileRepositoryProvider,
    'silexgisSyncControllerProvider': silexgisSyncControllerProvider,
    'silexgisSurveyModelsProvider': silexgisSurveyModelsProvider,
    'cavePlaceRepositoryProvider': cavePlaceRepositoryProvider,
    'csvCaveImporterProvider': csvCaveImporterProvider,
    'csvCavePlaceImporterProvider': csvCavePlaceImporterProvider,
    'beaconRepositoryProvider': beaconRepositoryProvider,
    'ruuviHistoryRepositoryProvider': ruuviHistoryRepositoryProvider,
    'ruuviHistoryServiceProvider': ruuviHistoryServiceProvider,
    'placeCodeServiceProvider': placeCodeServiceProvider,
    'placeCodeBatchRunnerProvider': placeCodeBatchRunnerProvider,
    'rangeCodeGeneratorProvider': rangeCodeGeneratorProvider,
    'rasterMapRepositoryProvider': rasterMapRepositoryProvider,
    'rasterMapPictureFilesProvider': rasterMapPictureFilesProvider,
    'definitionRepositoryProvider': definitionRepositoryProvider,
    'caveTripServiceProvider': caveTripServiceProvider,
    'caveDocumentImportServiceProvider': caveDocumentImportServiceProvider,
    'mediaScanCacheProvider': mediaScanCacheProvider,
    'tripMediaAccessResolverProvider': tripMediaAccessResolverProvider,
    'tripMediaImportServiceProvider': tripMediaImportServiceProvider,
    'caveTripRepositoryProvider': caveTripRepositoryProvider,
    'tripReportTemplateRepositoryProvider':
        tripReportTemplateRepositoryProvider,
    'tripReportExportServiceProvider': tripReportExportServiceProvider,
    'documentFormatRegistryProvider': documentFormatRegistryProvider,
    'qrCodeLookupServiceProvider': qrCodeLookupServiceProvider,
    'qrCodeLookupHandlerProvider': qrCodeLookupHandlerProvider,
    'logPointsScannerProvider': logPointsScannerProvider,
    'scannerTorchMemoryProvider': scannerTorchMemoryProvider,
    'pendingCaptureMemoryProvider': pendingCaptureMemoryProvider,
    'deepLinkHandlerProvider': deepLinkHandlerProvider,
    'beaconDetectionServiceProvider': beaconDetectionServiceProvider,
    'beaconAlertNotifierProvider': beaconAlertNotifierProvider,
    'lastLocatedPlaceProvider': lastLocatedPlaceProvider,
    'documentationRepositoryProvider': documentationRepositoryProvider,
    'documentationFileServiceProvider': documentationFileServiceProvider,
    'mbTilesRegistryProvider': mbTilesRegistryProvider,
    'mbTilesDeletionServiceProvider': mbTilesDeletionServiceProvider,
    'databaseSnapshotExporterProvider': databaseSnapshotExporterProvider,
    'rawSqlRunnerProvider': rawSqlRunnerProvider,
    'caveGeoServiceProvider': caveGeoServiceProvider,
    'placeTransferServiceProvider': placeTransferServiceProvider,
    'sessionPrefsProvider': sessionPrefsProvider,
    'networkKindProbeProvider': networkKindProbeProvider,
    'locationServiceProvider': locationServiceProvider,
    'activeTripSyncReconcilerProvider': activeTripSyncReconcilerProvider,
    'caveGeometryDirectoryProvider': caveGeometryDirectoryProvider,
    'caveGeometryCacheProvider': caveGeometryCacheProvider,
    'caveGeometrySweeperProvider': caveGeometrySweeperProvider,
    'caveGeometrySyncSweepProvider': caveGeometrySyncSweepProvider,
    'entrancePlacementRepositoryProvider': entrancePlacementRepositoryProvider,
    'deviceStorageProvider': deviceStorageProvider,
    'terrainAreaStoreProvider': terrainAreaStoreProvider,
    'terrainNetworkGateProvider': terrainNetworkGateProvider,
    'silexgisTerrainGroundsProvider': silexgisTerrainGroundsProvider,
    'offeredGroundsProvider': offeredGroundsProvider,
    'serverGroundDownloaderProvider': serverGroundDownloaderProvider,
    'terrainAreaDownloadsProvider': terrainAreaDownloadsProvider,
    'liveDatabaseSwapProvider': liveDatabaseSwapProvider,
    'databaseFileRestoreProvider': databaseFileRestoreProvider,
    'webViewCrashGuardProvider': webViewCrashGuardProvider,
    'modelViewerBuilderProvider': modelViewerBuilderProvider,
    'terrainViewBuilderProvider': terrainViewBuilderProvider,
    'terrainViewOfferedProvider': terrainViewOfferedProvider,
    'terrainCaveLoaderProvider': terrainCaveLoaderProvider,
    'terrainMapClientProvider': terrainMapClientProvider,
    'otherEntrancesProvider': otherEntrancesProvider,
    'bundledAssetLoaderProvider': bundledAssetLoaderProvider,
    'modelViewerLoadTimeoutProvider': modelViewerLoadTimeoutProvider,
    'modelViewerAssetServerFactoryProvider':
        modelViewerAssetServerFactoryProvider,
    'placeStationMappingRepositoryProvider':
        placeStationMappingRepositoryProvider,
    'caveDefaultModelRepositoryProvider': caveDefaultModelRepositoryProvider,
    'caveModelLocatorProvider': caveModelLocatorProvider,
    'serverSurveyModelFetcherProvider': serverSurveyModelFetcherProvider,
    'lastSyncTimeProvider': lastSyncTimeProvider,
    'tripReadinessServiceProvider': tripReadinessServiceProvider,
  };

  test('every synchronous provider builds from the database and the clock', () {
    final failures = <String>[];
    for (final entry in providers.entries) {
      try {
        container.read(entry.value);
      } on Object catch (e) {
        failures.add('${entry.key}: $e');
      }
    }
    expect(failures, isEmpty);
  });

  test('letting go of every provider leaves the app-wide notifiers alive', () {
    // A provider that hands out an app-wide notifier as its own value
    // disposes it with its container, and the next listener throws.
    final reader = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(FakeClock(DateTime.utc(2026, 1, 2))),
      ],
    );
    for (final provider in providers.values) {
      try {
        reader.read(provider);
      } on Object catch (_) {
        // Building is the other test's concern.
      }
    }
    reader.dispose();

    void listener() {}
    for (final notifier in <Listenable>[
      debugModeNotifier,
      homePageRefreshNotifier,
    ]) {
      expect(() => notifier.addListener(listener), returnsNormally);
      notifier.removeListener(listener);
    }
  });

  test('the app-lifetime objects are built once per container', () {
    // Each holds state that callers share; a second instance would split it.
    final appLifetime = <String, ProviderBase<Object?>>{
      'sessionPrefsProvider': sessionPrefsProvider,
      'documentFormatRegistryProvider': documentFormatRegistryProvider,
      'beaconDetectionServiceProvider': beaconDetectionServiceProvider,
      'beaconAlertNotifierProvider': beaconAlertNotifierProvider,
      'deepLinkHandlerProvider': deepLinkHandlerProvider,
    };
    for (final entry in appLifetime.entries) {
      final first = container.read(entry.value);
      container.invalidate(appDatabaseProvider);
      expect(
        identical(container.read(entry.value), first),
        isTrue,
        reason: entry.key,
      );
    }
  });

  test('the asynchronous providers resolve without an error', () async {
    final asyncProviders = <String, ProviderBase<AsyncValue<Object?>>>{
      'usersStreamProvider': usersStreamProvider,
      'cavesStreamProvider': cavesStreamProvider,
      'silexgisProfilesProvider': silexgisProfilesProvider,
    };
    for (final entry in asyncProviders.entries) {
      final sub = container.listen(entry.value, (_, _) {});
      addTearDown(sub.close);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sub.read().hasError, isFalse, reason: entry.key);
    }
  });

  test('every provider declared in the provider files is covered here', () {
    final declared = <String>{};
    for (final file in [
      'lib/providers/providers.dart',
      'lib/providers/model_viewer_providers.dart',
      'lib/providers/database_swap_providers.dart',
      'lib/providers/document_format_providers.dart',
      'lib/providers/active_trip_reconciler_provider.dart',
      'lib/providers/trip_readiness_providers.dart',
      'lib/providers/cave_geometry_providers.dart',
      'lib/providers/device_storage_providers.dart',
      'lib/providers/terrain_area_providers.dart',
    ]) {
      for (final m in RegExp(
        r'^final (\w+Provider)\b',
        multiLine: true,
      ).allMatches(File(file).readAsStringSync())) {
        declared.add(m[1]!);
      }
    }
    declared.removeAll(_notReadHere.keys);
    final thisFile = File('test/providers/provider_wiring_test.dart');
    final text = thisFile.readAsStringSync();
    final missing = [
      for (final name in declared)
        if (!text.contains("'$name'")) name,
    ];
    expect(missing, isEmpty, reason: 'add them to the lists above');
  });

  test('the coordinate format and the model viewer settings persist', () async {
    expect(
      await container.read(coordinateFormatProvider.future),
      CoordinateDisplayFormat.decimal,
    );
    await container
        .read(coordinateFormatProvider.notifier)
        .set(CoordinateDisplayFormat.dms);

    final reader = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(reader.dispose);
    expect(
      await reader.read(coordinateFormatProvider.future),
      CoordinateDisplayFormat.dms,
    );

    final settings = await container.read(modelViewerSettingsProvider.future);
    final changed = settings.copyWith(
      markColourByArea: !settings.markColourByArea,
    );
    await container.read(modelViewerSettingsProvider.notifier).set(changed);
    expect(
      (await reader.read(modelViewerSettingsProvider.future)).toJson(),
      changed.toJson(),
    );
  });
}
