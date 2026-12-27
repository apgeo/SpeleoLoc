import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:speleoloc/services/map/mbtiles_reader.dart';
import 'package:speleoloc/services/map/tile_disk_cache.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/online_map.dart';
import 'package:speleoloc/services/terrain_scene/own_map.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';

/// Keeps the name of every file and folder anything as much as mentions.
base class _Watched extends IOOverrides {
  final List<String> touched = [];

  @override
  File createFile(String path) {
    touched.add(path);
    return super.createFile(path);
  }

  @override
  Directory createDirectory(String path) {
    touched.add(path);
    return super.createDirectory(path);
  }
}

const _source = TileLayerSource(
  id: 'invented',
  name: 'Invented map',
  urlTemplate: 'https://{s}.tiles.invalid/{z}/{y}/{x}.png',
  subdomains: ['a', 'b'],
  attribution: '© Nobody',
  maxNativeZoom: 17,
);
const _id = SourceTileId(3, 4, 5);
final _picture = Uint8List(20)..setRange(0, 4, [0x89, 0x50, 0x4e, 0x47]);

void main() {
  late List<http.Request> asked;
  late int gaveUp;
  setUp(() {
    asked = [];
    gaveUp = 0;
  });

  OnlineMap map(
    FutureOr<http.Response> Function(http.Request) answer, {
    Duration timeout = const Duration(seconds: 10),
  }) => OnlineMap(
    _source,
    client: MockClient((request) async {
      asked.add(request);
      return answer(request);
    }),
    onUnreachable: () => gaveUp++,
    timeout: timeout,
  );

  Future<void> ask(OnlineMap map, int times) async {
    for (var i = 0; i < times; i++) {
      expect(await map.tile(_id), isNull);
    }
  }

  test('asks for a tile as the server wants it, and says which app', () async {
    final online = map((_) => http.Response.bytes(_picture, 200));
    expect(await online.tile(_id), _picture);
    await online.tile(const SourceTileId(3, 5, 5));
    expect(
      [for (final request in asked) '${request.url}'],
      [
        'https://b.tiles.invalid/3/5/4.png',
        'https://a.tiles.invalid/3/5/5.png',
      ],
    );
    expect(asked.first.headers['user-agent'], startsWith('SpeleoLoc'));
    expect((online.maximumLevel, online.credit), (17, '© Nobody'));
  });

  test(
    'gives up when nothing comes any more, once, and asks no more',
    () async {
      for (final answer in <http.Response Function(http.Request)>[
        (_) => throw const SocketException('no network'),
        (_) => throw http.ClientException('cut off'),
        (_) => http.Response('busy', 503),
        (_) => http.Response('<html>Log in to this Wi-Fi</html>', 200),
      ]) {
        asked.clear();
        gaveUp = 0;
        await ask(map(answer), 9);
        expect(gaveUp, 1);
        expect(asked, hasLength(4));
      }
      gaveUp = 0;
      await ask(
        map(
          (_) => Completer<http.Response>().future,
          timeout: const Duration(milliseconds: 1),
        ),
        5,
      );
      expect(gaveUp, 1);
    },
  );

  test('a map with holes in it is not a lost network', () async {
    await ask(map((_) => http.Response('none', 404)), 9);
    expect(asked, hasLength(9));
    var n = 0;
    final flaky = map(
      (_) => n++ % 4 == 3
          ? http.Response.bytes(_picture, 200)
          : http.Response('busy', 503),
    );
    for (var i = 0; i < 20; i++) {
      await flaky.tile(_id);
    }
    expect(gaveUp, 0);
  });

  test('nothing of an online map is written to disk', () async {
    final watched = _Watched();
    await IOOverrides.runWithIOOverrides(() async {
      final server = TerrainSceneServer(loadAsset: (_) async => null);
      final page = await server.start();
      final client = HttpClient();
      try {
        final url = server.serveMap(
          map((_) => http.Response.bytes(_picture, 200)),
        );
        for (var x = 0; x < 6; x++) {
          final request = await client.getUrl(
            page.resolve(
              url
                  .replaceFirst('{z}', '4')
                  .replaceFirst('{x}', '$x')
                  .replaceFirst('{y}', '1'),
            ),
          );
          final response = await request.close();
          expect(response.statusCode, 200);
          expect(
            response.headers.value('cache-control'),
            'no-store',
            reason: 'nor may the browser keep it',
          );
          expect(await response.expand((part) => part).toList(), _picture);
        }
      } finally {
        client.close();
        await server.stop();
      }
    }, watched);
    expect(asked, hasLength(6));
    expect(watched.touched, isEmpty);

    // The surface map's way, which does keep them, would have been noticed.
    final folder = Directory.systemTemp.createTempSync('online_map_');
    addTearDown(() => folder.deleteSync(recursive: true));
    await IOOverrides.runWithIOOverrides(
      () => loadTileBytes(
        cache: TileDiskCache(folder),
        sourceId: 'invented',
        z: 1,
        x: 1,
        y: 1,
        url: Uri.parse('https://a.tiles.invalid/1/1/1.png'),
        client: MockClient((_) async => http.Response.bytes(_picture, 200)),
      ),
      watched,
    );
    expect(watched.touched, isNotEmpty);
  });

  test('an own map covers what its file says, or everything', () {
    MbTilesMetadata metadata(List<double?> b) => MbTilesMetadata(
      format: 'png',
      west: b[0],
      south: b[1],
      east: b[2],
      north: b[3],
    );
    const everything = (west: -180.0, south: -85.0, east: 180.0, north: 85.0);
    expect(OwnMap.boundsOf(metadata([20, 40, 21, 41])), (
      west: 20.0,
      south: 40.0,
      east: 21.0,
      north: 41.0,
    ));
    expect(OwnMap.boundsOf(metadata([-200, -90, 200, 90])), everything);
    expect(OwnMap.boundsOf(metadata([21, 40, 20, 41])), everything);
    expect(OwnMap.boundsOf(metadata([null, null, null, null])), everything);
  });
}
