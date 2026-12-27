import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_placement.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_message.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';
import 'package:speleoloc/services/terrain_scene/terrain_viewer_assets.dart';

import 'scene_fixtures.dart';

void main() {
  late Directory folder;
  late CaveGeometry cave;
  late CaveGeometry lineOnly;
  late TerrainSceneServer server;
  late Uri page;
  final client = HttpClient();

  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('terrain_scene_test');
    cave = await inventedCave(folder, 'test_cave.lox');
    lineOnly = await inventedCave(folder, 'test_cave.3d');
  });
  tearDownAll(() => folder.delete(recursive: true));

  setUp(() async {
    final assets = {
      '${TerrainViewerAssets.dir}/page/index.html': '<html></html>',
      '${TerrainViewerAssets.dir}/cesium/Workers/a.js': 'export {}',
      '${TerrainViewerAssets.dir}/licenses/x.txt': 'x',
    };
    server = TerrainSceneServer(
      loadAsset: (key) async => switch (assets[key]) {
        final text? => ByteData.sublistView(utf8.encode(text)),
        null => null,
      },
      random: Random(7),
    );
    page = await server.start();
  });
  tearDown(() => server.stop());

  /// What the page gets for an address relative to its own.
  Future<(int, Uint8List, HttpHeaders)> get(
    String relative, {
    String method = 'GET',
  }) async {
    final request = await client.openUrl(method, page.resolve(relative));
    final response = await request.close();
    final body = BytesBuilder();
    await response.forEach(body.add);
    return (response.statusCode, body.takeBytes(), response.headers);
  }

  Future<int> status(String relative) async => (await get(relative)).$1;

  test('a cave set on the ground at another point has the page read the '
      'ground there', () async {
    final placement = placed(cave.centreline);
    final foot = cave.centreline.stations.last.position;
    Future<Object?> pivotOf(TerrainCave cave) async {
      final (_, body, _) = await get(server.serveCave(cave).lines);
      return (jsonDecode(utf8.decode(body)) as Map)['pivot'];
    }

    final there = placement.toWorld(foot);
    final pivot =
        await pivotOf(TerrainCave.onGround(cave, placement, footPoint: foot))
            as List;
    expect(pivot[0], closeTo(there.longitude, 1e-12));
    expect(pivot[1], closeTo(there.latitude, 1e-12));
    expect(await pivotOf(TerrainCave.onGround(cave, placement)), [
      placement.longitude,
      placement.latitude,
    ]);
  });

  test('ground that counts its heights from elsewhere raises a cave that has '
      'its own, and no other', () async {
    final placement = placed(cave.centreline);
    final messages = TerrainSceneMessages(server);
    Future<double> topOf(TerrainCave cave) async {
      final sent = jsonDecode(messages.of(SetTerrainCave(cave))) as Map;
      final (_, body, _) = await get((sent['cave'] as Map)['lines'] as String);
      return (jsonDecode(utf8.decode(body)) as Map)['topAltitude'] as double;
    }

    final surveyed = TerrainCave(cave, placement);
    final standing = TerrainCave.onGround(cave, placement);
    messages.of(OpenTerrain(fewTiles('a')));
    final top = await topOf(surveyed), top2 = await topOf(standing);
    messages.of(OpenTerrain(fewTiles('b', heightOffsetM: 41.5)));
    expect(await topOf(surveyed), closeTo(top + 41.5, 1e-3));
    expect(await topOf(standing), top2);
    messages.of(OpenTerrain(fewTiles('c')));
    expect(await topOf(surveyed), top);
  });

  test(
    'serves page and engine, and lets the page reach nothing else',
    () async {
      final (code, body, headers) = await get('index.html');
      expect(code, 200);
      expect(utf8.decode(body), '<html></html>');
      final policy = headers.value('content-security-policy')!;
      expect(policy, contains("default-src 'none'"));
      expect(policy, contains("connect-src 'self' blob: data:;"));
      expect(policy, isNot(contains('http')));
      expect(policy, isNot(contains('*')));

      final (worker, _, workerHeaders) = await get('../cesium/Workers/a.js');
      expect(worker, 200);
      expect(workerHeaders.contentType?.mimeType, 'text/javascript');
      expect(
        workerHeaders.value('content-security-policy'),
        policy,
        reason: 'a worker goes by the policy it was served with',
      );
      expect(await status('../licenses/x.txt'), 404);
    },
  );

  test('serves the ground of the set it was given, under a new name for '
      'each set', () async {
    final first = server.serveGround(fewTiles('one'));
    expect(server.serveGround(fewTiles('one')), first);

    final (code, layer, type) = await get('${first.terrain}layer.json');
    expect(code, 200);
    expect(type.contentType?.mimeType, 'application/json');
    expect((jsonDecode(utf8.decode(layer)) as Map)['available'], [
      [
        {'startX': 0, 'startY': 0, 'endX': 1, 'endY': 0},
      ],
      [
        {'startX': 3, 'startY': 1, 'endX': 3, 'endY': 1},
      ],
    ]);

    final (found, tile, tileHeaders) = await get(
      '${first.terrain}1/3/1.terrain',
    );
    expect(found, 200);
    expect(tile, [3, 3], reason: 'the browser unpacks it');
    expect(tileHeaders.contentType?.mimeType, 'application/vnd.quantized-mesh');
    expect(await status('${first.terrain}1/0/0.terrain'), 404);
    expect(await status('${first.terrain}1/3/1'), 404);
    expect(await status('${first.terrain}1/3/x.terrain'), 404);

    final picture = first.shading
        .replaceFirst('{z}', '2')
        .replaceFirst('{x}', '1')
        .replaceFirst('{y}', '3');
    final (shown, pixels, pictureHeaders) = await get(picture);
    expect(shown, 200);
    expect(pixels, [9, 9]);
    expect(pictureHeaders.contentType?.mimeType, 'image/png');

    final second = server.serveGround(fewTiles('two'));
    expect(second.terrain, isNot(first.terrain));
    expect(second.shading, isNot(first.shading));
    expect(await status('${second.terrain}layer.json'), 200);
    expect(await status('${first.terrain}layer.json'), 404);
    expect(await status(picture), 404);
  });

  test('says so when the ground cannot be read', () async {
    final ground = server.serveGround(BrokenTerrain());
    expect(await status('${ground.terrain}layer.json'), 500);
    expect(await status('${ground.terrain}0/0/0.terrain'), 500);
  });

  test('says so too when the ground was closed under it', () async {
    final ground = server.serveGround(ClosedTerrain());
    expect(await status('${ground.terrain}layer.json'), 500);
  }, timeout: const Timeout(Duration(seconds: 10)));

  test('has no ground before it was given one', () async {
    expect(await status('../terrain/g0/layer.json'), 404);
    expect(await status('../terrain/g0/0/0/0.terrain'), 404);
    expect(await status('../pictures/shading-g0/2/1/3'), 404);
  }, timeout: const Timeout(Duration(seconds: 10)));

  test(
    'serves a map as what it is, until it is replaced or withdrawn',
    () async {
      String address(String url, [String z = '3']) => url
          .replaceFirst('{z}', z)
          .replaceFirst('{x}', '1')
          .replaceFirst('{y}', '2');
      Uint8List picture(List<int> start) =>
          Uint8List(20)..setRange(0, start.length, start);
      var before = '';
      for (final (start, type) in [
        (const [0xff, 0xd8], 'image/jpeg'),
        (const [0x89, 0x50, 0x4e, 0x47], 'image/png'),
        (
          [...ascii.encode('RIFF'), 0, 0, 0, 0, ...ascii.encode('WEBP')],
          'image/webp',
        ),
      ]) {
        final url = server.serveMap(InventedMap(picture: picture(start)));
        final (code, body, headers) = await get(address(url));
        expect(code, 200);
        expect(body, picture(start));
        expect(headers.contentType?.mimeType, type);
        expect(headers.value('cache-control'), 'no-store');
        expect(await status(address(url, '-3')), 404);
        if (before.isNotEmpty) expect(await status(address(before)), 404);
        before = url;
      }
      final empty = server.serveMap(const InventedMap());
      expect(await status(address(empty)), 404);
      server
        ..serveMap(const InventedMap())
        ..withdrawMap();
      expect(await status(address(empty)), 404);
      expect(await status('../pictures/map-0/3/1/2'), 404);
    },
  );

  test('places the line and turns the walls as it answers', () async {
    final placement = placed(cave.centreline, turnDegrees: 37, altitudeM: 800);
    final served = server.serveCave(TerrainCave(cave, placement));

    final lines = jsonDecode(utf8.decode((await get(served.lines)).$2)) as Map;
    final leg = cave.centreline.legs.firstWhere((leg) => !leg.isSplay);
    final from = placement.toWorld(leg.from);
    expect((lines['legs'] as List).take(3), [
      closeTo(from.longitude, 1e-9),
      closeTo(from.latitude, 1e-9),
      closeTo(from.altitudeM!, 1e-4),
    ]);

    final (_, walls, headers) = await get(served.walls!);
    expect(headers.contentType?.mimeType, 'model/gltf-binary');
    expect(
      walls,
      placeWallsGlb(
        cave.wallsGlb!.readAsBytesSync(),
        turnDegrees: 37,
        horizontalScale: 1,
      ),
    );
  });

  test('names walls by their turn, so that only a turn reads them again', () {
    ServedCave serve({double turn = 0, double longitude = 20.25}) =>
        server.serveCave(
          TerrainCave(
            cave,
            placed(cave.centreline, turnDegrees: turn, longitude: longitude),
          ),
        );
    final before = serve();
    final moved = serve(longitude: 20.26);
    expect(moved.walls, before.walls);
    expect(moved.lines, isNot(before.lines));
    expect(serve(turn: 0.5).walls, isNot(before.walls));
  });

  test('a cave replaced or withdrawn is served no more', () async {
    final first = server.serveCave(TerrainCave(cave, placed(cave.centreline)));
    expect(server.isCurrentCave(first.id), isTrue);
    final second = server.serveCave(
      TerrainCave(lineOnly, placed(lineOnly.centreline)),
    );
    expect(second.walls, isNull);
    expect(server.isCurrentCave(first.id), isFalse);
    expect(await status(first.lines), 404);
    expect(await status(first.walls!), 404);
    expect(await status(second.lines), 200);

    server.withdrawCave();
    expect(server.isCurrentCave(second.id), isFalse);
    expect(await status(second.lines), 404);
  });

  test('knows whether it still answers, and starts again', () async {
    expect(await server.isAnswering(), isTrue);
    await server.stop();
    expect(await server.isAnswering(), isFalse);
    page = await server.start();
    expect(await server.isAnswering(), isTrue);
    expect(await status('index.html'), 200);
    final before = page;
    page = await server.start();
    expect(page, isNot(before));
    expect(await status('index.html'), 200);
  });

  test('started twice at once, it leaves no port open behind it', () async {
    final pages = await Future.wait([server.start(), server.start()]);
    await server.stop();
    for (final left in pages) {
      await expectLater(client.headUrl(left), throwsA(isA<SocketException>()));
    }
  });

  test('a cave needs altitudes', () {
    final without = placed(cave.centreline);
    expect(
      () => TerrainCave(
        cave,
        // As an entrance's placement is before the ground's height is known.
        withoutAltitude(without),
      ),
      throwsArgumentError,
    );
  });
}
