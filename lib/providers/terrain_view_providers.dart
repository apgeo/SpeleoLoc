import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';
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
