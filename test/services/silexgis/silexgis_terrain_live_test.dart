@Tags(['live'])
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_registry.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_session.dart';
import 'package:speleoloc/services/silexgis/silexgis_terrain_grounds.dart';
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/ground_offer.dart';
import 'package:speleoloc/services/terrain/areas/offered_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import 'live_server.dart';

/// Ground of an installation's own on the phone, against a real installation.
///
/// Off by default, like every live test, and asked for by a second variable
/// as well: the development server has no ground, nothing to make any with,
/// and no web server to hand its files out. To run it:
///
/// 1. From a SilexGIS checkout: `node deploy/speleoloc-dev.mjs up`, with
///    `SILEXGIS__Terrain__BakeEnabled=true` and `SILEXGIS__Terrain__BuildRoot`,
///    `…__PublishRoot` and `…__SpoolRoot` naming `builds`, `published` and
///    `spool` in one folder.
/// 2. The container of `deploy/terrain-worker` with that folder mounted under
///    the same path, and `SILEXGIS_TERRAIN_ROOT` naming it.
/// 3. nginx with `client/nginx.conf`, the API behind it, and the `published`
///    folder where its `/terrain/builds/` looks.
/// 4. `SPELEO_LOC_SILEXGIS_LIVE=1 SPELEO_LOC_SILEXGIS_GROUND=1
///    SPELEO_LOC_SILEXGIS_URL=<that nginx> flutter test
///    test/services/silexgis/silexgis_terrain_live_test.dart`
///
/// The administrator makes ground out of invented heights, which takes half a
/// minute, and at the end takes it away again. The heights follow a formula,
/// so what arrives on the phone is held against that and not against the
/// server's own tiles.
void main() {
  final env = Platform.environment;
  final skip =
      liveSkipReason(env) ??
      (env['SPELEO_LOC_SILEXGIS_GROUND'] == '1'
          ? null
          : 'set SPELEO_LOC_SILEXGIS_GROUND=1 for a server that can make '
                'ground and hands its tiles out');
  if (skip != null) {
    // Registered as skipped rather than left out, so a run reports it.
    test('SilexGIS terrain live test', () {}, skip: skip);
    return;
  }

  final baseUri = liveBaseUri(env);
  const profileUuid = 'ground-live';
  const attribution = 'Invented hills of the live test';
  const licence = 'Free for any use';

  // A square with ground, and one far away from it.
  const cell = GroundTileId(9, 584, 385);
  const elsewhere = GroundTileId(9, 600, 385);

  late SilexgisAuthService admin;
  late http.Client client;
  late SilexgisTerrainGrounds grounds;
  late Directory folder;
  late TerrainAreaStore store;
  late ServerGroundDownloader downloader;
  late String buildId;
  late ServerGround ground;

  Future<Map<String, String>> asAdmin() async => {
    'Authorization': 'Bearer ${await admin.accessToken()}',
    'Content-Type': 'application/json',
  };

  Uri terrain(String path) => baseUri.replace(path: '/api/v1/terrain/$path');

  /// The administrator's part, which a person does in the browser.
  Future<String> makeGround() async {
    final upload = http.MultipartRequest('POST', terrain('rasters'))
      ..headers['Authorization'] = 'Bearer ${await admin.accessToken()}'
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          _heightFile(south: 45, west: 25),
          filename: 'N45E025.hgt',
        ),
      );
    final uploaded = await http.Response.fromStream(await client.send(upload));
    expect(uploaded.statusCode, 201, reason: uploaded.body);

    const width = 360 / 1024;
    final submitted = await client.post(
      terrain('builds'),
      headers: await asAdmin(),
      body: jsonEncode({
        'west': cell.x * width - 180,
        'south': cell.y * width - 90,
        'east': (cell.x + 1) * width - 180,
        'north': (cell.y + 1) * width - 90,
        'maxDepth': 13,
        'fetchCoverage': false,
        'sources': [
          {
            'kind': 'uploaded',
            'reference': (jsonDecode(uploaded.body) as Map)['reference'],
            'attribution': attribution,
            'licence': licence,
          },
        ],
      }),
    );
    expect(submitted.statusCode, 201, reason: submitted.body);
    final id = (jsonDecode(submitted.body) as Map)['id'] as String;

    while (true) {
      await Future<void>.delayed(const Duration(seconds: 2));
      final answer = await client.get(
        terrain('builds/$id'),
        headers: await asAdmin(),
      );
      final build = (jsonDecode(answer.body) as Map)['build'] as Map;
      if (build['status'] == 'succeeded') return id;
      expect(
        build['status'],
        isIn(<String>['queued', 'running']),
        reason: '${build['errorCode']}: ${build['message']}',
      );
    }
  }

  Future<void> takeAway(String id) async {
    // Refused while it is the ground the installation draws, and nothing else
    // answers if it is not.
    await client.delete(terrain('builds/$id/active'), headers: await asAdmin());
    final answer = await client.delete(
      terrain('builds/$id'),
      headers: await asAdmin(),
    );
    expect(answer.statusCode, lessThan(300), reason: answer.body);
  }

  setUpAll(() async {
    client = http.Client();
    admin = SilexgisAuthService(
      baseUri: baseUri,
      profileUuid: 'admin',
      store: InMemoryRefreshTokenStore(),
    );
    await admin.signIn(email: 'admin@dev.local', password: 'dev-admin-pass-1');
    buildId = await makeGround();

    // The phone's part, by an account that made nothing.
    final profile = SilexgisProfile(
      profileUuid: profileUuid,
      displayName: 'Development server',
      baseUrl: baseUri.toString(),
      accountEmail: 'member@dev.local',
    );
    final signIns = SilexgisAuthRegistry(store: InMemoryRefreshTokenStore());
    await signIns
        .forProfile(profile)
        .signIn(email: 'member@dev.local', password: 'dev-member-pass-1');
    grounds = SilexgisTerrainGrounds(
      profiles: () async => [profile],
      sessionBuilder: (profile) => SilexgisSession.signedIn(profile, signIns),
    );
    folder = await Directory.systemTemp.createTemp('silexgis_ground_live_');
    store = TerrainAreaStore(() async => folder);
    downloader = ServerGroundDownloader(
      store: store,
      http: TerrainHttp(
        client,
        patience: const Duration(minutes: 3),
        stayOnHost: true,
      ),
      freeBytes: () async => null,
    );
  });

  tearDownAll(() async {
    store.dispose();
    await folder.delete(recursive: true);
    admin.close();
    client.close();
  });

  ServerGround? named(OfferedGrounds offered) =>
      offered.offered.where((g) => g.origin.groundId == buildId).firstOrNull;

  test(
    'the installation names the ground, its terms and its address',
    () async {
      final found = named(await grounds.ask());
      expect(found, isNotNull);
      ground = found!;
      expect(ground.isOnServer, isTrue);
      expect(ground.address.origin, baseUri.origin);
      expect(ground.attribution, attribution);
      expect(ground.licence, licence);
      expect(ground.heightOffsetM, 0);
    },
  );

  test('it is offered for the square it has, and not for another', () async {
    final offers = await GroundOffer.find(
      OfferedGrounds([ground]),
      {cell, elsewhere},
      downloader: downloader,
      held: await store.list(),
      cancel: DownloadCancel(),
      mayCost: false,
    );
    expect(offers, hasLength(1));
    expect(offers.single.isChecked, isTrue);
    expect(offers.single.cells, {cell});
  });

  test('a copied square has the heights the ground was made from', () async {
    var last = (0, 0);
    await downloader.download(
      ground,
      cell,
      cancel: DownloadCancel(),
      onProgress: (done, total) => last = (done, total),
    );
    expect(last.$1, last.$2);

    final area = (await store.list()).single;
    expect(area.key.cell, cell);
    expect(area.info!.origin!.groundId, buildId);
    expect(area.info!.credits.map((c) => c.text), contains(attribution));

    final tiles = (await store.openAt(cell))!;
    addTearDown(tiles.close);
    // The middle of the square, at the finest level the ground was made to.
    final level = (await tiles.groundAvailable()).length - 1;
    expect(level, 13);
    final across = 1 << (level - cell.z);
    var looked = 0;
    for (final (dx, dy) in const [(0, 0), (5, 11), (9, 2), (15, 15)]) {
      final id = GroundTileId(
        level,
        cell.x * across + dx,
        cell.y * across + dy,
      );
      final stored = await tiles.ground(id);
      expect(stored, isNotNull, reason: '$id');
      final mesh = QuantizedMesh.read(Uint8List.fromList(gzip.decode(stored!)));
      final width = 180 / (1 << level);
      for (var i = 0; i < mesh.vertexCount; i++) {
        final longitude =
            (id.x + mesh.across[i] / QuantizedMesh.full) * width - 180;
        final latitude = (id.y + mesh.up[i] / QuantizedMesh.full) * width - 90;
        expect(
          mesh.heightOf(i),
          // The heights went through a raster of thirty metres on a slope of
          // up to one in six.
          closeTo(_heightAt(longitude, latitude), 6),
          reason: '$id at $longitude, $latitude',
        );
        looked++;
      }
    }
    expect(looked, greaterThan(100));
    expect(
      await tiles.picture(_pictureOver(cell, tiles.picturesToZoom)),
      isNotNull,
    );
  });

  test('taken away there, the copy stays and says that it is old', () async {
    final origin = ground.origin;
    expect((await grounds.ask()).isOutOfDate(origin), isFalse);
    await takeAway(buildId);

    final now = await grounds.ask();
    expect(named(now), isNull);
    expect(now.isOutOfDate(origin), isTrue);
    await expectLater(
      downloader.download(ground, cell, cancel: DownloadCancel()),
      throwsA(
        isA<TerrainDownloadException>().having(
          (e) => e.problem,
          'problem',
          TerrainDownloadProblem.groundGone,
        ),
      ),
    );
    final tiles = (await store.openAt(cell))!;
    expect(await tiles.ground(cell), isNotNull);
    await tiles.close();
  });
}

