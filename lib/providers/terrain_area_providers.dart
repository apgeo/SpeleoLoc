import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/providers/device_storage_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/areas/terrain_network_gate.dart';
import 'package:speleoloc/widgets/map/map_tile_http_client.dart';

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
        network: ref.watch(terrainNetworkGateProvider),
        keepScreenOn: storage.keepScreenOn,
      );
    });
