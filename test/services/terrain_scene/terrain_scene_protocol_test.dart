import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_message.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';

import 'scene_fixtures.dart';

void main() {
  final page = File('tool/terrain_viewer/src/protocol.ts').readAsStringSync();

  /// The names in one of the page's lists.
  Set<String> names(String list) {
    final body = RegExp(
      'const $list = \\[([^\\]]*)\\]',
    ).firstMatch(page)!.group(1)!;
    return {for (final m in RegExp("'(\\w+)'").allMatches(body)) m.group(1)!};
  }

  late Directory folder;
  late CaveGeometry cave;
  late TerrainSceneMessages messages;

  setUpAll(() async {
    folder = await Directory.systemTemp.createTemp('terrain_protocol_test');
    cave = await inventedCave(folder, 'test_cave.lox');
  });
  tearDownAll(() => folder.delete(recursive: true));
  setUp(
    () => messages = TerrainSceneMessages(
      TerrainSceneServer(loadAsset: (_) async => null),
    ),
  );

  Map<String, dynamic> message(TerrainSceneCommand command) =>
      jsonDecode(messages.of(command)) as Map<String, dynamic>;

  test('app and page know the same commands', () {
    // One of each; the switch in TerrainSceneMessages is checked by the
    // compiler, this list by the comparison below.
    final commands = <TerrainSceneCommand>[
      OpenTerrain(fewTiles('a')),
      const SetTerrainCave(null),
      const SetTerrainEntrances([]),
      const SetTerrainPictures(TerrainPictures.shading),
      const SetTerrainMap(null),
      const SetTerrainSurface(TerrainSurfaceMode.cutaway),
      const SetTerrainCaveParts(walls: true, line: false),
      const SetTerrainCorrection(PlacementCorrection.none),
      const FlyToTerrain(WholeCave()),
      const SetTerrainQuality(TerrainQuality.reduced),
      const SuspendTerrain(),
      const ResumeTerrain(),
    ];
    final sent = commands.map(message).toList();
    expect({for (final m in sent) m['type']}, names('COMMANDS'));
    expect(sent.map((m) => m['v']), everyElement(TerrainSceneEvent.protocol));
    expect(page, contains('PROTOCOL = ${TerrainSceneEvent.protocol};'));
  });

  test('app and page know the same events', () {
    for (final type in names('EVENTS')) {
      final event = TerrainSceneEvent.decode(
        jsonEncode({'v': 1, 'type': type, 'cave': 'c1', 'id': 'e'}),
      );
      expect(event, isNotNull, reason: type);
    }
    expect(names('EVENTS'), hasLength(9));
    expect(
      {for (final failure in TerrainSceneFailure.values) failure.name},
      {...names('FAILURES'), 'renderer'},
      reason: 'a dead page says nothing; the app says it for it',
    );
  });

  test('opening tells the page where the ground is and what it owes', () {
    final open = message(OpenTerrain(fewTiles('a')));
    expect(open['terrain'], {
      'url': '../terrain/g1/',
      'credits': ['Invented ground <of no place>'],
    });
    expect(open['area'], [20.0, 40.0, 20.5, 40.5]);
    final aimed = message(
      OpenTerrain(
        fewTiles('a'),
        lookAt: (west: 20.1, south: 40.1, east: 20.2, north: 40.2),
      ),
    );
    expect(aimed['area'], [20.1, 40.1, 20.2, 40.2]);
    expect(open['quality'], 'standard');
    final layer = open['layer'] as Map;
    expect(layer['maximumLevel'], 2);
    expect(layer['bounds'], [19.5, 39.5, 21.0, 41.0]);

    expect(
      message(const SetTerrainPictures(TerrainPictures.shading))['layer'],
      layer,
    );
    expect(
      message(const SetTerrainPictures(TerrainPictures.none))['layer'],
      isNull,
    );
  });

  test('a map says where it is, how far it goes and whose it is', () {
    const map = InventedMap(credit: '© Invented <maps>');
    final first = message(const SetTerrainMap(map))['map'] as Map;
    expect(first['maximumLevel'], 14);
    expect(first['bounds'], [20.0, 40.0, 21.0, 41.0]);
    expect(first['credit'], '© Invented <maps>');
    final again = message(const SetTerrainMap(map))['map'] as Map;
    expect(again['url'], isNot(first['url']), reason: 'or it is not refetched');
    expect(message(const SetTerrainMap(null))['map'], isNull);
  });

  test('an entrance says whether it is another cave\'s', () {
    const at = (longitude: 20.0, latitude: 40.0);
    final sent = message(
      SetTerrainEntrances([
        TerrainEntrance(
          id: 'a',
          longitude: at.longitude,
          latitude: at.latitude,
          isMain: true,
        ),
        TerrainEntrance(
          id: 'b',
          longitude: at.longitude,
          latitude: at.latitude,
          isOther: true,
        ),
      ]),
    );
    expect(
      [for (final e in sent['entrances'] as List) (e as Map)['isOther']],
      [false, true],
    );
  });

  test('a cave says whether its heights count from the ground', () {
    final placement = placed(cave.centreline);
    Map<String, dynamic> of(TerrainCave cave) =>
        message(SetTerrainCave(cave))['cave'] as Map<String, dynamic>;
    final standing = of(TerrainCave.onGround(cave, placement));
    expect(standing['standsOnGround'], isTrue);
    expect(standing['id'], 'c1');
    expect(standing['lines'], '../cave/c1/lines.json');
    expect(standing['walls'], endsWith('_0.0_1.0/walls.glb'));
    expect(of(TerrainCave(cave, placement))['standsOnGround'], isFalse);
  });

  test('flights and corrections keep their numbers', () {
    expect(
      message(
        const FlyToTerrain(
          TerrainPlace(longitude: 1, latitude: 2, distanceM: 3),
        ),
      ),
      {
        'v': 1,
        'type': 'flyTo',
        'to': 'place',
        'longitude': 1.0,
        'latitude': 2.0,
        'distanceM': 3.0,
      },
    );
    expect(message(const FlyToTerrain(NorthUp()))['to'], 'north');
    expect(
      message(
        const SetTerrainCorrection(
          PlacementCorrection(
            turnDegrees: 5,
            shiftEast: 1,
            shiftNorth: 2,
            shiftUp: 3,
          ),
        ),
      ),
      {
        'v': 1,
        'type': 'setCorrection',
        'turnDegrees': 5.0,
        'east': 1.0,
        'north': 2.0,
        'up': 3.0,
      },
    );
  });

  test('events carry what the page found', () {
    TerrainSceneEvent? event(Map<String, Object?> fields) =>
        TerrainSceneEvent.decode(jsonEncode({'v': 1, ...fields}));

    final drawn =
        event({
              'type': 'caveDrawn',
              'cave': 'c4',
              'walls': 'failed',
              'groundHeightM': 812,
            })!
            as TerrainCaveDrawn;
    expect(drawn.cave, 'c4');
    expect(drawn.walls, TerrainWallsState.failed);
    expect(drawn.groundHeightM, 812.0);

    expect(
      (event({'type': 'caveWaits', 'cave': 'c4'})! as TerrainCaveWaits).cave,
      'c4',
    );

    final surface =
        event({
              'type': 'surfaceState',
              'requested': 'cutaway',
              'effective': 'overlay',
              'cutawayAvailable': true,
              'pausedBy': 'belowSurface',
            })!
            as TerrainSurfaceChanged;
    expect(surface.isCutAway, isFalse);
    expect(surface.cutawayAvailable, isTrue);
    expect(surface.pausedBy, CutawayPause.belowSurface);

    final failed =
        event({'type': 'failed', 'code': 'graphicsLost', 'message': 'x'})!
            as TerrainSceneFailed;
    expect(failed.failure, TerrainSceneFailure.graphicsLost);
    expect(failed.cave, isNull);
    final unread =
        event({'type': 'failed', 'code': 'cave', 'message': '', 'cave': 'c4'})!
            as TerrainSceneFailed;
    expect(unread.cave, 'c4');
    expect(
      (event({'type': 'failed', 'code': 'new'})! as TerrainSceneFailed).failure,
      TerrainSceneFailure.page,
    );
  });

  test('drops what is no message of this protocol', () {
    for (final text in [
      'x',
      '[]',
      '{"type":"ready"}',
      '{"v":2,"type":"ready"}',
      '{"v":1,"type":"other"}',
      '{"v":1,"type":"caveDrawn"}',
      '{"v":1,"type":"caveWaits"}',
      '{"v":1,"type":"entranceTapped","id":3}',
    ]) {
      expect(TerrainSceneEvent.decode(text), isNull, reason: text);
    }
  });
}
