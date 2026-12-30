import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_controller.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../test/support/invented_ground.dart';
import '../test/support/invented_terrain.dart';
import 'support/cave_model_fixtures.dart';

/// The 3D terrain on a device: WebView, loopback server, page and engine
/// together, which no host test can run. Android or iOS only. Ground and cave
/// are invented, and the ground is converted on the device first.
///
/// `--dart-define=TERRAIN_EXPECT_OFFLINE=true` makes a device that has a
/// network fail, for the run that shows the view needs none.
const _expectOffline = bool.fromEnvironment('TERRAIN_EXPECT_OFFLINE');

/// `--dart-define=TERRAIN_HOLD_SECONDS=<n>` keeps each view on screen that
/// long, for a look at the device.
const _holdSeconds = int.fromEnvironment('TERRAIN_HOLD_SECONDS');

/// How many colours the scene's picture holds. An empty one has a single one;
/// the invented hills alone have hundreds.
const _countColours = '''
(async () => {
  window.colours = -1;
  const { engine } = window.speleolocTerrain.scene;
  const picture = await createImageBitmap(await engine.captureImage());
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = 100;
  const context = canvas.getContext('2d');
  context.drawImage(picture, 0, 0, 100, 100);
  const { data } = context.getImageData(0, 0, 100, 100);
  const seen = new Set();
  for (let i = 0; i < data.length; i += 4) {
    seen.add(data[i] << 16 | data[i + 1] << 8 | data[i + 2]);
  }
  window.colours = seen.size;
})();
''';

/// A cell somewhere in the ocean; the hills on it are a formula.
const _cell = GroundTileId(9, 426, 384);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('draws downloaded ground and a cave', (tester) async {
    if (_expectOffline) {
      for (final host in ['1.1.1.1', '9.9.9.9']) {
        await expectLater(
          Socket.connect(host, 443, timeout: const Duration(seconds: 5)),
          throwsA(isA<SocketException>()),
          reason: 'the device has a network',
        );
      }
      print('TERRAIN offline: no way out');
    }

    final watch = Stopwatch()..start();
    void took(String what) {
      print('TERRAIN $what: ${watch.elapsedMilliseconds} ms');
      watch.reset();
    }

    final terrain = await InventedTerrain.convert(_cell);
    took('ground converted');
    final folder = await Directory.systemTemp.createTemp('terrain_view');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/invented.lox')
      ..writeAsBytesSync(base64Decode(testCaveLoxBase64));
    final cave = await CaveGeometryCache(
      directory: () async => folder,
    ).open(file, SurveyModelFormat.lox);
    const size = 180 / 512;
    final placement = CavePlacement(
      filePoint: cave.centreline.stations.first.position,
      longitude: (426 + 0.5) * size - 180 + 0.003,
      latitude: (384 + 0.5) * size - 90 + 0.003,
      altitudeM: 0,
      turnDegrees: 37,
      // The invented cave is a few rooms, lost on a hillside.
      horizontalScale: 20,
      basis: CavePlacementBasis.approximate,
    );

    final controller = TerrainViewController();
    final events = <TerrainSceneEvent>[];
    Future<T> next<T extends TerrainSceneEvent>() async {
      final deadline = DateTime.now().add(const Duration(minutes: 3));
      while (true) {
        final failed = events.whereType<TerrainSceneFailed>().firstOrNull;
        if (failed != null) fail('${failed.failure}: ${failed.message}');
        final found = events.whereType<T>().firstOrNull;
        if (found != null) return found;
        if (DateTime.now().isAfter(deadline)) fail('no $T');
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> hold() async {
      for (var i = 0; i < _holdSeconds * 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    /// The page's messages say what it meant to draw, not what can be seen.
    Future<void> expectPicture(String what) async {
      final web = tester
          .widget<WebViewWidget>(find.byType(WebViewWidget))
          .platform
          .params
          .controller;
      await web.runJavaScript(_countColours);
      var colours = -1;
      for (var i = 0; i < 100 && colours < 0; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        final answer = await web.runJavaScriptReturningResult('window.colours');
        colours = num.parse('$answer').toInt();
      }
      print('TERRAIN $what: $colours colours');
      expect(colours, greaterThan(50), reason: 'the picture of the $what');
    }

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => ref.watch(
              terrainViewBuilderProvider,
            )!(controller: controller, onEvent: events.add),
          ),
        ),
      ),
    );
    await next<TerrainSceneReady>();
    took('page ready');
    await controller.send(OpenTerrain(terrain));
    final ground = await next<TerrainGroundDrawn>();
    took('ground drawn, WebGL ${ground.webglVersion}, ${ground.renderer}');
    await expectPicture('ground');
    print('TERRAIN hold area');
    await hold();

    watch.reset();
    await controller.send(
      SetTerrainCave(TerrainCave.onGround(cave, placement)),
    );
    await controller.send(
      SetTerrainEntrances([
        TerrainEntrance(
          id: 'main',
          longitude: placement.longitude,
          latitude: placement.latitude,
          isMain: true,
        ),
      ]),
    );
    await controller.send(const FlyToTerrain(WholeCave()));
    final drawn = await next<TerrainCaveDrawn>();
    took('cave drawn');
    expect(drawn.walls, TerrainWallsState.drawn);
    const degree = 3.141592653589793 / 180;
    expect(
      drawn.groundHeightM,
      closeTo(
        inventedHeight(
          12,
          placement.longitude * degree,
          placement.latitude * degree,
        ),
        4,
      ),
    );
    await expectPicture('cave');
    print('TERRAIN hold cave');
    await hold();

    // Away and back, as when the caver answers a call.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 1));
    events.clear();
    await controller.send(
      SetTerrainCave(TerrainCave.onGround(cave, placement)),
    );
    await next<TerrainCaveDrawn>();
    took('drawn again after coming back');
    await expectPicture('cave after coming back');

    // Emulators' drivers do not really cut. The page has to notice, or the
    // ground hides the cave.
    events.clear();
    await controller.send(const SetTerrainSurface(TerrainSurfaceMode.cutaway));
    final surface = await next<TerrainSurfaceChanged>();
    print(
      'TERRAIN cut away: available ${surface.cutawayAvailable}, '
      'cut ${surface.isCutAway}, paused by ${surface.pausedBy?.name}',
    );
    print('TERRAIN hold cut');
    await hold();

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    print('TERRAIN done');
  });
}
