import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/ground_offer.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/fake_server_ground_downloader.dart';
import '../../../support/invented_terrain_area.dart';

/// Which hosts are asked for their ground before the caver has agreed to
/// anything, and how much each may send.
void main() {
  const cell = GroundTileId(9, 426, 384);
  final own = inventedServerGround();
  final elsewhere = inventedServerGround(
    id: 'g-2',
    address: 'https://tiles.example/g/',
    isOnServer: false,
  );

  Future<List<GroundOffer>> find(
    ServerGroundDownloader downloader,
    List<ServerGround> grounds, {
    List<TerrainArea> held = const [],
    bool mayCost = false,
  }) => GroundOffer.find(
    OfferedGrounds(grounds),
    {cell},
    downloader: downloader,
    held: held,
    cancel: DownloadCancel(),
    mayCost: mayCost,
  );

  test('another host is offered unasked, after what is known', () async {
    final downloader = FakeServerGroundDownloader();
    final offers = await find(downloader, [elsewhere, own]);
    expect(downloader.asked, ['club.example.org']);
    expect([for (final o in offers) o.isChecked], [true, false]);
    expect(offers.last.cells, {cell});
    expect(offers.last.ground.siteName, 'tiles.example');
  });

  test('the lists of all share what may come unasked', () async {
    final downloader = FakeServerGroundDownloader();
    await find(downloader, [own], mayCost: true);
    await find(downloader, [
      own,
      inventedServerGround(id: 'g-3'),
      elsewhere,
    ], mayCost: true);
    final [alone, first, second] = downloader.allowed;
    expect(alone, lessThanOrEqualTo(64 * 1024));
    expect(first + second, lessThanOrEqualTo(alone));
  });

  test('only other versions of the same ground are replaced, told before the '
      'yes too', () async {
    TerrainArea copyOf(ServerGround ground) => TerrainArea(
      key: TerrainAreaKey(sourceId: ground.sourceId, fullLevel: 13, cell: cell),
      path: '',
      sizeBytes: 1,
      info: TerrainAreaInfo(
        created: DateTime.utc(2026),
        credits: const [],
        groundTiles: 1,
        pictureTiles: 1,
        origin: ground.origin,
      ),
    );
    final older = [
      copyOf(inventedServerGround(version: 'v-0')),
      copyOf(inventedServerGround(id: 'g-2', version: 'v-0')),
    ];
    final offers = await find(
      FakeServerGroundDownloader(),
      [own, elsewhere],
      held: [
        copyOf(own),
        ...older,
        // The server had it once, and says nothing of what became of it.
        copyOf(inventedServerGround(id: 'g-0')),
      ],
    );
    expect(
      [for (final offer in offers) offer.replaced],
      [
        for (final area in older) {area.key},
      ],
    );
  });

  test('ground whose list is too long for that waits for the yes', () async {
    final offer = (await find(_TooLong(), [own])).single;
    expect(offer.isChecked, isFalse);
  });
}

class _TooLong extends FakeServerGroundDownloader {
  @override
  Future<Set<GroundTileId>> covered(
    ServerGround ground,
    Set<GroundTileId> cells,
    DownloadCancel cancel, {
    int mostBytes = 0,
  }) => throw const TerrainDownloadException(TerrainDownloadProblem.faulty);
}
