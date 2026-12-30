import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/device_version.dart';
import 'package:speleoloc/services/terrain_scene/other_entrances.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave_loader.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/file_utils.dart';
import 'package:speleoloc/widgets/map/map_tile_http_client.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_builder.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_web_view.dart';

/// Builds the platform's 3D terrain view, or null where it has no WebView
/// (the Linux desktop build).
final terrainViewBuilderProvider = Provider<TerrainViewBuilder?>((ref) {
  if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return null;
  final loadAsset = ref.watch(bundledAssetLoaderProvider);
  final crashGuard = ref.watch(webViewCrashGuardProvider);
  return ({required controller, required onEvent}) => TerrainView(
    createServer: () => TerrainSceneServer(loadAsset: loadAsset),
    controller: controller,
    onEvent: onEvent,
    buildPage:
        ({
          required key,
          required pageUri,
          required onPage,
          required onMessage,
          required onFailed,
        }) => TerrainWebView(
          key: key,
          pageUri: pageUri,
          onPage: onPage,
          onMessage: onMessage,
          onFailed: onFailed,
          crashGuard: crashGuard,
        ),
  );
});

/// Whether the app offers the 3D terrain view: the build has it switched on,
/// the platform has a WebView, and the system is not too old for it. Before
/// Android 8 a view whose process dies cannot be guarded, and the app would
/// end with it; before iOS 15 its browser cannot run the page.
final terrainViewOfferedProvider = FutureProvider<bool>((ref) async {
  if (!BuildConfig.terrain3dEnabled) return false;
  if (ref.watch(terrainViewBuilderProvider) == null) return false;
  return const DeviceVersion().isAtLeast(androidApi: 26, ios: 15);
});

/// Fetches the online maps of the 3D view: the surface map's client, which
/// keeps nothing itself.
final terrainMapClientProvider = Provider<http.Client>(
  (ref) => mapTileHttpClient,
);

final otherEntrancesProvider = Provider<OtherEntrances>(
  (ref) => OtherEntrances(
    places: ref.watch(cavePlaceRepositoryProvider),
    caves: ref.watch(caveRepositoryProvider),
  ),
);

final terrainCaveLoaderProvider = Provider<TerrainCaveLoader>(
  (ref) => TerrainCaveLoader(
    models: ref.watch(caveModelLocatorProvider),
    places: ref.watch(cavePlaceRepositoryProvider),
    geometry: ref.watch(caveGeometryCacheProvider),
    placements: ref.watch(entrancePlacementRepositoryProvider),
    surveyed: ref.watch(silexgisSurveyModelsProvider),
    serverName: (profile) async =>
        (await ref.read(silexgisProfileRepositoryProvider).find(profile))
            ?.displayName,
    findFile: getDocumentsFile,
  ),
);
