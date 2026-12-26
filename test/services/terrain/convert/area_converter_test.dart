import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/convert/area_conversion.dart';
import 'package:speleoloc/services/terrain/convert/area_converter.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import 'flat_tile.dart';
import 'quantized_mesh_reader.dart';

void main() {
  const cell = GroundTileId(9, 426, 384);
  final plan = TerrainAreaPlan(cell, fullLevel: 11);

  test('yields every tile once and counts up to the end', () async {
    var loading = 0, mostLoading = 0;
    final progress = <int>[];
    final tiles = await const AreaConverter()
        .convert(
          plan,
          (id) async {
            loading++;
            if (loading > mostLoading) mostLoading = loading;
            await Future<void>.delayed(const Duration(milliseconds: 1));
            loading--;
            return flatTile;
          },
          onProgress: (done, total) {
            expect(total, AreaConversion.stepCount(plan));
            progress.add(done);
          },
        )
        .toList();

    final ground = tiles.whereType<ConvertedGround>().map((t) => t.id);
    final pictures = tiles.whereType<ConvertedPicture>().map((t) => t.id);
    expect(ground, hasLength(plan.groundCount));
    expect(ground.toSet(), hasLength(plan.groundCount));
    expect(pictures.toSet(), plan.sources.where(plan.hasPicture).toSet());
    expect(progress, [
      for (var i = 1; i <= AreaConversion.stepCount(plan); i++) i,
    ]);
    expect(mostLoading, 4);
  });

  test('a missing coarse tile is sea', () async {
    final tiles = await const AreaConverter()
        .convert(plan, (_) async => null)
        .toList();
    expect(tiles.whereType<ConvertedGround>(), hasLength(plan.groundCount));
    expect(tiles.whereType<ConvertedPicture>(), isNotEmpty);
    for (final tile in tiles.whereType<ConvertedGround>()) {
      expect(QuantizedMeshReader(tile).heights.values.toSet(), {0.0});
    }
  });

  test('a missing fine tile leaves out the ground made from it', () async {
    final fine = TerrainAreaPlan(cell, fullLevel: 14);
    final gone = fine.sources.firstWhere(
      (s) => s.z == 13 && fine.hasPicture(s),
    );
    final tiles = await const AreaConverter()
        .convert(fine, (id) async => id == gone ? null : flatTile)
        .toList();
    int ground(int z) =>
        tiles.whereType<ConvertedGround>().where((t) => t.id.z == z).length;
    expect(ground(13), 256);
    expect(ground(14), allOf(greaterThan(900), lessThan(1024)));
    expect(
      tiles.whereType<ConvertedPicture>().map((t) => t.id),
      isNot(contains(gone)),
    );
  });

  test('a slow listener holds the loads back', () async {
    var loads = 0;
    var tiles = 0;
    final first = Completer<void>(), goOn = Completer<void>();
    final ended = Completer<void>();
    late final StreamSubscription<ConvertedTile> subscription;
    subscription = const AreaConverter()
        .convert(plan, (_) async {
          loads++;
          return flatTile;
        })
        .listen((_) {
          tiles++;
          if (tiles == 1) {
            subscription.pause(goOn.future);
            first.complete();
          }
        }, onDone: ended.complete);
    await first.future;
    await Future<void>.delayed(const Duration(seconds: 1));
    // Four on their way, four at the worker, and those before the first tile.
    expect(loads, lessThan(14));
    expect(plan.sources.length, greaterThan(40));
    expect(tiles, 1);

    goOn.complete();
    await ended.future;
    expect(loads, plan.sources.length);
    expect(
      tiles,
      plan.groundCount + plan.sources.where(plan.hasPicture).length,
    );
  });

  test('heights are let go of as soon as no ground tile needs them', () {
    const units = 1 << 4;
    // All of a cell: 18 source tiles a row, some 27 rows, at zoom 14.
    final fine = TerrainAreaPlan.fine(
      const FineGroundPart(
        cell: cell,
        startX: 426 * units,
        startY: 384 * units,
        endX: 426 * units + 15,
        endY: 384 * units + 15,
      ),
    );
    final conversion = AreaConversion(fine);
    var most = 0;
    for (final id in fine.sources) {
      for (final _ in conversion.add(id, flatTile)) {
        if (conversion.heldTiles > most) most = conversion.heldTiles;
      }
    }
    expect(fine.sources.length, greaterThan(400));
    expect(most, lessThan(90));
    expect(conversion.heldTiles, 0);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a failed load ends the stream with its error', () async {
    var loads = 0;
    final seen = <Object>[];
    final ended = Completer<void>();
    const AreaConverter()
        .convert(plan, (id) async {
          if (++loads == 6) throw TimeoutException('no network');
          return flatTile;
        })
        .listen((_) {}, onError: seen.add, onDone: ended.complete);
    await ended.future;
    expect(seen.single, isA<TimeoutException>());
    final before = loads;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(loads, before);
  });

  test('a damaged tile ends the stream with an error', () async {
    final result = const AreaConverter()
        .convert(plan, (_) async => Uint8List.fromList([1, 2, 3]))
        .drain<void>();
    // The worker's own error, which reaches this isolate as text.
    await expectLater(
      result,
      throwsA(
        isA<RemoteError>().having(
          (e) => '$e',
          'text',
          contains('FormatException'),
        ),
      ),
    );
  });

  test('cancelling stops the loads and the tiles', () async {
    var loads = 0, tiles = 0;
    final first = Completer<void>(), held = Completer<void>();
    final subscription = const AreaConverter()
        .convert(plan, (_) async {
          if (++loads > 8) await held.future;
          return flatTile;
        })
        .listen((_) {
          tiles++;
          if (!first.isCompleted) first.complete();
        });
    await first.future;
    await subscription.cancel();
    final loadsThen = loads, tilesThen = tiles;
    held.complete();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(loads, loadsThen);
    expect(tiles, tilesThen);
  });

  test('cancelling at once, before the worker is up, is safe', () async {
    var loads = 0;
    final subscription = const AreaConverter()
        .convert(plan, (_) async {
          loads++;
          return flatTile;
        })
        .listen((_) {});
    await subscription.cancel();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(loads, 0);
  });
}
