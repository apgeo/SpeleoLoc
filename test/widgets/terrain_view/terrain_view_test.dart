import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_controller.dart';

import '../../services/terrain_scene/scene_fixtures.dart';

/// The page as the view sees it, without a WebView.
class _Page {
  _Page(this.uri, this.say, this.fail);

  final Uri uri;
  final ValueChanged<String> say;
  final ValueChanged<TerrainSceneFailed> fail;
  final received = <String>[];

  void tell(String type, [Map<String, Object?> fields = const {}]) =>
      say(jsonEncode({'v': 1, 'type': type, ...fields}));

  List<Object?> get types => [
    for (final text in received) (jsonDecode(text) as Map)['type'],
  ];
}

/// Says that the system closed the port, without a port being closed.
class _Server extends TerrainSceneServer {
  _Server() : super(loadAsset: (_) async => ByteData(1));

  bool closedBySystem = false;
  bool stopped = false;

  @override
  Future<Uri> start() {
    closedBySystem = false;
    return super.start();
  }

  @override
  Future<bool> isAnswering() async => !closedBySystem;

  @override
  Future<void> stop() {
    stopped = true;
    return super.stop();
  }
}

void main() {
  late List<_Page> pages;
  late List<TerrainSceneEvent> events;
  late TerrainViewController controller;
  late _Server server;

  setUp(() {
    pages = [];
    events = [];
    controller = TerrainViewController();
    server = _Server();
  });

  /// Lets ports open and close, which the test's own clock does not wait for.
  Future<void> letServerWork(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      TerrainView(
        createServer: () => server,
        controller: controller,
        onEvent: events.add,
        buildPage:
            ({
              required key,
              required pageUri,
              required onPage,
              required onMessage,
              required onFailed,
            }) {
              if (pages.lastOrNull?.uri != pageUri) {
                final page = _Page(pageUri, onMessage, onFailed);
                pages.add(page);
                onPage((message) async => page.received.add(message));
              }
              return SizedBox(key: key);
            },
      ),
    );
    await letServerWork(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await letServerWork(tester);
  }

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) =>
      states.forEach(tester.binding.handleAppLifecycleStateChanged);

  const leaving = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ];
  const returning = [
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  testWidgets('gives the page commands once it is ready', (tester) async {
    await show(tester);
    expect(pages.single.uri.path, endsWith('/page/index.html'));
    await controller.send(const SetTerrainQuality(TerrainQuality.reduced));
    expect(pages.single.received, isEmpty);

    pages.single.tell('ready');
    expect(events.single, isA<TerrainSceneReady>());
    await controller.send(const SetTerrainQuality(TerrainQuality.reduced));
    expect(pages.single.types, ['setQuality']);
    await close(tester);
  });

  testWidgets('passes on events, but not about a cave no longer drawn', (
    tester,
  ) async {
    await show(tester);
    pages.single.tell('ready');
    pages.single.tell('caveDrawn', {'cave': 'c9', 'walls': 'drawn'});
    pages.single.tell('caveWaits', {'cave': 'c9'});
    pages.single.tell('entranceTapped', {'id': 'e'});
    pages.single.say('nonsense');
    pages.single.fail(const TerrainSceneFailed(TerrainSceneFailure.page));
    expect(events.map((e) => e.runtimeType), [
      TerrainSceneReady,
      TerrainEntranceTapped,
      TerrainSceneFailed,
    ]);
    await close(tester);
  });

  testWidgets('passes on that a cave cannot be drawn only for the one it was '
      'given last', (tester) async {
    await show(tester);
    pages.single.tell('ready');
    final cave = await tester.runAsync(() async {
      final folder = await Directory.systemTemp.createTemp('terrain_view_');
      addTearDown(() => folder.delete(recursive: true));
      return inventedCave(folder, 'test_cave.3d');
    });
    Future<String> give() async {
      await controller.send(
        SetTerrainCave(TerrainCave(cave!, placed(cave.centreline))),
      );
      final sent = jsonDecode(pages.single.received.last) as Map;
      return (sent['cave'] as Map)['id'] as String;
    }

    final first = await give();
    final second = await give();
    events.clear();
    pages.single.tell('failed', {'code': 'cave', 'cave': first});
    expect(events, isEmpty);
    pages.single.tell('failed', {'code': 'cave', 'cave': second});
    expect((events.single as TerrainSceneFailed).cave, second);
    pages.single.tell('failed', {'code': 'ground'});
    expect(events, hasLength(2));
    await close(tester);
  });

  testWidgets('draws nothing while the app is away', (tester) async {
    await show(tester);
    pages.single.tell('ready');
    lifecycle(tester, leaving);
    await tester.pump();
    expect(pages.single.types, ['suspend']);
    lifecycle(tester, returning);
    await letServerWork(tester);
    expect(pages.single.types, ['suspend', 'resume']);
    expect(pages, hasLength(1));
    await close(tester);
  });

  testWidgets('a page that gets ready while the app is away is suspended', (
    tester,
  ) async {
    await show(tester);
    lifecycle(tester, leaving);
    await tester.pump();
    pages.single.tell('ready');
    await tester.pump();
    expect(pages.single.types, ['suspend']);
    lifecycle(tester, returning);
    await letServerWork(tester);
    await close(tester);
  });

  testWidgets('opens the page anew when the system closed the server', (
    tester,
  ) async {
    await show(tester);
    pages.single.tell('ready');
    lifecycle(tester, leaving);
    server.closedBySystem = true;
    events.clear();
    lifecycle(tester, returning);
    await letServerWork(tester);
    expect(events.single, isA<TerrainPageReopened>());
    expect(pages, hasLength(2));
    expect(pages.last.uri, isNot(pages.first.uri));

    await controller.send(const SuspendTerrain());
    expect(pages.last.received, isEmpty, reason: 'it is not ready yet');
    pages.last.tell('ready');
    await controller.send(const SetTerrainCave(null));
    expect(pages.last.types, ['setCave']);
    await close(tester);
  });

  testWidgets('the server ends with the view', (tester) async {
    await show(tester);
    server.stopped = false;
    await close(tester);
    expect(server.stopped, isTrue);
    pages.single.tell('ready');
    await controller.send(const ResumeTerrain());
    expect(events, isEmpty);
    expect(pages.single.received, isEmpty);
  });

  testWidgets('says so when no port can be opened', (tester) async {
    server = _NoPort();
    await show(tester);
    expect(
      (events.single as TerrainSceneFailed).failure,
      TerrainSceneFailure.page,
    );
    await close(tester);
  });
}

class _NoPort extends _Server {
  @override
  Future<Uri> start() => throw const SocketException('no port');
}