/// Metres above the sea: invented hills that rise and fall over some twelve
/// kilometres, different to the north than to the east.
double _heightAt(double longitude, double latitude) =>
    900 + 300 * math.sin(longitude * 40) * math.cos(latitude * 55);

/// One square degree as SRTM files hold it: 3601 rows from the north, each
/// from the west, in whole metres.
Uint8List _heightFile({required int south, required int west}) {
  const size = 3601;
  final east = [
    for (var c = 0; c < size; c++) math.sin((west + c / (size - 1)) * 40),
  ];
  final data = ByteData(size * size * 2);
  for (var r = 0; r < size; r++) {
    final north = math.cos((south + 1 - r / (size - 1)) * 55);
    for (var c = 0; c < size; c++) {
      data.setInt16((r * size + c) * 2, (900 + 300 * east[c] * north).round());
    }
  }
  return data.buffer.asUint8List();
}

/// The picture over the middle of [cell] at [zoom].
SourceTileId _pictureOver(GroundTileId cell, int zoom) {
  final width = 180 / (1 << cell.z);
  final longitude = (cell.x + 0.5) * width - 180;
  final latitude = ((cell.y + 0.5) * width - 90) * math.pi / 180;
  final tiles = 1 << zoom;
  final up = math.log(math.tan(math.pi / 4 + latitude / 2));
  return SourceTileId(
    zoom,
    ((longitude + 180) / 360 * tiles).floor(),
    ((1 - up / math.pi) / 2 * tiles).floor(),
  );
}
