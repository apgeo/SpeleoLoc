import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/model_viewer_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/terrain_area_providers.dart';
import 'package:speleoloc/providers/terrain_view_providers.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/silexgis/model/sync_survey_model_placement.dart';
import 'package:speleoloc/services/silexgis/model/sync_survey_models.dart';
import 'package:speleoloc/services/silexgis/silexgis_terrain_grounds.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloads.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

import 'fake_server_ground_downloader.dart';
import 'fake_terrain_downloader.dart';
import 'fake_terrain_view.dart';
import 'invented_installation.dart';
import 'invented_terrain_area.dart';
import 'pump_app.dart';

class _Network implements NetworkKindProbe {
  NetworkKind kind = NetworkKind.wifi;

  @override
  Future<NetworkKind> current() async => kind;
}

/// A phone with one invented cave, its survey file, and whatever ground a
/// test puts on it. The 3D view is a stand-in. Nothing here is a real place.
class TerrainViewFixture {
  TerrainViewFixture({
    int maxWallTriangles = 1000000,
    Duration? pageTimeout,
    InventedInstallation? installation,
  }) : root = Directory.systemTemp.createTempSync('terrain_view_') {
    documents.createSync();
    areas.createSync();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getApplicationDocumentsDirectory'
          ? documents.path
          : root.path,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        networkKindProbeProvider.overrideWithValue(_network),
        // No test reaches a real map server.
        terrainMapClientProvider.overrideWithValue(
          MockClient((_) async => throw http.ClientException('no network')),
        ),
        terrainViewOfferedProvider.overrideWith((_) => true),
        serverGroundDownloaderProvider.overrideWithValue(serverDownloader),
        if (installation != null)
          silexgisTerrainGroundsProvider.overrideWith(
            (_) => SilexgisTerrainGrounds(
              profiles: () async => [installation.profile],
              sessionBuilder: (_) => installation.session(),
            ),
          ),
        terrainViewBuilderProvider.overrideWithValue(view.build),
        if (pageTimeout != null)
          modelViewerLoadTimeoutProvider.overrideWithValue(pageTimeout),
        terrainAreaStoreProvider.overrideWith(
          (ref) => TerrainAreaStore(() async => areas),
        ),
        terrainAreaDownloadsProvider.overrideWith(
          (ref) => TerrainAreaDownloads(
            downloader: downloader,
            serverDownloader: serverDownloader,
            network: ref.watch(terrainNetworkGateProvider),
            keepScreenOn: (_) async {},
          ),
        ),
        caveGeometryCacheProvider.overrideWithValue(
          CaveGeometryCache(
            directory: () async => Directory(p.join(root.path, 'geometry')),
            maxWallTriangles: maxWallTriangles,
          ),
        ),
      ],
    );
    initRootContainer(container);
  }

  static const latitude = 45.9432;
  static const longitude = 24.9668;

  /// The square the cave lies in, away from its edges.
  static final GroundTileId home = TerrainGrid.cellAt(latitude, longitude)!;
  static GroundTileId get neighbour => GroundTileId(9, home.x + 1, home.y);

  final Directory root;
  Directory get documents => Directory(p.join(root.path, 'documents'));
  Directory get areas => Directory(p.join(root.path, 'areas'));

  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final view = FakeTerrainView();
  final downloader = FakeTerrainDownloader();
  final serverDownloader = FakeServerGroundDownloader();
  final _network = _Network();
  set network(NetworkKind kind) => _network.kind = kind;
  late final ProviderContainer container;

  late Uuid cave;
  DocumentationFile? model;

  TerrainAreaStore get store => container.read(terrainAreaStoreProvider);

  Future<void> dispose() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  }

  Future<void> addCave() async {
    cave = Uuid.v7();
    await db
        .into(db.caves)
        .insert(CavesCompanion.insert(uuid: cave, title: 'Invented cave'));
  }

  /// Attaches the survey [file] of test_data/cave_models/, or [content]
  /// under that name; with neither on disk when [present] is false.
  Future<DocumentationFile> addModel(
    String file, {
    String? content,
    bool present = true,
  }) async {
    final target = File(p.join(documents.path, file));
    if (content != null) {
      target.writeAsStringSync(content);
    } else if (present) {
      File(p.join('test_data/cave_models', file)).copySync(target.path);
    }
    final documentation = container.read(documentationRepositoryProvider);
    final uuid = await documentation.insertDocumentationFile(
      companion: DocumentationFilesCompanion.insert(
        uuid: Uuid.v7(),
        title: file,
        fileName: file,
        fileSize: 1,
        fileType: 'survey_model',
      ),
      parentLink: DocumentationGeofeatureLink(
        type: GeofeatureType.cave,
        geofeatureUuid: cave,
      ),
    );
    return model = (await documentation.findById(uuid))!;
  }

  Future<Uuid> addEntrance({
    String title = 'Upper entrance',
    double? latitude = TerrainViewFixture.latitude,
    double? longitude = TerrainViewFixture.longitude,
    bool isMain = true,
    String? station = 'test_cave.main.1',
  }) async {
    final place = Uuid.v7();
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: place,
            caveUuid: cave,
            title: title,
            latitude: Value(latitude),
            longitude: Value(longitude),
            isEntrance: const Value(1),
            isMainEntrance: Value(isMain ? 1 : 0),
          ),
        );
    if (station != null) await map(place, station);
    return place;
  }

  Future<void> map(Uuid place, String station) => container
      .read(placeStationMappingRepositoryProvider)
      .saveMapping(
        cavePlaceUuid: place,
        caveUuid: cave,
        documentationFileUuid: model!.uuid,
        station: station,
      );

  /// Has a server say where the file of [model] stands, at the fixture's own
  /// place unless told otherwise; of another file when [sha256Hex] is given.
  Future<void> placeBySurvey(
    DocumentationFile model, {
    double? altitudeM = 800,
    double turnDeg = 0,
    double latitude = TerrainViewFixture.latitude,
    double longitude = TerrainViewFixture.longitude,
    String? sha256Hex,
    String profile = 'invented-profile',
  }) => container
      .read(silexgisSurveyModelsProvider)
      .record(
        profile,
        Uuid.v7(),
        cave,
        model.uuid,
        SyncSurveyModel(
          id: 'm',
          caveId: '$cave',
          documentId: '${model.uuid}',
          format: 'lox',
          sha256:
              sha256Hex ??
              sha256
                  .convert(
                    File(
                      p.join(documents.path, model.fileName),
                    ).readAsBytesSync(),
                  )
                  .toString(),
          placement: SyncSurveyModelPlacement(
            originX: 10,
            originY: -10,
            originZ: 0,
            longitude: longitude,
            latitude: latitude,
            altitudeM: altitudeM,
            turnDeg: turnDeg,
            horizontalScale: 1.0003,
          ),
        ),
      );

  /// An entrance of another invented cave.
  Future<Uuid> addOtherCave({
    String title = 'Other cave',
    double latitude = TerrainViewFixture.latitude + 0.01,
  }) async {
    final other = Uuid.v7(), place = Uuid.v7();
    await db
        .into(db.caves)
        .insert(CavesCompanion.insert(uuid: other, title: title));
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: place,
            caveUuid: other,
            title: 'Way in',
            latitude: Value(latitude),
            longitude: const Value(longitude),
            isEntrance: const Value(1),
          ),
        );
    return place;
  }

  void addGround([GroundTileId? cell]) =>
      writeInventedArea(areas, cell ?? home);

  void addServerGround(ServerGround ground, {GroundTileId? cell}) =>
      writeInventedServerArea(
        areas,
        cell ?? home,
        ground,
        created: DateTime.utc(2026, 7),
      );

  /// Has the store say that something changed.
  Future<void> announceGround() async {
    for (final area in await store.list()) {
      if (area.key.cell == home || area.key.cell == neighbour) continue;
      return store.delete(area.key);
    }
    writeInventedArea(areas, const GroundTileId(9, 1, 1));
    final other = (await store.list()).firstWhere(
      (area) => area.key.cell == const GroundTileId(9, 1, 1),
    );
    await store.delete(other.key);
  }

  Future<void> removeGround() async {
    for (final area in await store.list()) {
      await store.delete(area.key);
    }
  }

  /// The usual case: everything there and in its place.
  Future<void> complete() async {
    await addCave();
    await addModel('test_cave.lox');
    await addEntrance();
    addGround();
  }
}

/// Lets what was started get on with it.
Future<void> settle(WidgetTester tester) => settleWithRealTime(tester);

/// Lets files, isolates and the database get on with it until [done].
Future<void> until(
  WidgetTester tester,
  bool Function() done, {
  String? what,
}) async {
  for (var i = 0; i < 100; i++) {
    if (done()) return;
    await settleWithRealTime(tester, rounds: 1);
  }
  fail('did not happen: ${what ?? 'what the test waits for'}');
}
