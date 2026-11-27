import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_map/cave_map_layers_controller.dart';
import 'package:speleoloc/services/map/mbtiles_deletion_service.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:sqlite3/sqlite3.dart';

/// Deleting an imported map file must leave nothing pointing at it: no
/// open reader, no file, no role and no layer choice naming it.
void main() {
  late Directory root;
  late Directory dir;
  late AppDatabase db;
  late ConfigurationRepository config;
  late _DirectoryRegistry registry;
  late MbTilesDeletionService service;

  setUp(() {
    root = Directory.systemTemp.createTempSync('mbtiles_delete_test');
    dir = Directory(p.join(root.path, 'mbtiles'))..createSync();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    config = ConfigurationRepository(db);
    registry = _DirectoryRegistry(dir);
    service = MbTilesDeletionService(
      registry: registry,
      configRepository: config,
    );
  });

  tearDown(() async {
    registry.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  String createMbTiles(String name) {
    final path = p.join(dir.path, name);
    final raw = sqlite3.open(path);
    raw.execute('CREATE TABLE metadata (name TEXT, value TEXT)');
    raw.execute(
      'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, '
      'tile_row INTEGER, tile_data BLOB)',
    );
    raw.execute('INSERT INTO tiles VALUES (?, ?, ?, ?)', [
      0,
      0,
      0,
      Uint8List.fromList([1, 2, 3]),
    ]);
    raw.close();
    return path;
  }

  Future<Map<String, dynamic>> stored(String key) =>
      config.readJson(key, defaults: () => <String, dynamic>{});

  test('removes the file and every setting that names it', () async {
    final path = createMbTiles('area.mbtiles');
    createMbTiles('other.mbtiles');
    await config.writeJson(mapMbtilesConfigKey, {
      'autoLoad': true,
      'roles': {'area.mbtiles': 'base', 'other.mbtiles': 'base'},
    });
    await config.writeJson(mapScreenPrefsKey, {
      'base': 'mbtiles:area.mbtiles',
      'overlays': ['area.mbtiles', 'kept.mbtiles'],
      'zoom': 12,
    });

    await service.delete('area.mbtiles');

    expect(File(path).existsSync(), isFalse);
    expect((await registry.scan()).map((d) => d.fileName), ['other.mbtiles']);
    expect((await stored(mapMbtilesConfigKey))['roles'], {
      'other.mbtiles': 'base',
    });
    final prefs = await stored(mapScreenPrefsKey);
    expect(prefs['base'], builtInTileSourcesDefaultId);
    expect(prefs['overlays'], ['kept.mbtiles']);
    expect(prefs['zoom'], 12, reason: 'the camera is not part of it');
  });

  test('leaves the layer choice alone when it names another file', () async {
    createMbTiles('area.mbtiles');
    await config.writeJson(mapScreenPrefsKey, {
      'base': 'osm',
      'overlays': ['other.mbtiles'],
    });

    await service.delete('area.mbtiles');

    expect(await stored(mapScreenPrefsKey), {
      'base': 'osm',
      'overlays': ['other.mbtiles'],
    });
  });

  test('the open map closes its reader and forgets the file', () async {
    final path = createMbTiles('area.mbtiles');
    await config.writeJson(mapMbtilesConfigKey, {
      'roles': {'area.mbtiles': 'base'},
    });
    await config.writeJson(mapScreenPrefsKey, {'base': 'mbtiles:area.mbtiles'});
    final layers = CaveMapLayersController(
      configRepository: config,
      scanMbTiles: registry.scan,
      mbTilesChanges: registry.changes,
    );
    addTearDown(layers.dispose);
    await layers.load();

    final opened = Completer<void>();
    void onOpened() {
      if (!opened.isCompleted) opened.complete();
    }

    layers.addListener(onOpened);
    expect(layers.buildBaseLayer(), isNull, reason: 'opening');
    await opened.future;
    layers.removeListener(onOpened);
    expect(layers.hasOpenReader(path), isTrue);

    final forgotten = Completer<void>();
    layers.addListener(() {
      if (!forgotten.isCompleted) forgotten.complete();
    });
    await service.delete('area.mbtiles');
    await forgotten.future;

    expect(layers.hasOpenReader(path), isFalse);
    expect(layers.baseDescriptors, isEmpty);
    expect(layers.baseId, builtInTileSourcesDefaultId);
    expect(layers.buildBaseLayer()!.urlTemplate, isNotNull, reason: 'online');

    // The map's own save on leaving must not write the file back.
    await layers.savePrefs();
    expect(
      (await stored(mapScreenPrefsKey))['base'],
      builtInTileSourcesDefaultId,
    );
  });

  test('refuses a name that is not a file in the folder', () async {
    final outside = File(p.join(root.path, 'outside.mbtiles'))
      ..writeAsStringSync('x');

    await expectLater(
      service.delete('../outside.mbtiles'),
      throwsArgumentError,
    );
    await expectLater(service.delete('notes.txt'), throwsArgumentError);
    expect(outside.existsSync(), isTrue);
  });

  test('a file already gone still clears its settings', () async {
    await config.writeJson(mapMbtilesConfigKey, {
      'roles': {'gone.mbtiles': 'base'},
    });

    await service.delete('gone.mbtiles');

    expect((await stored(mapMbtilesConfigKey))['roles'], isEmpty);
  });
}

/// Works in a test folder instead of the app documents directory, which
/// needs the path_provider platform channel.
class _DirectoryRegistry extends MbTilesRegistry {
  _DirectoryRegistry(this.dir);

  final Directory dir;

  @override
  Future<Directory> ensureDirectory() async => dir;
}
