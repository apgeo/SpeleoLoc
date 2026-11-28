import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:speleoloc/services/map/tile_cache_location.dart';
import 'package:speleoloc/services/map/tile_disk_cache.dart';

void main() {
  late Directory tempDir;
  late TileDiskCache cache;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('tile_cache_test');
    cache = TileDiskCache(Directory('${tempDir.path}/tile_cache'));
  });

  tearDown(() {
    tempDir.deleteSync(recursive: true);
  });

  group('TileDiskCache', () {
    test('write/read round trip under the per-source layout', () async {
      await cache.write('osm', 12, 2282, 1441, [1, 2, 3]);

      final cached = await cache.read('osm', 12, 2282, 1441);
      expect(cached, isNotNull);
      expect(cached!.bytes, [1, 2, 3]);
      expect(
        cache.fileFor('osm', 12, 2282, 1441).path.replaceAll('\\', '/'),
        endsWith('tile_cache/osm/12/2282_1441.png'),
      );
    });

    test('read misses return null', () async {
      expect(await cache.read('osm', 1, 2, 3), isNull);
    });

    test('totalSizeBytes sums every tile and clear removes them', () async {
      await cache.write('osm', 1, 0, 0, List.filled(100, 7));
      await cache.write('opentopomap', 2, 1, 1, List.filled(50, 7));

      expect(await cache.totalSizeBytes(), 150);
      await cache.clear();
      expect(await cache.totalSizeBytes(), 0);
      expect(await cache.read('osm', 1, 0, 0), isNull);
    });
  });

  group('the size cap', () {
    final start = DateTime(2026, 11, 1, 12);

    TileDiskCache capped(int maxBytes, {int recountEvery = 500}) =>
        TileDiskCache(
          Directory('${tempDir.path}/tile_cache'),
          maxBytes: maxBytes,
          recountEvery: recountEvery,
          now: () => start.add(const Duration(days: 1)),
        );

    /// A tile of [size] bytes fetched [minutes] after [start].
    Future<void> tileAt(
      TileDiskCache cache,
      int x,
      int minutes, {
      int size = 100,
    }) async {
      await cache.write('osm', 5, x, 0, List.filled(size, 7));
      cache
          .fileFor('osm', 5, x, 0)
          .setLastModifiedSync(start.add(Duration(minutes: minutes)));
    }

    bool held(TileDiskCache cache, int x) =>
        cache.fileFor('osm', 5, x, 0).existsSync();

    test('a trim removes the tiles fetched longest ago until the cache '
        'fits', () async {
      final cache = capped(1000);
      // The order of the names is not the order they were fetched in.
      for (final (x, minutes) in [(3, 20), (5, 0), (2, 50), (0, 10), (1, 30)]) {
        await tileAt(cache, x, minutes, size: 300);
      }

      await cache.trim();

      // Down to 90 % of the cap: the two fetched first go.
      expect(await cache.totalSizeBytes(), 900);
      expect(
        [
          for (final x in [5, 0, 3, 1, 2]) held(cache, x),
        ],
        [false, false, true, true, true],
      );
    });

    test('a cache under its cap keeps every tile', () async {
      final cache = capped(1000);
      await tileAt(cache, 0, 0);
      await tileAt(cache, 1, 1);

      await cache.trim();

      expect(held(cache, 0), isTrue);
      expect(held(cache, 1), isTrue);
    });

    test('a trim removes part-written tiles left behind, not one being '
        'written', () async {
      final cache = capped(1000);
      final dir = Directory('${tempDir.path}/tile_cache/osm/5')
        ..createSync(recursive: true);
      final stale = File('${dir.path}/0_0.png.tmp')..writeAsBytesSync([1]);
      stale.setLastModifiedSync(start);
      final fresh = File('${dir.path}/1_0.png.tmp')..writeAsBytesSync([1]);
      fresh.setLastModifiedSync(start.add(const Duration(days: 1)));

      await cache.trim();

      expect(stale.existsSync(), isFalse);
      expect(fresh.existsSync(), isTrue);
    });

    /// Waits for the trim a write started in the background to bring
    /// [done] about.
    Future<void> eventually(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    test(
      'writes past the cap trim the cache once it has been counted',
      () async {
        final cache = capped(1000);
        await cache.trim();
        for (var x = 0; x < 4; x++) {
          await tileAt(cache, x, x, size: 300);
        }

        await eventually(() => !held(cache, 0));

        expect(held(cache, 0), isFalse);
        expect(held(cache, 3), isTrue);
        expect(await cache.totalSizeBytes(), lessThanOrEqualTo(1000));
      },
    );

    test('writes under the cap still sweep the cache every so often', () async {
      final cache = capped(1000, recountEvery: 3);
      await cache.trim();
      final dir = Directory('${tempDir.path}/tile_cache/osm/5')
        ..createSync(recursive: true);
      final stale = File('${dir.path}/9_9.png.tmp')..writeAsBytesSync([1]);
      stale.setLastModifiedSync(start);

      await tileAt(cache, 0, 0);
      await tileAt(cache, 1, 1);
      expect(stale.existsSync(), isTrue);
      await tileAt(cache, 2, 2);
      await eventually(() => !stale.existsSync());

      expect(stale.existsSync(), isFalse);
      expect(
        [
          for (final x in [0, 1, 2]) held(cache, x),
        ],
        [true, true, true],
      );
    });
  });

  group('the cache folder', () {
    late Directory support;
    late Directory caches;

    setUp(() {
      support = Directory('${tempDir.path}/support')..createSync();
      caches = Directory('${tempDir.path}/caches')..createSync();
      File('${support.path}/$tileCacheFolderName/osm/1/0_0.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
    });

    Future<Directory> rootOn(TargetPlatform platform) async {
      Future<void>? removal;
      final root = await tileCacheRoot(
        platform: platform,
        supportDir: () async => support,
        cachesDir: () async => caches,
        onRemovingEarlier: (r) => removal = r,
      );
      await removal;
      return root;
    }

    test(
      'on iOS is the caches folder, and the earlier one is removed',
      () async {
        final root = await rootOn(TargetPlatform.iOS);

        expect(root.path, '${caches.path}/$tileCacheFolderName');
        expect(
          Directory('${support.path}/$tileCacheFolderName').existsSync(),
          isFalse,
        );
      },
    );

    test('on Android stays in the support folder', () async {
      final root = await rootOn(TargetPlatform.android);

      expect(root.path, '${support.path}/$tileCacheFolderName');
      expect(File('${root.path}/osm/1/0_0.png').existsSync(), isTrue);
    });
  });

  group('loadTileBytes', () {
    final url = Uri.parse('https://tile.example/12/2282/1441.png');

    // Payloads must pass the image sniff; a PNG signature is enough.
    List<int> png(List<int> payload) => [
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      0,
      0,
      0,
      0,
      ...payload,
    ];

    http.Client clientReturning(List<int> bytes, {int status = 200}) =>
        MockClient((request) async {
          return http.Response.bytes(bytes, status);
        });

    http.Client failingClient() =>
        MockClient((request) async => throw const SocketException('offline'));

    test('fetches, caches and returns network bytes on a miss', () async {
      final bytes = await loadTileBytes(
        cache: cache,
        sourceId: 'osm',
        z: 12,
        x: 2282,
        y: 1441,
        url: url,
        client: clientReturning(png([9])),
      );

      expect(bytes, png([9]));
      expect((await cache.read('osm', 12, 2282, 1441))!.bytes, png([9]));
    });

    test('a fresh cached tile skips the network entirely', () async {
      await cache.write('osm', 12, 2282, 1441, [1, 1, 1]);

      final bytes = await loadTileBytes(
        cache: cache,
        sourceId: 'osm',
        z: 12,
        x: 2282,
        y: 1441,
        url: url,
        client: MockClient((_) async => fail('network must not be hit')),
      );
      expect(bytes, [1, 1, 1]);
    });

    test('a stale tile is refetched when the network works', () async {
      await cache.write('osm', 12, 2282, 1441, [1, 1, 1]);

      final bytes = await loadTileBytes(
        cache: cache,
        sourceId: 'osm',
        z: 12,
        x: 2282,
        y: 1441,
        url: url,
        client: clientReturning(png([2])),
        now: () => DateTime.now().add(const Duration(days: 8)),
      );
      expect(bytes, png([2]));
      expect((await cache.read('osm', 12, 2282, 1441))!.bytes, png([2]));
    });

    test('a stale tile is served when the network fails', () async {
      await cache.write('osm', 12, 2282, 1441, [1, 1, 1]);

      final bytes = await loadTileBytes(
        cache: cache,
        sourceId: 'osm',
        z: 12,
        x: 2282,
        y: 1441,
        url: url,
        client: failingClient(),
        now: () => DateTime.now().add(const Duration(days: 8)),
      );
      expect(bytes, [1, 1, 1]);
    });

    test('non-200 responses fall back to the stale tile', () async {
      await cache.write('osm', 12, 2282, 1441, [1, 1, 1]);

      final bytes = await loadTileBytes(
        cache: cache,
        sourceId: 'osm',
        z: 12,
        x: 2282,
        y: 1441,
        url: url,
        client: clientReturning(png([0]), status: 503),
        now: () => DateTime.now().add(const Duration(days: 8)),
      );
      expect(bytes, [1, 1, 1]);
    });

    test('a 200 non-image body is never cached (captive portal)', () async {
      final html = '<html>login required</html>'.codeUnits;
      await expectLater(
        loadTileBytes(
          cache: cache,
          sourceId: 'osm',
          z: 12,
          x: 2282,
          y: 1441,
          url: url,
          client: clientReturning(html),
        ),
        throwsA(isA<HttpException>()),
      );
      expect(await cache.read('osm', 12, 2282, 1441), isNull);

      // With a stale tile present, the non-image body falls back to it.
      await cache.write('osm', 12, 2282, 1441, [1, 1, 1]);
      final bytes = await loadTileBytes(
        cache: cache,
        sourceId: 'osm',
        z: 12,
        x: 2282,
        y: 1441,
        url: url,
        client: clientReturning(html),
        now: () => DateTime.now().add(const Duration(days: 8)),
      );
      expect(bytes, [1, 1, 1]);
    });

    test('throws only with neither network nor cache', () async {
      await expectLater(
        loadTileBytes(
          cache: cache,
          sourceId: 'osm',
          z: 12,
          x: 2282,
          y: 1441,
          url: url,
          client: failingClient(),
        ),
        throwsA(isA<SocketException>()),
      );
    });

    test('passes the provider headers through to the request', () async {
      Map<String, String>? seen;
      await loadTileBytes(
        cache: cache,
        sourceId: 'osm',
        z: 1,
        x: 1,
        y: 1,
        url: url,
        client: MockClient((request) async {
          seen = request.headers;
          return http.Response.bytes(Uint8List.fromList(png([1])), 200);
        }),
        headers: {'User-Agent': 'speleoloc-test'},
      );
      expect(seen?['User-Agent'], 'speleoloc-test');
    });
  });
}
