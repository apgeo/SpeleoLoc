import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/stored_terrain_tiles.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../support/fake_ground_service.dart';

void main() {
  const cell = GroundTileId(9, 426, 384);
  const other = GroundTileId(9, 427, 384);
  final plan = TerrainAreaPlan(cell);

  late Directory folder;
  late FakeGroundService service;
  late FakeClock clock;
  late TerrainAreaStore store;
  late List<Duration> waits;
  int? free;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('terrain_areas_');
    service = FakeGroundService();
    clock = FakeClock(DateTime.now());
    store = TerrainAreaStore(() async => folder, clock: clock);
    waits = [];
    free = null;
  });
  tearDown(() {
    store.dispose();
    folder.deleteSync(recursive: true);
  });

  TerrainAreaDownloader downloader() => TerrainAreaDownloader(
    store: store,
    http: TerrainHttp(service.client, wait: (d) async => waits.add(d)),
    freeBytes: () async => free,
    clock: clock,
  );

  Future<void> download(GroundTileId cell, {DownloadCancel? cancel}) =>
      downloader().download(cell, cancel: cancel ?? DownloadCancel());

  Matcher fails(TerrainDownloadProblem problem) => throwsA(
    isA<TerrainDownloadException>().having(
      (e) => e.problem,
      'problem',
      problem,
    ),
  );

  List<String> names() =>
      [for (final e in folder.listSync()) p.basename(e.path)]..sort();

  Future<StoredTerrainTiles> openAll() async {
    final tiles = (await store.open())!;
    addTearDown(tiles.close);
    return tiles;
  }

  test('a complete download is one usable area', () async {
    final progress = <(int, int)>[];
    var changes = 0;
    store.changes.listen((_) => changes++);
    await downloader().download(
      cell,
      cancel: DownloadCancel(),
      onProgress: (done, total) => progress.add((done, total)),
    );

    expect(names(), ['mapterhorn_13_426_384.area']);
    expect(changes, 1);
    expect(progress.last.$1, progress.last.$2);
    expect(service.tiles.toSet(), hasLength(plan.sources.length));
    expect(service.tiles, hasLength(plan.sources.length));
    expect(service.mostOpen, 4);
    expect(
      {for (final r in service.requests) r.headers['user-agent']},
      {'SpeleoLoc'},
    );

    final area = (await store.list()).single;
    expect(area.key.cell, cell);
    expect(area.info!.groundTiles, plan.groundCount);
    expect(area.info!.created.isAtSameMomentAs(clock.now()), isTrue);
    expect(area.sizeBytes, File(area.path).lengthSync());

    final tiles = await openAll();
    expect(tiles.picturesToZoom, 12);
    expect(tiles.credits, [
      (
        text: '© Mapterhorn',
        licence: null,
        link: 'https://mapterhorn.com/attribution',
      ),
      (
        text: 'Invented valley survey, Țară inventată',
        licence: 'CC BY 4.0',
        link: 'https://example.org/valley',
      ),
      (
        text: 'Invented world survey, Someone',
        licence: 'Open licence',
        link: null,
      ),
    ]);
    final levels = await tiles.groundAvailable();
    expect(levels, hasLength(14));
    var told = 0;
    for (final (z, ranges) in levels.indexed) {
      for (final r in ranges) {
        for (var x = r.startX; x <= r.endX; x++) {
          for (var y = r.startY; y <= r.endY; y++) {
            told++;
            expect(await tiles.ground(GroundTileId(z, x, y)), isNotNull);
          }
        }
      }
    }
    expect(told, plan.groundCount);
    for (final source in plan.sources) {
      expect(
        await tiles.picture(source),
        plan.hasPicture(source) ? isNotNull : isNull,
      );
    }
    expect(await tiles.ground(const GroundTileId(9, 0, 0)), isNull);
  });

  test('where the service does not say which surveys, all are named', () async {
    service.answer = (uri) =>
        uri.path.endsWith('.mvt') ? http.Response('', 404) : null;
    await download(cell);
    expect((await store.list()).single.info!.credits, hasLength(4));
  });

  test('beside the open sea, the surveys of the land are named', () async {
    var asked = 0;
    service.answer = (uri) => uri.path.endsWith('.mvt') && asked++ == 0
        ? http.Response('', 204)
        : null;
    // Its surroundings reach over a border of the tiles that say which.
    await download(const GroundTileId(9, 424, 384));
    expect(asked, greaterThan(1));
    expect((await store.list()).single.info!.credits, hasLength(3));
  });

  test('in the open sea no survey is named', () async {
    service.answer = (uri) =>
        uri.path.endsWith('.mvt') ? http.Response('', 204) : null;
    await download(cell);
    expect((await store.list()).single.info!.credits, hasLength(1));
  });

  group('cancelled', () {
    test('leaves no area, and goes on from what was fetched', () async {
      final cancel = DownloadCancel();
      service.answer = (uri) {
        if (service.tiles.length >= 20) cancel.cancel();
        return null;
      };
      await expectLater(
        download(cell, cancel: cancel),
        fails(TerrainDownloadProblem.cancelled),
      );
      expect(names(), ['mapterhorn_13_426_384.area.tiles.part']);
      expect(await store.list(), isEmpty);
      expect(await store.open(), isNull);

      final first = service.tiles.length;
      expect(first, lessThan(25));
      service.answer = null;
      await download(cell);
      expect(names(), ['mapterhorn_13_426_384.area']);
      expect((await store.list()).single.isUsable, isTrue);
      // Four were under way when it stopped.
      expect(
        service.tiles.length,
        inInclusiveRange(plan.sources.length, plan.sources.length + 4),
      );
    });

    test('while its file is read back, does not come any more', () async {
      await download(cell);
      final whole = File((await store.list()).single.path);
      final draft = await store.beginDraft((await store.list()).single.key);
      whole.copySync(draft.areaPath);
      final cancel = DownloadCancel();
      final published = draft.publish(cancel);
      cancel.cancel();
      await store.delete(draft.key);
      expect(await published, isFalse);
      await draft.end();
      expect(names(), isEmpty);
    });

    test('its tiles go when another area is begun', () async {
      final cancel = DownloadCancel();
      service.answer = (uri) {
        if (service.tiles.length >= 5) cancel.cancel();
        return null;
      };
      await expectLater(
        download(cell, cancel: cancel),
        fails(TerrainDownloadProblem.cancelled),
      );
      service.answer = null;
      await download(other);
      expect(names(), ['mapterhorn_13_427_384.area']);
    });
  });

  test('a no to fetching more ends it, and keeps what was fetched', () async {
    var asked = 0, left = false;
    service.answer = (_) {
      left = left || service.tiles.length >= 20;
      return null;
    };
    await expectLater(
      downloader().download(
        cell,
        cancel: DownloadCancel(),
        mayFetch: () async {
          asked++;
          if (left) {
            throw const TerrainDownloadException(
              TerrainDownloadProblem.needsWifi,
            );
          }
        },
      ),
      fails(TerrainDownloadProblem.needsWifi),
    );
    final first = service.tiles.length;
    expect(first, inInclusiveRange(20, 32));
    expect(asked, lessThanOrEqualTo(4));
    expect(names(), ['mapterhorn_13_426_384.area.tiles.part']);

    service.answer = null;
    await download(cell);
    // Four were under way when it stopped.
    expect(
      service.tiles.length,
      inInclusiveRange(plan.sources.length, plan.sources.length + 4),
    );
  });

  group('the service', () {
    test('asking for a rest stops the download at once', () async {
      service.answer = (uri) =>
          service.tiles.length >= 10 ? http.Response('', 429) : null;
      await expectLater(download(cell), fails(TerrainDownloadProblem.busy));
      expect(service.tiles.length, lessThan(15));
      expect(waits, isEmpty);
    });

    test('failing now and then is asked again', () async {
      final failed = <Uri>{};
      service.answer = (uri) {
        if (!uri.path.contains('/12/') || !failed.add(uri)) return null;
        if (failed.length.isEven) throw const SocketException('gone');
        return http.Response('', 503);
      };
      await download(cell);
      expect(failed, isNotEmpty);
      expect(waits, hasLength(failed.length));
      expect((await store.list()).single.isUsable, isTrue);
    });

    test('out of reach is given up after a few attempts', () async {
      service.answer = (_) => throw const SocketException('no network');
      await expectLater(download(cell), fails(TerrainDownloadProblem.offline));
      expect(service.requests, hasLength(4));
      expect(waits, const [
        Duration(seconds: 1),
        Duration(seconds: 4),
        Duration(seconds: 10),
      ]);
    });

    test('a page of a Wi-Fi login is not taken for ground', () async {
      service.answer = (uri) => uri.path.endsWith('.webp')
          ? http.Response('<html>log in</html>', 200)
          : null;
      await expectLater(download(cell), fails(TerrainDownloadProblem.service));
    });

    test('that has moved away is not taken for sea', () async {
      service.answer = (uri) =>
          uri.path.endsWith('.webp') ? http.Response('', 404) : null;
      await expectLater(download(cell), fails(TerrainDownloadProblem.service));
    });

    test('a missing tile elsewhere is sea', () async {
      service.answer = (uri) =>
          uri.path.startsWith('/12/') ? http.Response('', 404) : null;
      await download(cell);
      expect((await store.list()).single.info!.groundTiles, plan.groundCount);
    });
  });

  test('a damaged tile fails it, and is not kept for the next time', () async {
    final whole = await http.Response.fromStream(
      await service.client.send(
        http.Request('GET', Uri.parse('https://x/0/0/0.webp')),
      ),
    );
    service.requests.clear();
    service.answer = (uri) => uri.path.startsWith('/12/')
        ? http.Response.bytes(whole.bodyBytes.sublist(0, 40), 200)
        : null;
    await expectLater(download(cell), fails(TerrainDownloadProblem.damaged));
    expect(names(), isEmpty);

    service.answer = null;
    await download(cell);
    expect((await store.list()).single.isUsable, isTrue);
  });

  group('fetched tiles that cannot be deleted', () {
    // A folder that may not be written to keeps its files.
    void hold() {
      for (final entity in folder.listSync().whereType<Directory>()) {
        Process.runSync('chmod', ['555', entity.path]);
        addTearDown(() => Process.runSync('chmod', ['755', entity.path]));
      }
    }

    test('leave a damaged tile called damaged', () async {
      // Kept from an earlier attempt, so that nothing has to be written.
      final kept = Directory(
        p.join(folder.path, 'mapterhorn_13_426_384.area.tiles.part'),
      )..createSync();
      File(p.join(kept.path, '0_0_0')).writeAsStringSync('RIFF1234WEBP');
      hold();
      service.answer = (uri) =>
          uri.path.endsWith('.webp') ? Completer<http.Response>().future : null;
      await expectLater(download(cell), fails(TerrainDownloadProblem.damaged));
    });

    test('leave a finished area finished, and told of', () async {
      var changes = 0;
      store.changes.listen((_) => changes++);
      await downloader().download(
        cell,
        cancel: DownloadCancel(),
        onProgress: (done, total) {
          if (done == total) hold();
        },
      );
      expect((await store.list()).single.isUsable, isTrue);
      expect(changes, 1);
    });
  });

  group('disk full', () {
    test('is seen before anything is fetched', () async {
      free = 20 * 1024 * 1024;
      await expectLater(download(cell), fails(TerrainDownloadProblem.diskFull));
      expect(service.requests, isEmpty);
    });
  });

  test(
    'an area being replaced stays usable until the new one is whole',
    () async {
      await download(cell);
      final before = await openAll();
      clock.advance(const Duration(hours: 1));

      service.answer = (uri) async {
        if (service.tiles.length >= plan.sources.length + 30) {
          final now = (await store.list()).single;
          expect(now.isUsable, isTrue);
          throw const FormatException('ends this attempt');
        }
        return null;
      };
      await expectLater(download(cell), throwsFormatException);
      final still = (await store.open())!;
      expect(still.setId, before.setId);
      await still.close();

      service.answer = null;
      await download(cell);
      final after = await openAll();
      expect(after.setId, isNot(before.setId));
      expect(await before.ground(const GroundTileId(0, 0, 0)), isNotNull);
    },
  );

  group('the store', () {
    test('deletes an area that is open, whose reader goes on', () async {
      await download(cell);
      final tiles = await openAll();
      final changed = store.changes.first;
      await store.delete((await store.list()).single.key);
      await changed;
      expect(names(), isEmpty);
      expect(await store.open(), isNull);
      expect(await tiles.ground(const GroundTileId(0, 0, 0)), isNotNull);
      await tiles.close();
      expect(await tiles.ground(const GroundTileId(0, 0, 0)), isNull);
    });

    test('joins neighbouring areas into one set', () async {
      await download(cell);
      final one = await openAll();
      await download(other);
      final both = await openAll();
      expect(both.setId, isNot(one.setId));
      expect(both.areas, hasLength(2));
      expect(both.credits, hasLength(3));
      expect(both.pictureBounds.west, one.pictureBounds.west);
      expect(
        both.pictureBounds.east,
        closeTo(one.pictureBounds.east + 180 / 512, 1e-9),
      );
      expect((await both.groundAvailable())[13], [
        (
          startX: 426 * 16,
          startY: 384 * 16,
          endX: 428 * 16 - 1,
          endY: 384 * 16 + 15,
        ),
      ]);
      expect((await openAll()).setId, both.setId);
    });

    test(
      'lists an older layout to download again, and never opens it',
      () async {
        await download(cell);
        final path = (await store.list()).single.path;
        sqlite3.open(path)
          ..execute('PRAGMA user_version = 0')
          ..close();
        final area = (await store.list()).single;
        expect(area.isUsable, isFalse);
        expect(area.key.cell, cell);
        expect(await store.open(), isNull);

        await download(cell);
        expect((await store.list()).single.isUsable, isTrue);
      },
    );

    /// Overwrites [length] bytes from [start] with noise, in place, as a
    /// failing memory card would.
    void spoil(String path, int start, [int? length]) {
      final file = File(path);
      final bytes = Uint8List(length ?? file.lengthSync() - start)
        ..fillRange(0, length ?? file.lengthSync() - start, 0x5a);
      file.openSync(mode: FileMode.append)
        ..setPositionSync(start)
        ..writeFromSync(bytes)
        ..closeSync();
    }

    /// Spoils the pages that hold tiles, but nothing of what tells which
    /// tiles there are.
    void spoilTiles(String path) {
      const page = 4096, tableLeaf = 0x0d, firstTables = 7;
      final bytes = File(path).readAsBytesSync();
      for (var at = firstTables * page; at < bytes.length; at += page) {
        if (bytes[at] == tableLeaf) spoil(path, at, page);
      }
    }

    /// Reads every ground tile there should be; how many are missing.
    Future<int> readAll(StoredTerrainTiles tiles) async {
      var missing = 0;
      for (final (z, ranges) in (await tiles.groundAvailable()).indexed) {
        for (final r in ranges) {
          for (var x = r.startX; x <= r.endX; x++) {
            for (var y = r.startY; y <= r.endY; y++) {
              if (await tiles.ground(GroundTileId(z, x, y)) == null) missing++;
            }
          }
        }
      }
      return missing;
    }

    test('leaves out a damaged area, and lists it as such', () async {
      await download(cell);
      await download(other);
      spoil((await store.list()).first.path, 8192);

      expect(
        {for (final a in await store.list()) a.key.cell: a.isUsable},
        {cell: false, other: true},
      );
      final tiles = await openAll();
      expect(tiles.areas, hasLength(1));
      expect(
        await tiles.ground(const GroundTileId(13, 427 * 16, 384 * 16)),
        isNotNull,
      );
      expect(
        await tiles.ground(const GroundTileId(13, 426 * 16, 384 * 16)),
        isNull,
      );

      spoil((await store.list()).last.path, 8192);
      expect(await store.open(), isNull);
    });

    test('leaves out an area damaged since it was listed', () async {
      await download(cell);
      await download(other);
      final listed = await store.list();
      spoil(listed.first.path, 0);
      final tiles = await StoredTerrainTiles.open(listed, onDamaged: (_) {});
      addTearDown(tiles!.close);
      expect(tiles.areas, hasLength(1));
      expect(tiles.setId, (await openAll()).setId);

      spoil(listed.last.path, 0);
      expect(await StoredTerrainTiles.open(listed, onDamaged: (_) {}), isNull);
    });

    test('keeps an area with a damaged tile, and lists it as such', () async {
      await download(cell);
      final path = (await store.list()).single.path;
      final tiles = await openAll();
      final whole = await readAll(tiles);
      expect(whole, 0);
      expect((await store.list()).single.info!.damaged, isFalse);
      await tiles.close();

      spoilTiles(path);
      var changes = 0;
      store.changes.listen((_) => changes++);
      final holed = await openAll();
      final told = store.changes.first;
      final missing = await readAll(holed);
      expect(missing, greaterThan(0));
      await told;

      // As after a restart: nothing but the file says so.
      final later = TerrainAreaStore(() async => folder);
      addTearDown(later.dispose);
      final area = (await later.list()).single;
      expect(area.isUsable, isTrue);
      expect(area.info!.damaged, isTrue);

      // Opened again it serves the same, and is not told of once more, which
      // would have its reader open it for ever.
      final again = await openAll();
      expect(again.setId, holed.setId);
      expect(await again.groundAvailable(), await holed.groundAvailable());
      expect(await readAll(again), missing);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(changes, 1);

      await download(cell);
      expect((await store.list()).single.info!.damaged, isFalse);
    });

    test(
      'does not blame a new area for the damage of the one before',
      () async {
        await download(cell);
        final before = await openAll();
        spoilTiles((await store.list()).single.path);
        clock.advance(const Duration(hours: 1));
        await download(cell);
        expect(await readAll(before), greaterThan(0));
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect((await store.list()).single.info!.damaged, isFalse);
      },
    );

    test('lists an area with a gap in what it says of itself', () async {
      await download(cell);
      await download(other);
      for (final (area, change) in [
        (0, "UPDATE meta SET value = NULL WHERE key = 'created'"),
        (1, "UPDATE meta SET value = '[{\"text\":1}]' WHERE key = 'credits'"),
      ]) {
        sqlite3.open((await store.list())[area].path)
          ..execute(change)
          ..close();
      }
      expect([for (final a in await store.list()) a.isUsable], [false, false]);
    });

    test('takes no other file for an area', () async {
      for (final name in [
        'notes.txt',
        'mapterhorn_13_426_384.area.part',
        'mapterhorn_13_1_1.area',
      ]) {
        File(p.join(folder.path, name)).writeAsStringSync('nothing');
      }
      final areas = await store.list();
      expect(areas.single.key.cell, const GroundTileId(9, 1, 1));
      expect(areas.single.isUsable, isFalse);
    });

    test('does not publish a file that lacks a tile', () async {
      await download(cell);
      final key = (await store.list()).single.key;
      final whole = File((await store.list()).single.path);
      final draft = await store.beginDraft(key);
      whole.copySync(draft.areaPath);
      sqlite3.open(draft.areaPath)
        ..execute('DELETE FROM ground WHERE z = 13 AND x = ${426 * 16}')
        ..close();
      expect(await draft.publish(DownloadCancel()), isFalse);
      await draft.end();
      expect(names(), [key.fileName]);
    });
  });

  group('the sweep', () {
    const key = TerrainAreaKey(
      sourceId: 'mapterhorn',
      fullLevel: 13,
      cell: cell,
    );
    Directory tilesOf(String cell, {required Duration age}) {
      final dir = Directory(
        p.join(folder.path, 'mapterhorn_13_$cell.area.tiles.part'),
      )..createSync();
      File(p.join(dir.path, '0_0_0')).writeAsStringSync('x');
      Process.runSync('touch', [
        '-d',
        clock.now().subtract(age).toIso8601String(),
        dir.path,
      ]);
      return dir;
    }

    test('keeps only the latest unfinished tiles', () async {
      final latest = tilesOf('1_1', age: const Duration(days: 1));
      tilesOf('2_2', age: const Duration(days: 2));
      File(p.join(folder.path, 'mapterhorn_13_1_1.area.part')).createSync();
      await store.sweep();
      expect(names(), [p.basename(latest.path)]);
    });

    test('drops them after a week', () async {
      tilesOf('1_1', age: const Duration(days: 8));
      await store.sweep();
      expect(names(), isEmpty);
    });

    test('leaves areas, and one being made, alone', () async {
      File(p.join(folder.path, key.fileName)).createSync();
      final draft = await store.beginDraft(key);
      File(draft.areaPath).createSync();
      await store.sweep();
      expect(names(), [
        key.fileName,
        '${key.fileName}.part',
        '${key.fileName}.tiles.part',
      ]);
      await draft.end();
    });
  });
}
