import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/services/silexgis/silexgis_session.dart';
import 'package:speleoloc/services/silexgis/silexgis_terrain_grounds.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/areas/terrain_network_gate.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/widgets/map/map_tile_http_client.dart';

final _log = AppLogger.of('TerrainAreaProviders');

/// The ground areas on this phone.
///
/// Their folder is left out of backups, and lies outside the documents
/// folder, which exports and archives take their files from: which areas a
/// phone holds tells where its caves are.
final terrainAreaStoreProvider = Provider<TerrainAreaStore>((ref) {
  final storage = ref.watch(deviceStorageProvider);
  final store = TerrainAreaStore(
    () async => Directory(
      p.join((await storage.noBackupDirectory()).path, 'terrain_areas'),
    ),
    clock: ref.watch(clockProvider),
  );
  ref.onDispose(store.dispose);
  return store;
});

/// Every area file on this phone, read again after each change.
final terrainAreasProvider = FutureProvider<List<TerrainArea>>((ref) {
  final store = ref.watch(terrainAreaStoreProvider);
  final changes = store.changes.listen((_) => ref.invalidateSelf());
  ref.onDispose(changes.cancel);
  return store.list();
});

final terrainNetworkGateProvider = Provider<TerrainNetworkGate>((ref) {
  return TerrainNetworkGate(
    probe: ref.watch(networkKindProbeProvider),
    // The setting belongs to a server. Without a server, or with servers
    // that differ, the caver is asked.
    onlyOverWifi: () async {
      // Asked for each time, so that a replaced database does not take this
      // provider, and the downloads that use it, along.
      final all = await ref.read(silexgisProfileRepositoryProvider).list();
      return all.isEmpty || all.any((profile) => profile.filesOnlyOverWifi);
    },
  );
});

/// Asks the caver's SilexGIS installations for their ground; null where this
/// build, or this phone, does not offer both SilexGIS and the 3D view.
final silexgisTerrainGroundsProvider = FutureProvider<SilexgisTerrainGrounds?>((
  ref,
) async {
  if (!BuildConfig.silexgisEnabled) return null;
  final profiles = ref.watch(silexgisProfileRepositoryProvider);
  final signIns = ref.watch(silexgisAuthRegistryProvider);
  if (!await ref.watch(terrainViewOfferedProvider.future)) return null;
  return SilexgisTerrainGrounds(
    profiles: profiles.list,
    sessionBuilder: (profile) => SilexgisSession.signedIn(profile, signIns),
  );
});

/// What those installations say of their ground now: asked anew by each screen
/// that shows it. The areas on the phone take over the heights they name.
final offeredGroundsProvider = FutureProvider.autoDispose<OfferedGrounds>((
  ref,
) async {
  final store = ref.watch(terrainAreaStoreProvider);
  final grounds = await ref.watch(silexgisTerrainGroundsProvider.future);
  if (grounds == null) return OfferedGrounds.unknown;
  final answer = await grounds.ask();
  try {
    await store.tellHeightOffsets(answer.heightOffsetsM);
  } on FileSystemException catch (e, st) {
    // The areas count as before until the next answer.
    _log.warning('Heights of terrain areas were not taken over', e, st);
  }
  return answer;
});

final serverGroundDownloaderProvider = Provider<ServerGroundDownloader>((ref) {
  final clock = ref.watch(clockProvider);
  return ServerGroundDownloader(
    store: ref.watch(terrainAreaStoreProvider),
    http: TerrainHttp(
      mapTileHttpClient,
      // An installation's web server may ask for a rest.
      patience: const Duration(minutes: 3),
      stayOnHost: true,
      clock: clock,
    ),
    freeBytes: ref.watch(deviceStorageProvider).freeBytes,
    clock: clock,
  );
});

/// The one queue of ground downloads, shared by every screen that starts or
/// shows them.
final terrainAreaDownloadsProvider =
    ChangeNotifierProvider<TerrainAreaDownloads>((ref) {
      final storage = ref.watch(deviceStorageProvider);
      return TerrainAreaDownloads(
        downloader: TerrainAreaDownloader(
          store: ref.watch(terrainAreaStoreProvider),
          http: TerrainHttp(mapTileHttpClient),
          freeBytes: storage.freeBytes,
          clock: ref.watch(clockProvider),
        ),
        serverDownloader: ref.watch(serverGroundDownloaderProvider),
        network: ref.watch(terrainNetworkGateProvider),
        keepScreenOn: storage.keepScreenOn,
      );
    });
