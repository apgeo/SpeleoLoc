import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_gathering.dart';
import 'package:speleoloc/services/terrain/areas/stored_terrain_tiles.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/server_ground_plan.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/clock.dart';

import '../../../support/fake_server_ground.dart';
import '../../../support/invented_terrain_area.dart';
import '../convert/quantized_mesh_reader.dart';

/// Squares copied from an invented installation's ground.
void main() {
  const cell = GroundTileId(9, 426, 384);
  final other = eastOf(cell);

  late Directory folder;
  late FakeServerGround server;
  late TerrainAreaStore store;
  late FakeClock clock;
  late List<Duration> waits;
  int? free;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('server_ground_');
    server = FakeServerGround();
    clock = FakeClock(DateTime.utc(2026, 5, 6, 7));
    store = TerrainAreaStore(() async => folder);
    waits = [];
    free = null;
  });
  tearDown(() {
    store.dispose();
    folder.deleteSync(recursive: true);
  });

  ServerGroundDownloader downloader([http.Client? client]) =>
      ServerGroundDownloader(
        store: store,
        http: TerrainHttp(
          client ?? server.client,
          wait: (d) async => waits.add(d),
          patience: const Duration(minutes: 3),
          stayOnHost: true,
          clock: clock,
        ),
        freeBytes: () async => free,
        clock: clock,
      );

  Future<void> download({
    GroundTileId at = cell,
    DownloadCancel? cancel,
    ServerGround? ground,
    Set<TerrainAreaKey> replaced = const {},
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  }) => downloader().download(
    ground ?? server.ground,
    at,
    replaced: replaced,
    cancel: cancel ?? DownloadCancel(),
    mayFetch: mayFetch,
    onProgress: onProgress,
  );

  Matcher fails(TerrainDownloadProblem problem) => throwsA(
    isA<TerrainDownloadException>().having(
      (e) => e.problem,
      'problem',
      problem,
    ),
  );

  ServerGroundPlan planOf([GroundTileId at = cell]) =>
      ServerGroundPlan(at, has: server.has);

  String nameOf(FakeServerGround server, [GroundTileId at = cell]) =>
      '${server.ground.sourceId}_13_${at.x}_${at.y}.area';

  List<String> names() =>
      [for (final e in folder.listSync()) p.basename(e.path)]..sort();

  Future<StoredTerrainTiles> openAt([GroundTileId at = cell]) async {
    final tiles = (await store.openAt(at))!;
    addTearDown(tiles.close);
    return tiles;
  }

  Future<Set<GroundTileId>> held(StoredTerrainTiles tiles) async => {
    for (final (z, ranges) in (await tiles.groundAvailable()).indexed)
      for (final r in ranges)
        for (var x = r.startX; x <= r.endX; x++)
          for (var y = r.startY; y <= r.endY; y++) GroundTileId(z, x, y),
  };

  test('complete, it is one usable area of its own source', () async {
    final progress = <(int, int)>[];
    await download(onProgress: (done, total) => progress.add((done, total)));
    final plan = planOf();
    expect(names(), [nameOf(server)]);
    expect(server.tiles.toSet(), plan.fetched.toSet());
    expect(server.tiles, hasLength(plan.fetched.length));
    expect(server.mostOpen, 4);
    expect(progress.last.$1, progress.last.$2);
    expect(progress, hasLength(progress.last.$2));

    final area = (await store.list()).single;
    expect(area.info!.origin!.groundId, 'invented-ground');
    expect(area.info!.origin!.serverName, 'Invented club');
    expect(area.info!.created, clock.now());
    expect(area.info!.credits, [
      (text: 'Invented club', licence: null, link: null),
      (
        text: 'Invented region model; Țară inventată',
        licence: 'Free for any use, with attribution.',
        link: null,
      ),
    ]);

    final tiles = await openAt();
    // The same tiles as from the open service.
    final same = TerrainAreaPlan(cell);
    expect(await held(tiles), {
      for (var zoom = 0; zoom <= 12; zoom++) ...same.groundFrom(zoom),
    });
    expect(gzip.decode((await tiles.ground(cell))!), FakeServerGround.flatMesh);
    expect(tiles.picturesToZoom, 12);
    for (final picture in same.sources.where(same.hasPicture)) {
      expect(await tiles.picture(picture), isNotNull);
    }
    // It never passes for ground of the open service.
    expect(await store.open(), isNull);
  });

  test(
    'says nothing about the caver, and asks nothing beyond the square',
    () async {
      await download();
      for (final request in server.requests) {
        expect(
          {for (final name in request.headers.keys) name.toLowerCase()},
          {'user-agent'},
        );
        expect(request.headers['user-agent'], 'SpeleoLoc');
        expect(request.url.query, isEmpty);
        expect(request.followRedirects, isFalse);
      }
      // What is asked for depends on the square and nothing else.
      final first = server.tiles.toSet();
      await store.delete((await store.list()).single.key);
      server.requests.clear();
      await download();
      expect(server.tiles.toSet(), first);
    },
  );

  test('without credit or licence there is none to show', () async {
    server = FakeServerGround(attribution: null, licence: null);
    await download();
    expect((await store.list()).single.info!.credits, [
      (text: 'Invented club', licence: null, link: null),
    ]);
  });

  test('cut off, it goes on from the tile reached', () async {
    server.answer = (_) =>
        server.tiles.length > 100 ? throw const SocketException('gone') : null;
    await expectLater(download(), fails(TerrainDownloadProblem.offline));
    expect(await store.list(), isEmpty);
    expect(names(), ['${nameOf(server)}.tiles.part']);

    server.answer = null;
    server.requests.clear();
    await download();
    final all = planOf().fetched.length;
    expect(server.tiles.length, inInclusiveRange(all - 100, all - 96));
    expect(names(), [nameOf(server)]);
  });

  test('cancelled, it goes on from the tile reached too', () async {
    final cancel = DownloadCancel();
    server.answer = (_) {
      if (server.tiles.length >= 60) cancel.cancel();
      return null;
    };
    await expectLater(
      download(cancel: cancel),
      fails(TerrainDownloadProblem.cancelled),
    );
    expect(names(), ['${nameOf(server)}.tiles.part']);
    server.requests.clear();
    server.answer = null;
    await download();
    expect(
      server.tiles.length,
      lessThanOrEqualTo(planOf().fetched.length - 55),
    );
  });

  test('cancelled while the area is being made, it leaves none', () async {
    final cancel = DownloadCancel();
    final fetched = planOf().fetched.length;
    await expectLater(
      download(
        cancel: cancel,
        onProgress: (done, _) {
          if (done == fetched + 20) cancel.cancel();
        },
      ),
      fails(TerrainDownloadProblem.cancelled),
    );
    expect(names(), ['${nameOf(server)}.tiles.part']);
  });

  test('a no to fetching more ends it', () async {
    await expectLater(
      download(
        mayFetch: () async {
          if (server.tiles.length > 40) {
            throw const TerrainDownloadException(
              TerrainDownloadProblem.needsWifi,
            );
          }
        },
      ),
      fails(TerrainDownloadProblem.needsWifi),
    );
    expect(server.tiles.length, lessThan(56));
  });

  test('a tile that is named and not there is left out of the list', () async {
    const gone = GroundTileId(13, 426 * 16 + 3, 384 * 16 + 5);
    server.answer = (uri) =>
        FakeServerGround.tileOf(uri) == gone ? http.Response('', 404) : null;
    await download();
    final tiles = await openAt();
    expect(await tiles.ground(gone), isNull);
    final all = await held(tiles);
    expect(all, isNot(contains(gone)));
    expect(all, contains(gone.parent));
    expect(all, contains(GroundTileId(13, gone.x + 1, gone.y)));
    expect(server.tiles.where((t) => t == gone), hasLength(1));
  });

  test('how deep it goes is said by the list of tiles', () async {
    server = FakeServerGround(toLevel: 10);
    await download();
    final tiles = await openAt();
    expect(
      {for (final id in await held(tiles)) id.z},
      {for (var z = 0; z <= 10; z++) z},
    );
    expect(tiles.picturesToZoom, 9);
  });

  test('half of the world that the server lacks is flat', () async {
    const west = GroundTileId(0, 0, 0);
    (server.layerJson['available']! as List)[0] = [
      {'startX': 1, 'startY': 0, 'endX': 1, 'endY': 0},
    ];
    await download();
    expect(server.tiles, isNot(contains(west)));
    final mesh = QuantizedMeshReader(
      ConvertedGround(west, (await (await openAt()).ground(west))!),
    );
    expect(mesh.heights.values.toSet(), {0});
  });

  group('the ground', () {
    test('that is gone when the download begins', () async {
      server.answer = (_) => http.Response('', 404);
      await expectLater(download(), fails(TerrainDownloadProblem.groundGone));
      expect(names(), isEmpty);
    });

    test('that goes on the way is not made of what came before', () async {
      var asked = 0;
      server.answer = (_) => ++asked > 300 ? http.Response('', 404) : null;
      await expectLater(download(), fails(TerrainDownloadProblem.groundGone));
      expect(names(), isEmpty);
    });

    test('that is made again on the way is not mixed with the old', () async {
      final again = {
        ...server.layerJson,
        'tiles': ['{z}/{x}/{y}.terrain?v=b'],
      };
      http.Response list() => http.Response(jsonEncode(again), 200);
      server.answer = (uri) =>
          server.tiles.length > 300 && uri.path.endsWith('layer.json')
          ? list()
          : null;
      await expectLater(download(), fails(TerrainDownloadProblem.groundGone));
      expect(names(), isEmpty);

      // Nor when that happens between two attempts.
      server.requests.clear();
      server.answer = (_) => server.tiles.length > 100
          ? throw const SocketException('gone')
          : null;
      await expectLater(download(), fails(TerrainDownloadProblem.offline));
      server.requests.clear();
      server.answer = (uri) => uri.path.endsWith('layer.json') ? list() : null;
      await download();
      expect(server.tiles, hasLength(planOf().fetched.length));
    });

    test('that has nothing of the square', () async {
      await expectLater(
        download(at: const GroundTileId(9, 100, 300)),
        fails(TerrainDownloadProblem.groundGone),
      );
      expect(
        await downloader().covered(server.ground, {
          cell,
          const GroundTileId(9, 100, 300),
        }, DownloadCancel()),
        {cell},
      );
      expect(server.tiles, isEmpty, reason: 'only its list is asked for');
    });

    test('of another version is another source', () async {
      final cancel = DownloadCancel();
      server.answer = (_) {
        if (server.tiles.length >= 60) cancel.cancel();
        return null;
      };
      await expectLater(
        download(cancel: cancel),
        fails(TerrainDownloadProblem.cancelled),
      );
      final next = FakeServerGround(version: '1.1.0-bbbbbbbbbbbb');
      expect(next.ground.sourceId, isNot(server.ground.sourceId));
      server = next;
      await download();
      // None of the tiles of the old one were used.
      expect(server.tiles, hasLength(planOf().fetched.length));
      expect(names(), [nameOf(server)]);
    });
  });

  group('asking what the ground covers', () {
    Future<Set<GroundTileId>> covered({
      int mostBytes = 1 << 20,
      Duration patience = const Duration(seconds: 10),
    }) => ServerGroundDownloader(
      store: store,
      http: TerrainHttp(
        server.client,
        wait: (d) async => waits.add(d),
        patience: const Duration(minutes: 3),
      ),
      freeBytes: () async => null,
      patience: patience,
    ).covered(server.ground, {cell}, DownloadCancel(), mostBytes: mostBytes);

    test('is done once, whatever comes of it', () async {
      for (final (status, problem) in [
        (500, TerrainDownloadProblem.service),
        (429, TerrainDownloadProblem.busy),
      ]) {
        server.requests.clear();
        server.answer = (_) =>
            http.Response('', status, headers: {'retry-after': '60'});
        await expectLater(covered(), fails(problem));
        expect(server.requests, hasLength(1));
        expect(waits, isEmpty);
      }
    });

    test('ends when no answer comes in time', () async {
      server.answer = (_) => Completer<http.Response>().future;
      await expectLater(
        covered(patience: const Duration(milliseconds: 100)),
        fails(TerrainDownloadProblem.offline),
      );
    });

    test('takes no more than is allowed', () async {
      expect(await covered(), {cell});
      await expectLater(
        covered(mostBytes: 200),
        fails(TerrainDownloadProblem.faulty),
      );
    });
  });

  group('a copy that is on the phone', () {
    /// Lets [some] of the tiles of the square's finest level go missing.
    void lose(bool Function(GroundTileId id) some) => server.answer = (uri) {
      final id = FakeServerGround.tileOf(uri);
      return id != null && id.z == 13 && some(id)
          ? http.Response('', 404)
          : null;
    };
    late File file;
    late List<int> before;
    setUp(() async {
      await download();
      file = File(p.join(folder.path, nameOf(server)));
      before = file.readAsBytesSync();
      clock.advance(const Duration(days: 1));
    });

    test('stays when the server has lost much of it since', () async {
      for (final some in <bool Function(GroundTileId)>[
        (_) => true,
        (id) => id.x.isEven,
      ]) {
        lose(some);
        await expectLater(
          download(),
          fails(TerrainDownloadProblem.lessThanKept),
        );
        expect(names(), [nameOf(server)]);
        expect(file.readAsBytesSync(), before);
      }
      server.answer = null;
      await download();
      expect((await store.list()).single.info!.created, clock.now());
    });

    test('goes for one that lacks a few tiles', () async {
      lose((id) => id.x == 426 * 16);
      await download();
      expect((await store.list()).single.info!.created, clock.now());
    });

    test('goes for anything when it is damaged', () async {
      TerrainAreaFile.markDamaged(file.path);
      lose((_) => true);
      await download();
      expect((await store.list()).single.info!.damaged, isFalse);
    });

    test('of an earlier version stays too when it is clearly better', () async {
      final old = (await store.list()).single.key;
      server = FakeServerGround(version: '1.1.0-bbbbbbbbbbbb', toLevel: 11);
      await download(replaced: {old});
      expect((await store.list()).map((a) => a.key), hasLength(2));
      expect(file.readAsBytesSync(), before);
    });
  });

  test('a new copy takes the place of one whose ground is gone', () async {
    await download();
    final old = (await store.list()).single.key;
    writeInventedArea(folder, cell);
    server = FakeServerGround(id: 'made-again');
    server.answer = (_) => http.Response('', 500);
    await expectLater(
      download(replaced: {old}),
      fails(TerrainDownloadProblem.service),
    );
    expect((await store.list()).map((a) => a.key), contains(old));

    server.answer = null;
    await download(replaced: {old});
    expect(names(), ['mapterhorn_13_426_384.area', nameOf(server)]..sort());
  });

  group('tiles', () {
    for (final packed in [true, false]) {
      test('that come ${packed ? 'packed' : 'as they are'} are kept the same, '
          'by the platform\'s own client', () async {
        final real = await serveGround(server, packed: packed);
        addTearDown(() => real.close(force: true));
        final client = http.Client();
        addTearDown(client.close);
        server = FakeServerGround(
          address: 'http://127.0.0.1:${real.port}/terrain/builds/invented/',
        );
        await downloader(
          client,
        ).download(server.ground, cell, cancel: DownloadCancel());
        final tiles = await openAt();
        expect(
          gzip.decode((await tiles.ground(cell))!),
          FakeServerGround.flatMesh,
        );
      });
    }

    http.Response packed(List<int> body, {String? as = 'gzip'}) =>
        http.Response.bytes(body, 200, headers: {'content-encoding': ?as});

    test('that a client passes on packed are unpacked', () async {
      server.answer = (uri) => FakeServerGround.tileOf(uri) == null
          ? null
          : packed(gzip.encode(FakeServerGround.flatMesh));
      await download();
      expect(
        gzip.decode((await (await openAt()).ground(cell))!),
        FakeServerGround.flatMesh,
      );
    });

    /// Answers for every tile, and never as ground.
    void everyTile(http.Response Function() wrong) =>
        server.answer = (uri) =>
            FakeServerGround.tileOf(uri) == null ? null : wrong();

    test('that are packed without a word are no ground', () async {
      everyTile(() => packed(gzip.encode(FakeServerGround.flatMesh), as: null));
      await expectLater(download(), fails(TerrainDownloadProblem.faulty));
      expect(names(), isEmpty);
    });

    test('that unpack without end are given up', () async {
      final bomb = gzip.encode(Uint8List(64 * 1024 * 1024));
      everyTile(() => packed(bomb));
      await expectLater(download(), fails(TerrainDownloadProblem.faulty));
    });

    test('that are empty are not taken for missing', () async {
      everyTile(() => http.Response('', 200));
      await expectLater(download(), fails(TerrainDownloadProblem.faulty));
    });

    test('that are far too large are not read to their end, nor all asked '
        'for', () async {
      everyTile(() => http.Response.bytes(Uint8List(3 * 1024 * 1024), 200));
      await expectLater(download(), fails(TerrainDownloadProblem.faulty));
      expect(server.tiles.length, lessThan(30));
    });

    test('that are too much together are given up', () async {
      // Good ground with a long extension behind it, which readers skip.
      const more = 200 * 1024;
      final large = Uint8List.fromList([
        ...FakeServerGround.flatMesh,
        ...(ByteData(5)
              ..setUint8(0, 200)
              ..setUint32(1, more, Endian.little))
            .buffer
            .asUint8List(),
        ...Uint8List(more),
      ]);
      server.tile = (_) => large;
      await expectLater(download(), fails(TerrainDownloadProblem.faulty));
      expect(
        server.tiles.length * large.length,
        lessThan(TerrainAreaSizes.mostServerCellBytes + 8 * large.length),
      );
      expect(names(), isEmpty);
    });

    test('that are the page of a login are not taken for ground', () async {
      server.answer = (uri) => http.Response(
        '<html>log in</html>',
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
      await expectLater(download(), fails(TerrainDownloadProblem.service));
    });

    /// Ground tiles of the square at level 12.
    GroundTileId inCell(int i) =>
        GroundTileId(12, 426 * 8 + i % 8, 384 * 8 + i ~/ 8);

    /// Cuts [bad] off, each as often as said.
    void cutOff(Map<GroundTileId, int> bad) => server.answer = (uri) {
      final id = FakeServerGround.tileOf(uri), left = bad[id];
      if (left == null || left == 0) return null;
      bad[id!] = left - 1;
      return http.Response.bytes(
        FakeServerGround.flatMesh.sublist(0, 120),
        200,
      );
    };

    test('of which one came damaged are not all fetched again', () async {
      cutOff({inCell(5): 1});
      await download();
      expect(server.tiles, hasLength(planOf().fetched.length + 1));
      expect(server.tiles.where((t) => t == inCell(5)), hasLength(2));
      expect(await (await openAt()).ground(inCell(5)), isNotNull);
    });

    test(
      'of which a few stay unreadable leave them to the one above',
      () async {
        cutOff({
          for (var i = 0; i < ServerGroundGathering.mostLeftOut; i++)
            inCell(i): 9,
        });
        await download();
        final tiles = await openAt();
        expect(await tiles.ground(inCell(0)), isNull);
        expect(await tiles.ground(inCell(0).parent), isNotNull);
        expect(await tiles.ground(inCell(6)), isNotNull);
        expect(server.tiles.where((t) => t == inCell(0)), hasLength(2));
      },
    );

    test('of which more stay unreadable are no ground', () async {
      writeInventedArea(folder, cell);
      cutOff({
        for (var i = 0; i <= ServerGroundGathering.mostLeftOut; i++)
          inCell(i): 9,
      });
      await expectLater(download(), fails(TerrainDownloadProblem.faulty));
      expect(names(), ['mapterhorn_13_426_384.area']);
    });

    test('kept from an attempt cut off are looked at too', () async {
      cutOff({inCell(5): 1});
      final passing = server.answer!;
      server.answer = (uri) =>
          server.tiles.length > planOf().fetched.length - 20
          ? throw const SocketException('')
          : passing(uri);
      await expectLater(download(), fails(TerrainDownloadProblem.offline));
      server.answer = null;
      server.requests.clear();
      await download();
      expect(await (await openAt()).ground(inCell(5)), isNotNull);
    });
  });

  group('a server that asks for a rest', () {
    test('gets it, and the download goes on', () async {
      var refused = 0;
      server.answer = (uri) => server.tiles.length > 50 && refused++ < 3
          ? http.Response(
              '',
              refused == 2 ? 503 : 429,
              headers: {'retry-after': '20'},
            )
          : null;
      await download();
      expect((await store.list()).single.isUsable, isTrue);
      expect(waits, isNotEmpty);
      expect(waits.toSet(), {const Duration(seconds: 20)});
    });

    test('until a date gets it as well', () async {
      var refused = false;
      server.answer = (_) {
        if (refused) return null;
        refused = true;
        return http.Response(
          '',
          503,
          headers: {
            'retry-after': HttpDate.format(
              clock.now().add(const Duration(seconds: 45)),
            ),
          },
        );
      };
      await download();
      expect(waits, [const Duration(seconds: 45)]);
    });

    test('again and again is left alone in the end', () async {
      server.answer = (uri) =>
          server.tiles.length > 50 ? http.Response('', 429) : null;
      await expectLater(download(), fails(TerrainDownloadProblem.busy));
      expect(
        waits.fold(Duration.zero, (sum, d) => sum + d),
        lessThan(const Duration(minutes: 13)),
      );
      expect(names(), ['${nameOf(server)}.tiles.part']);
    });

    test('for an hour is left alone at once', () async {
      server.answer = (_) =>
          http.Response('', 429, headers: {'retry-after': '3600'});
      await expectLater(download(), fails(TerrainDownloadProblem.busy));
      expect(waits, isEmpty);
    });
  });

  test('without room it does not begin', () async {
    free = 20 * 1024 * 1024;
    await expectLater(download(), fails(TerrainDownloadProblem.diskFull));
    expect(server.requests, isEmpty);
  });

  test('neighbouring squares meet without a gap', () async {
    server = FakeServerGround(cells: {cell, other});
    server.tile = (id) => inventedMesh(id, inventedHills, whole: id.z > 8);
    await download();
    final one = await openAt();
    final area = File(p.join(folder.path, nameOf(server)));
    final aside = area.readAsBytesSync();
    await store.delete((await store.list()).single.key);
    await download(at: other);
    final two = await openAt(other);
    expect(await store.openAt(cell), isNull);
    final writtenAgain = <SourceTileId>{};
    for (final picture in planOf().pictures) {
      if (await two.picture(picture) case final there?) {
        writtenAgain.add(picture);
        expect(await one.picture(picture), there, reason: '$picture');
      }
    }
    expect(writtenAgain.where((p) => p.z >= 8), isNotEmpty);

    area.writeAsBytesSync(aside);
    final both = await openAt();
    expect(both.areas, hasLength(2));
    expect((await both.groundAvailable())[13], [
      (
        startX: 426 * 16,
        startY: 384 * 16,
        endX: 428 * 16 - 1,
        endY: 384 * 16 + 15,
      ),
    ]);
    // Along the shared edge both sides have the same heights.
    for (var y = 384 * 16; y < 385 * 16; y++) {
      QuantizedMeshReader mesh(GroundTileId id, List<int> data) =>
          QuantizedMeshReader(ConvertedGround(id, Uint8List.fromList(data)));
      final west = GroundTileId(13, 427 * 16 - 1, y);
      final east = GroundTileId(13, 427 * 16, y);
      final a = mesh(west, (await both.ground(west))!);
      final b = mesh(east, (await both.ground(east))!);
      for (var step = 0; step <= 64; step++) {
        expect(
          a.heights[(64, step)],
          closeTo(b.heights[(0, step)]!, a.quantum + b.quantum),
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('its height above the sea is kept, and taken off the colours', () async {
    server = FakeServerGround(heightOffsetM: 41.5);
    server.tile = (id) => inventedMesh(id, (_, _) => 41.5);
    await download();
    final tiles = await openAt();
    expect(tiles.heightOffsetM, 41.5);
    // At 41.5 this ground is the sea.
    final picture = img.decodePng(
      (await tiles.picture(planOf().pictures.last))!,
    )!;
    final pixel = picture.getPixel(100, 100);
    expect((pixel.r, pixel.g, pixel.b), (92, 134, 164));
  });

  test('a layer.json that is not one is refused', () async {
    for (final wrong in [
      '<html>',
      '[]',
      '{}',
      jsonEncode({...server.layerJson, 'scheme': 'slippyMap'}),
      jsonEncode({...server.layerJson, 'format': 'heightmap-1.0'}),
      jsonEncode({
        ...server.layerJson,
        'available': [
          [
            {'startX': 'a'},
          ],
        ],
      }),
    ]) {
      server.answer = (_) => http.Response(wrong, 200);
      await expectLater(
        download(),
        fails(TerrainDownloadProblem.service),
        reason: wrong,
      );
    }
  });
}
