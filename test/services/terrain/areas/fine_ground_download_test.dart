import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/fake_ground_service.dart';
import '../../../support/invented_terrain_area.dart';

/// Finer ground of a small rectangle, from a stand-in for the service.
void main() {
  const cell = GroundTileId(9, 426, 384);
  const units = 1 << 4;
  const part = FineGroundPart(
    cell: cell,
    startX: 426 * units + 3,
    startY: 384 * units + 5,
    endX: 426 * units + 4,
    endY: 384 * units + 6,
  );
  final plan = TerrainAreaPlan.fine(part);
  const fileName = 'mapterhorn_15_426_384_3-5-4-6.area';
  const standard = 'mapterhorn_13_426_384.area';

  late Directory folder;
  late FakeGroundService service;
  late TerrainAreaStore store;
  int? free;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('fine_ground_');
    service = FakeGroundService();
    store = TerrainAreaStore(() async => folder);
    free = null;
    writeInventedArea(folder, cell);
  });
  tearDown(() {
    store.dispose();
    folder.deleteSync(recursive: true);
  });

  Future<bool> download({
    DownloadCancel? cancel,
    void Function(int done, int total)? onProgress,
  }) =>
      TerrainAreaDownloader(
        store: store,
        http: TerrainHttp(service.client, wait: (_) async {}),
        freeBytes: () async => free,
      ).download(
        cell,
        part: part,
        cancel: cancel ?? DownloadCancel(),
        onProgress: onProgress,
      );

  Matcher fails(TerrainDownloadProblem problem) => throwsA(
    isA<TerrainDownloadException>().having(
      (e) => e.problem,
      'problem',
      problem,
    ),
  );

  List<String> names() =>
      [for (final e in folder.listSync()) p.basename(e.path)]..sort();

  int zoomOf(Uri uri) => int.parse(uri.pathSegments.first);

  /// The cell's own ground is there, whole and the only one drawn.
  Future<void> expectStandardAlone() async {
    final tiles = (await store.open())!;
    addTearDown(tiles.close);
    expect(tiles.areas, hasLength(1));
    expect(await tiles.ground(cell), isNotNull);
    expect(await tiles.groundAvailable(), hasLength(10));
  }

  test('complete, it is drawn together with the ground of its cell', () async {
    final before = (await store.open())!;
    addTearDown(before.close);
    expect(await download(), isTrue);

    expect(names(), [standard, fileName]);
    expect(service.tiles.toSet(), hasLength(plan.sources.length));
    expect(service.tiles, hasLength(plan.sources.length));
    expect(service.tiles.map(zoomOf).toSet(), {13, 14});

    final area = (await store.list()).firstWhere((a) => a.key.part != null);
    expect(area.key.part, part);
    expect(area.info!.groundTiles, 4 * (4 + 16));
    expect(area.isKnownEmpty, isFalse);

    final tiles = (await store.open())!;
    addTearDown(tiles.close);
    expect(tiles.setId, isNot(before.setId));
    // Finer ground makes no area of its own.
    expect(tiles.areas, before.areas);
    expect(tiles.picturesToZoom, 14);
    expect(await tiles.ground(cell), isNotNull);
    const inside = GroundTileId(
      15,
      (426 * units + 3) * 4,
      (384 * units + 5) * 4,
    );
    expect(await tiles.ground(inside), isNotNull);
    expect(await tiles.ground(GroundTileId(15, inside.x - 1, inside.y)), null);
    final levels = await tiles.groundAvailable();
    expect(levels, hasLength(16));
    expect(levels[15], [
      (
        startX: inside.x,
        startY: inside.y,
        endX: inside.x + 7,
        endY: inside.y + 7,
      ),
    ]);
  });

  test('cancelled, it leaves the cell as it was and is gone on with', () async {
    final cancel = DownloadCancel();
    await expectLater(
      download(
        cancel: cancel,
        onProgress: (done, _) {
          if (done == 12) cancel.cancel();
        },
      ),
      fails(TerrainDownloadProblem.cancelled),
    );
    expect(names(), [standard, '$fileName.tiles.part']);
    await expectStandardAlone();
    final kept = Directory(
      p.join(folder.path, '$fileName.tiles.part'),
    ).listSync().length;
    expect(kept, greaterThan(5));

    service.requests.clear();
    expect(await download(), isTrue);
    expect(service.tiles, hasLength(plan.sources.length - kept));
    expect(names(), [standard, fileName]);
  });

  test('where there is none, that is found out once, and cheaply', () async {
    service.answer = (uri) =>
        uri.path.endsWith('.webp') ? http.Response('no such tile', 404) : null;
    expect(await download(), isFalse);
    final coarse = plan.sources.where((s) => s.z == 13).length;
    // Nothing is asked for below a tile that is not there.
    expect(service.tiles, hasLength(coarse));
    expect(service.tiles.map(zoomOf).toSet(), {13});

    final area = (await store.list()).firstWhere((a) => a.key.part != null);
    expect(area.isKnownEmpty, isTrue);
    await expectStandardAlone();
  });

  test(
    'ground that ends inside the rectangle is taken as far as it goes',
    () async {
      final columns = {
        for (final s in plan.sources)
          if (s.z == 13) s.x,
      }.toList()..sort();
      service.answer = (uri) {
        if (!uri.path.endsWith('.webp')) return null;
        final [z, x, ...] = uri.pathSegments;
        final coarse = int.parse(x) >> (int.parse(z) - 13);
        return coarse == columns.last ? http.Response('', 404) : null;
      };
      expect(await download(), isTrue);
      final info = (await store.list())
          .firstWhere((a) => a.key.part != null)
          .info!;
      expect(info.groundTiles, inExclusiveRange(0, 4 * (4 + 16)));
    },
  );

  test('without room it does not begin', () async {
    free = TerrainAreaSizes.ofPart(part).neededBytes - 1;
    await expectLater(download(), fails(TerrainDownloadProblem.diskFull));
    expect(service.requests, isEmpty);
    expect(names(), [standard]);
  });

  test('a disk that fills up on the way is told, and the cell stays', () async {
    // A real "no space left": the next tile is written through this link.
    final tiles = Directory(p.join(folder.path, '$fileName.tiles.part'))
      ..createSync();
    final late = plan.sources[plan.sources.length ~/ 2];
    final link = Link(p.join(tiles.path, '${late.z}_${late.x}_${late.y}.part'))
      ..createSync('/dev/full');
    await expectLater(download(), fails(TerrainDownloadProblem.diskFull));
    expect(names(), [standard, '$fileName.tiles.part']);
    await expectStandardAlone();

    link.deleteSync();
    service.requests.clear();
    expect(await download(), isTrue);
    expect(service.tiles.length, lessThan(plan.sources.length));
  }, skip: File('/dev/full').existsSync() ? false : 'needs /dev/full');

  test('it goes with its cell, and not the other way round', () async {
    await download();
    final all = await store.list();
    final fine = all.firstWhere((a) => a.key.part != null).key;
    final own = all.firstWhere((a) => a.key.part == null).key;

    await store.delete(fine);
    expect(names(), [standard]);
    await expectStandardAlone();

    await download();
    await store.delete(own);
    expect(names(), isEmpty);
    expect(await store.open(), isNull);
  });

  test('without its cell it is kept but not drawn', () async {
    await download();
    File(p.join(folder.path, standard)).deleteSync();
    expect(await store.open(), isNull);
    writeInventedArea(folder, cell);
    final tiles = (await store.open())!;
    addTearDown(tiles.close);
    expect(tiles.picturesToZoom, 14);
  });

  test('its name says which part it is, or is not taken for one', () {
    final key = TerrainAreaKey.ofPart(part, sourceId: 'mapterhorn');
    expect(key.fileName, fileName);
    expect(TerrainAreaKey.ofFileName(fileName)!.part, part);
    for (final wrong in [
      'mapterhorn_15_426_384_3-5-16-6.area',
      'mapterhorn_15_426_384_5-5-4-6.area',
      'mapterhorn_15_426_384_3-5-4.area',
    ]) {
      expect(TerrainAreaKey.ofFileName(wrong), isNull, reason: wrong);
    }
  });
}
