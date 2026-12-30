import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_network_gate.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import '../../../support/fake_server_ground_downloader.dart';
import '../../../support/fake_terrain_downloader.dart';
import '../../../support/invented_terrain_area.dart';

class _Network implements NetworkKindProbe {
  NetworkKind kind = NetworkKind.wifi;

  @override
  Future<NetworkKind> current() async => kind;
}

void main() {
  const a = GroundTileId(9, 1, 100);
  const b = GroundTileId(9, 2, 100);
  const c = GroundTileId(9, 3, 100);

  late FakeTerrainDownloader downloader;
  late FakeServerGroundDownloader server;
  late _Network network;
  late bool onlyOverWifi;
  late List<bool> screen;
  late TerrainAreaDownloads downloads;

  setUp(() {
    downloader = FakeTerrainDownloader();
    server = FakeServerGroundDownloader();
    network = _Network();
    onlyOverWifi = true;
    screen = [];
    downloads = TerrainAreaDownloads(
      downloader: downloader,
      serverDownloader: server,
      network: TerrainNetworkGate(
        probe: network,
        onlyOverWifi: () async => onlyOverWifi,
      ),
      keepScreenOn: (on) async => screen.add(on),
    );
  });

  List<TerrainDownloadState> states() => [
    for (final item in downloads.items) item.state,
  ];

  test('fetches one after another, with the screen kept on', () async {
    downloads.start([a, b], mayCost: false);
    await pumpEventQueue();
    expect(downloader.begun, [a]);
    expect(screen, [true]);
    expect(states(), [
      TerrainDownloadState.running,
      TerrainDownloadState.waiting,
    ]);

    downloader.progress(1, 2);
    expect(downloads.items.first.progress, 0.5);
    expect(downloads.progress, 0.25);

    downloader.finish();
    await pumpEventQueue();
    expect(downloader.begun, [a, b]);
    expect(downloads.progress, 0.5);
    downloader.finish();
    await pumpEventQueue();
    expect(downloads.isRunning, isFalse);
    expect(downloads.progress, 1);
    expect(screen, [true, false]);

    downloads.clear();
    expect(downloads.items, isEmpty);
  });

  test('areas asked for meanwhile join the end, once', () async {
    downloads.start([a], mayCost: false);
    await pumpEventQueue();
    downloads.start([a, b], mayCost: false);
    expect([for (final i in downloads.items) i.cell], [a, b]);
  });

  test('cancelling one goes on with the next', () async {
    downloads.start([a, b, c], mayCost: false);
    await pumpEventQueue();
    downloads
      ..cancel(downloads.items[1])
      ..cancel(downloads.items[0]);
    await pumpEventQueue();
    expect(downloader.begun, [a, c]);
    expect(states(), [TerrainDownloadState.running]);
  });

  test('a square is cancelled wherever it is in the list', () async {
    downloads.start([a, b, c], mayCost: false);
    await pumpEventQueue();
    downloader.finish();
    await pumpEventQueue();
    downloads
      ..cancelCell(a)
      ..cancelCell(b)
      ..cancelCell(const GroundTileId(9, 7, 7));
    await pumpEventQueue();
    expect(downloader.begun, [a, b, c]);
    expect([for (final item in downloads.items) item.cell], [a, c]);
  });

  test('finer ground comes after its square, and is cancelled alone or with '
      'it', () async {
    const units = 1 << 4;
    FineGroundPart part(GroundTileId cell, int column) => FineGroundPart(
      cell: cell,
      startX: cell.x * units + column,
      startY: cell.y * units,
      endX: cell.x * units + column,
      endY: cell.y * units,
    );
    final one = part(a, 1), two = part(a, 2), other = part(b, 1);
    downloads.start([a], parts: [one, two, other], mayCost: false);
    await pumpEventQueue();
    downloader.finish();
    await pumpEventQueue();
    expect(downloader.parts, [null, one]);
    downloader.finish(found: false);
    await pumpEventQueue();
    expect(downloads.items[1].foundNothing, isTrue);
    expect(downloads.of(a)!.foundNothing, isFalse);

    downloads.cancelPart(two);
    await pumpEventQueue();
    expect(downloader.parts, [null, one, two, other]);
    downloads
      ..start([], parts: [two], mayCost: false)
      ..cancelCell(b);
    await pumpEventQueue();
    expect(downloader.parts.last, two);
    downloads.cancelCell(a);
    await pumpEventQueue();
    expect(downloads.isRunning, isFalse);
    expect(downloads.items.where((item) => item.isPending), isEmpty);
  });

  group('finer ground asked for together with its square', () {
    const part = FineGroundPart(
      cell: a,
      startX: 1 << 4,
      startY: 100 << 4,
      endX: 1 << 4,
      endY: 100 << 4,
    );
    const elsewhere = FineGroundPart(
      cell: b,
      startX: 2 << 4,
      startY: 100 << 4,
      endX: 2 << 4,
      endY: 100 << 4,
    );

    test('fails with it, and both can be asked for again', () async {
      downloads.start([a], parts: [part, elsewhere], mayCost: false);
      await pumpEventQueue();
      downloader.fail(TerrainDownloadProblem.damaged);
      await pumpEventQueue();
      // The other part has its square on the phone.
      expect(downloader.parts, [null, elsewhere]);
      expect(states(), [
        TerrainDownloadState.failed,
        TerrainDownloadState.failed,
        TerrainDownloadState.running,
      ]);
      expect(downloads.items[1].problem, TerrainDownloadProblem.damaged);
      downloads.start([a], parts: [part], mayCost: false);
      downloader.finish();
      await pumpEventQueue();
      downloader.finish();
      await pumpEventQueue();
      expect(downloader.parts, [null, elsewhere, null, part]);
    });

    test('goes with it when it is cancelled', () async {
      downloads.start([a], parts: [part, elsewhere], mayCost: false);
      await pumpEventQueue();
      downloads.cancel(downloads.of(a)!);
      await pumpEventQueue();
      expect(downloader.parts, [null, elsewhere]);
      expect([for (final item in downloads.items) item.part], [elsewhere]);
    });

    test('is cancelled alone too', () async {
      downloads.start([a], parts: [part], mayCost: false);
      await pumpEventQueue();
      downloads.cancel(downloads.items[1]);
      downloader.finish();
      await pumpEventQueue();
      expect(states(), [TerrainDownloadState.done]);
    });
  });

  test('cancelling all stops', () async {
    downloads.start([a, b], mayCost: false);
    await pumpEventQueue();
    downloads.cancelAll();
    await pumpEventQueue();
    expect(downloads.items, isEmpty);
    expect(downloads.isRunning, isFalse);
    expect(downloader.begun, [a]);
    expect(screen, [true, false]);
  });

  test('what the next area would meet too stops them all', () async {
    downloads.start([a, b], mayCost: false);
    await pumpEventQueue();
    downloader.fail(TerrainDownloadProblem.busy);
    await pumpEventQueue();
    expect(downloader.begun, [a]);
    expect(
      [for (final i in downloads.items) i.problem],
      [TerrainDownloadProblem.busy, TerrainDownloadProblem.busy],
    );

    downloads.start([a, b], mayCost: false);
    await pumpEventQueue();
    expect(downloader.begun, [a, a]);
  });

  test('a damaged area does not stop the others', () async {
    downloads.start([a, b], mayCost: false);
    await pumpEventQueue();
    downloader.fail(TerrainDownloadProblem.damaged);
    await pumpEventQueue();
    expect(downloader.begun, [a, b]);
    expect(states(), [
      TerrainDownloadState.failed,
      TerrainDownloadState.running,
    ]);
  });

  group('the network', () {
    test('leaving the Wi-Fi stops before the next area', () async {
      downloads.start([a, b], mayCost: false);
      await pumpEventQueue();
      network.kind = NetworkKind.mobile;
      downloader.finish();
      await pumpEventQueue();
      expect(downloader.begun, [a]);
      expect(downloads.items.last.problem, TerrainDownloadProblem.needsWifi);
    });

    test('leaving the Wi-Fi stops the area under way', () async {
      downloads.start([a, b], mayCost: false);
      await pumpEventQueue();
      await downloader.fetch();
      // Between two networks there is none for a moment.
      network.kind = NetworkKind.none;
      await downloader.fetch();
      await pumpEventQueue();
      expect(states().first, TerrainDownloadState.running);

      network.kind = NetworkKind.mobile;
      await downloader.fetch();
      await pumpEventQueue();
      expect(downloader.begun, [a]);
      expect(
        [for (final i in downloads.items) i.problem],
        [TerrainDownloadProblem.needsWifi, TerrainDownloadProblem.needsWifi],
      );
    });

    test('that may cost is used on, once agreed to', () async {
      downloads.start([a], mayCost: true);
      await pumpEventQueue();
      network.kind = NetworkKind.mobile;
      await downloader.fetch();
      await pumpEventQueue();
      expect(states(), [TerrainDownloadState.running]);
    });

    test('that may cost is used once agreed to', () async {
      network.kind = NetworkKind.mobile;
      downloads.start([a], mayCost: true);
      await pumpEventQueue();
      expect(downloader.begun, [a]);
    });

    test('is asked about as the setting says', () async {
      final gate = TerrainNetworkGate(
        probe: network,
        onlyOverWifi: () async => onlyOverWifi,
      );
      Future<TerrainNetwork> on(NetworkKind kind) {
        network.kind = kind;
        return gate.current();
      }

      expect(await on(NetworkKind.wifi), TerrainNetwork.open);
      expect(await on(NetworkKind.mobile), TerrainNetwork.ask);
      expect(await on(NetworkKind.unknown), TerrainNetwork.ask);
      expect(await on(NetworkKind.none), TerrainNetwork.none);
      onlyOverWifi = false;
      expect(await on(NetworkKind.mobile), TerrainNetwork.open);
      expect(await on(NetworkKind.none), TerrainNetwork.none);
    });
  });

  test('going away cancels what is under way', () async {
    downloads.start([a, b], mayCost: false);
    await pumpEventQueue();
    downloads.dispose();
    await pumpEventQueue();
    expect(downloader.begun, [a]);
    expect(screen, [true, false]);
  });

  group('ground of an installation', () {
    final ground = inventedServerGround();
    TerrainAreaKey keyOf(GroundTileId cell, String source) =>
        TerrainAreaKey(sourceId: source, fullLevel: 13, cell: cell);

    test('comes from there, and takes the place of its older copy', () async {
      final old = keyOf(a, 'sxold'), elsewhere = keyOf(b, 'sxold');
      downloads.start(
        [a],
        ground: ground,
        replaced: {old, elsewhere},
        mayCost: false,
      );
      await pumpEventQueue();
      expect(downloader.begun, isEmpty);
      final begun = server.begun.single;
      expect(begun.ground, same(ground));
      expect(begun.cell, a);
      expect(begun.replaced, {old});
      server.finish();
      await pumpEventQueue();
      expect(states(), [TerrainDownloadState.done]);
      expect(downloads.items.single.foundNothing, isFalse);
    });

    test('stops when the phone leaves the Wi-Fi', () async {
      downloads.start([a], ground: ground, mayCost: false);
      await pumpEventQueue();
      network.kind = NetworkKind.mobile;
      await server.fetch();
      await pumpEventQueue();
      expect(downloads.items.single.problem, TerrainDownloadProblem.needsWifi);
    });

    test('is a download of its own beside that of the open service', () async {
      downloads
        ..start([a], mayCost: false)
        ..start([a], ground: ground, mayCost: false);
      await pumpEventQueue();
      expect(downloads.items, hasLength(2));
      expect(downloads.of(a), same(downloads.items.first));
      // Deleting the server's copy ends only the download of that.
      downloads.cancelCell(a, sourceId: ground.sourceId);
      expect(downloads.items.single.ground, isNull);
      expect(downloads.of(a)!.isPending, isTrue);
      downloads.cancelCell(a);
      expect(downloads.items, isEmpty);
    });

    test('that is refused does not end that of the open service', () async {
      downloads
        ..start([a, b], ground: ground, mayCost: false)
        ..start([c], mayCost: false);
      await pumpEventQueue();
      server.fail(TerrainDownloadProblem.busy);
      await pumpEventQueue();
      expect(states(), [
        TerrainDownloadState.failed,
        TerrainDownloadState.failed,
        TerrainDownloadState.running,
      ]);
      expect(server.begun, hasLength(1));
      downloader.fail(TerrainDownloadProblem.offline);
      await pumpEventQueue();
      expect(downloads.isRunning, isFalse);
    });
  });
}
