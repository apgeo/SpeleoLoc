import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_controller.dart';
import 'package:speleoloc/services/map/map_mbtiles_config.dart';
import 'package:speleoloc/services/map/mbtiles_reader.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/protected_caves/cave_guard.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/online_map.dart';
import 'package:speleoloc/services/terrain_scene/own_map.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/constants.dart';

import '../../support/invented_mbtiles.dart';

class _Network implements NetworkKindProbe {
  NetworkKind kind = NetworkKind.wifi;

  @override
  Future<NetworkKind> current() async => kind;
}

final _picture = Uint8List.fromList(List.filled(20, 7));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory folder;
  late AppDatabase db;
  late ConfigurationRepository config;
  late StreamController<MbTilesFileChange> changes;
  late _Network network;
  late CaveGuard guard;
  late String format;

  setUp(() {
    guard = CaveGuard.none;
    format = 'png';
    folder = Directory.systemTemp.createTempSync('terrain_layers_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    config = ConfigurationRepository(db);
    changes = StreamController.broadcast(sync: true);
    network = _Network();
  });
  tearDown(() async {
    await changes.close();
    await db.close();
    folder.deleteSync(recursive: true);
  });

  String path(String name) => p.join(folder.path, name);

  Future<List<MbTilesDescriptor>> scan() async => [
    for (final file in folder.listSync().whereType<File>())
      if (file.path.endsWith('.mbtiles'))
        MbTilesDescriptor(
          fileName: p.basename(file.path),
          path: file.path,
          metadata: MbTilesMetadata(name: 'Invented map', format: format),
        ),
  ];

  TerrainLayersController open() {
    final layers = TerrainLayersController(
      config: config,
      scanMaps: scan,
      mapChanges: changes.stream,
      network: network,
      client: MockClient((_) async => throw http.ClientException('gone')),
      readGuard: () async => guard,
    );
    addTearDown(layers.dispose);
    return layers;
  }

  Future<void> eventually(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  test(
    'begins with the shading and the other caves, and keeps a choice',
    () async {
      final first = open();
      await first.load();
      expect(first.chosenId, TerrainLayersController.shadingId);
      expect(first.map, isNull);
      expect(first.showOthers, isTrue);

      await first.choose('osm');
      first.setShowOthers(false);
      expect((first.map! as OnlineMap).source.id, 'osm');
      await pumpEventQueue();

      final second = open();
      await second.load();
      expect(second.chosenId, 'osm');
      expect(second.map, isA<OnlineMap>());
      expect(second.showOthers, isFalse);
      expect(
        await config.readJson(mapScreenPrefsKey, defaults: () => {}),
        isEmpty,
        reason: 'the surface map keeps its own',
      );
    },
  );

  test(
    'without a network an online map is not drawn, and is again later',
    () async {
      network.kind = NetworkKind.none;
      final layers = open();
      await layers.load();
      await layers.choose('osm');
      expect(layers.map, isNull);
      expect(layers.problem, TerrainMapProblem.offline);
      expect(layers.chosenName, 'OpenStreetMap');
      expect(layers.chosenId, 'osm', reason: 'it is still what was wanted');

      network.kind = NetworkKind.wifi;
      await layers.tryAgain();
      expect(layers.problem, isNull);

      // There is a network, but the server cannot be reached over it.
      var told = 0;
      layers.addListener(() => told++);
      final map = layers.map!;
      for (var i = 0; i < 6; i++) {
        await map.tile(const SourceTileId(1, 0, 0));
      }
      expect(told, 1);
      expect(layers.map, isNull);
      expect(layers.problem, TerrainMapProblem.offline);
    },
  );

  test('a map given up for another says nothing about that one', () async {
    final layers = open();
    await layers.load();
    await layers.choose('osm');
    final before = layers.map!;
    await layers.choose('opentopomap');
    for (var i = 0; i < 6; i++) {
      await before.tile(const SourceTileId(1, 0, 0));
    }
    expect(layers.problem, isNull);
    expect(layers.map, isNotNull);
  });

  for (final guarded in [CaveGuard.protected, CaveGuard.unknown]) {
    group('for a cave whose protection is ${guarded.name}', () {
      setUp(() => guard = guarded);

      test('a kept online map waits to be asked for, each time', () async {
        await config.writeJson(terrainViewLayersKey, {'map': 'osm'});
        final layers = open();
        await layers.load();
        expect(layers.map, isNull);
        expect(layers.problem, TerrainMapProblem.withheld);
        expect(layers.chosenId, 'osm');
        expect(layers.shownId, TerrainLayersController.shadingId);
        await layers.tryAgain();
        expect(layers.map, isNull);

        await layers.showHere();
        expect(layers.map, isA<OnlineMap>());
        expect(layers.problem, isNull);
        // Read again after another screen was in front.
        await layers.load();
        expect(layers.map, isA<OnlineMap>());

        final next = open();
        await next.load();
        expect(next.map, isNull, reason: 'the yes was for the other view');
      });

      test('choosing one is asking for it', () async {
        final layers = open();
        await layers.load();
        expect(layers.problem, isNull, reason: 'nothing was withheld');
        await layers.choose('osm');
        expect(layers.map, isA<OnlineMap>());
        await layers.choose('opentopomap');
        expect(layers.map, isA<OnlineMap>());
      });

      test('a file of the caver is drawn', () async {
        writeInventedMbTiles(path('mine.mbtiles'), picture: _picture);
        await config.writeJson(terrainViewLayersKey, {
          'map': mbTilesBaseLayerId('mine.mbtiles'),
        });
        final layers = open();
        await layers.load();
        expect(layers.map, isA<OwnMap>());
        await layers.choose(TerrainLayersController.shadingId);
        await config.writeJson(terrainViewLayersKey, {'map': 'osm'});
        await layers.load();
        expect(
          layers.problem,
          TerrainMapProblem.withheld,
          reason: 'only an online map is asking for one',
        );
      });
    });
  }

  test('draws a file of the caver without any network', () async {
    network.kind = NetworkKind.none;
    writeInventedMbTiles(
      path('mine.mbtiles'),
      picture: _picture,
      bounds: '20,40,21,41',
    );
    final layers = open();
    await layers.load();
    final id = mbTilesBaseLayerId('mine.mbtiles');
    await layers.choose(id);
    expect(layers.problem, isNull);
    final map = layers.map! as OwnMap;
    expect(await map.tile(const SourceTileId(0, 0, 0)), _picture);
    expect((map.credit, map.maximumLevel), ('Invented map', 12));

    // Replaced by another: opened anew.
    File(path('mine.mbtiles')).deleteSync();
    writeInventedMbTiles(path('mine.mbtiles'), picture: Uint8List(3));
    changes.add(MbTilesFileChange(path: path('mine.mbtiles'), removed: false));
    await eventually(() => layers.map != null && !identical(layers.map, map));
    expect(await layers.map!.tile(const SourceTileId(0, 0, 0)), Uint8List(3));

    // Taken away: back to the shading, without complaint.
    File(path('mine.mbtiles')).deleteSync();
    changes.add(MbTilesFileChange(path: path('mine.mbtiles'), removed: true));
    await eventually(() => layers.map == null);
    expect(layers.chosenId, TerrainLayersController.shadingId);
    expect(layers.problem, isNull);
    expect(layers.ownMaps, isEmpty);
  });

  test('says why there is no map of the caver to choose', () async {
    final layers = open();
    await layers.load();
    expect(layers.ownMapsLack, OwnMapsLack.noFiles);

    File(path('a.mbtiles')).createSync();
    format = 'pbf';
    await layers.load();
    expect(layers.ownMapsLack, OwnMapsLack.onlyVector);

    format = 'png';
    await layers.load();
    expect(layers.ownMapsLack, isNull);

    await config.writeJson(mapMbtilesConfigKey, {'autoLoad': false});
    await layers.load();
    expect(layers.ownMaps, isEmpty);
    expect(layers.ownMapsLack, OwnMapsLack.notLoaded);
  });

  test('says so when the file cannot be read', () async {
    File(path('broken.mbtiles')).writeAsStringSync('no database');
    final layers = open();
    await layers.load();
    await layers.choose(mbTilesBaseLayerId('broken.mbtiles'));
    expect(layers.map, isNull);
    expect(layers.problem, TerrainMapProblem.unreadable);
    expect(layers.chosenName, 'Invented map');
  });

  test('the last of several quick choices is the one drawn', () async {
    writeInventedMbTiles(path('mine.mbtiles'), picture: _picture);
    final layers = open();
    await layers.load();
    final slow = layers.choose(mbTilesBaseLayerId('mine.mbtiles'));
    await layers.choose(TerrainLayersController.shadingId);
    await slow;
    expect(layers.map, isNull);
    expect(layers.chosenId, TerrainLayersController.shadingId);
  });

  test('offers the Google maps only where the build may', () async {
    final layers = open();
    expect(
      layers.onlineMaps.any((map) => map.id.startsWith('google')),
      BuildConfig.googleLayersEnabled,
    );
    if (BuildConfig.googleLayersEnabled) return;
    // Chosen before with a build that had them.
    await config.writeJson(terrainViewLayersKey, {'map': 'google_satellite'});
    await layers.load();
    expect(layers.chosenId, TerrainLayersController.shadingId);
    expect(layers.problem, isNull);
  });
}
