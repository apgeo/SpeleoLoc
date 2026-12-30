// Serves the terrain page to a desktop browser with the app's own server and
// the app's own messages, for page_check.mjs. Reads one JSON order a line and
// answers each with one line. Everything drawn is invented.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/lox_reader.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/terrain/areas/terrain_rectangle.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_message.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';

import '../../test/support/invented_ground.dart';
import '../../test/support/invented_terrain.dart';

/// A cell somewhere in the ocean; the hills on it are a formula.
const _cell = GroundTileId(9, 426, 384);

/// Finer ground, from the middle of the cell to the east and north.
final _part = FineGroundPart(
  cell: _cell,
  startX: _cell.x * 16 + 8,
  startY: _cell.y * 16 + 8,
  endX: _cell.x * 16 + 9,
  endY: _cell.y * 16 + 9,
);

typedef _Site = ({TerrainSceneServer server, TerrainSceneMessages messages});

Future<void> main() async {
  final work = Directory.systemTemp.createTempSync('terrain_check');
  final caves = CaveGeometryCache(directory: () async => work);
  final whole = await InventedTerrain.convert(_cell);
  final terrains = {
    'whole': whole,
    'finer': await whole.withFiner(_part),
    // Finest tiles left out in a pattern: the area does not claim them.
    'holes': _without(whole, 'holes', claimed: false),
    // The same tiles claimed and missing, as in a damaged file.
    'damaged': _without(whole, 'damaged', claimed: true),
  };
  // The cave's own square of units, and those around it.
  const middle = 1 << (FineGroundPart.unitLevel - 9 - 1);
  final (west, south) = (_cell.x * 16 + middle - 1, _cell.y * 16 + middle - 1);
  terrains['finerAroundCave'] = await whole.withFiner(
    FineGroundPart(
      cell: _cell,
      startX: west,
      startY: south,
      endX: west + 2,
      endY: south + 2,
    ),
  );
  final sites = <int, _Site>{};
  print(jsonEncode({'ready': true}));

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final order = jsonDecode(line) as Map<String, dynamic>;
    final site = sites[order['site']];
    Object? answer;
    switch (order['do']) {
      case 'start':
        final server = TerrainSceneServer(loadAsset: _asset);
        sites[sites.length] = (
          server: server,
          messages: TerrainSceneMessages(server),
        );
        answer = {'site': sites.length - 1, 'page': '${await server.start()}'};
      case 'stop':
        await site!.server.stop();
      case 'message':
        answer = site!.messages.of(await _command(order, terrains, caves));
      case 'part':
        final (:west, :south, :east, :north) = TerrainRectangle.boundsOf(_part);
        answer = [west, south, east, north];
      case 'expected':
        answer = await _expected(order, caves);
    }
    print(jsonEncode({'answer': answer}));
  }
  work.deleteSync(recursive: true);
  exit(0);
}

Future<ByteData?> _asset(String key) async {
  final file = File(key);
  return file.existsSync()
      ? ByteData.sublistView(file.readAsBytesSync())
      : null;
}

InventedTerrain _without(
  InventedTerrain whole,
  String name, {
  required bool claimed,
}) {
  // With everything below it: a tile that is missing above finer ones is
  // asked for whatever the area says.
  bool gone(GroundTileId id) =>
      id.z > 11 && ((id.x + id.y) % 5 == 0 || gone(id.parent));
  final tiles = {
    for (final MapEntry(:key, :value) in whole.groundTiles.entries)
      if (!gone(key)) key: value,
  };
  return claimed
      ? _Damaged(whole, tiles)
      : InventedTerrain(
          setId: name,
          areas: whole.areas,
          groundTiles: tiles,
          pictureTiles: whole.pictureTiles,
        );
}

class _Damaged extends InventedTerrain {
  _Damaged(InventedTerrain whole, this._held)
    : super(
        setId: 'damaged',
        areas: whole.areas,
        groundTiles: whole.groundTiles,
        pictureTiles: whole.pictureTiles,
      );

  final Map<GroundTileId, Uint8List> _held;

  @override
  Future<Uint8List?> ground(GroundTileId id) async => _held[id];
}

/// A map all in one red, of the western half of the cell or, [refused], one
/// that never gives a picture.
class _RedMap implements TerrainMapSource {
  const _RedMap({required this.refused});

  final bool refused;

  static final Uint8List _picture = img.encodeJpg(
    img.fill(
      img.Image(width: 256, height: 256),
      color: img.ColorRgb8(230, 0, 0),
    ),
  );

  @override
  int get maximumLevel => 14;

  @override
  GeoBounds get bounds {
    const size = 180 / (1 << 9);
    return (
      west: _cell.x * size - 180,
      south: _cell.y * size - 90,
      east: (_cell.x + 0.5) * size - 180,
      north: (_cell.y + 1) * size - 90,
    );
  }

  @override
  String get credit => 'Invented map <of nobody>';

  @override
  Future<Uint8List?> tile(SourceTileId id) async => refused ? null : _picture;
}

Future<CaveGeometry> _geometry(
  Map<String, dynamic> order,
  CaveGeometryCache caves,
) => caves.open(
  File('test_data/cave_models/${order['cave']}'),
  (order['cave'] as String).endsWith('.lox')
      ? SurveyModelFormat.lox
      : SurveyModelFormat.survex3d,
);

/// Near the middle of the cell, with the file's first station there. The very
/// middle is where four tiles meet, which `onTileBorder` asks for.
CavePlacement _placement(Map<String, dynamic> order, SurveyCentreline line) {
  final size = 180 / (1 << _cell.z);
  final aside = order['onTileBorder'] == true ? 0.0 : 0.003;
  return CavePlacement(
    filePoint: line.stations.first.position,
    longitude: (_cell.x + 0.5) * size - 180 + aside,
    latitude: (_cell.y + 0.5) * size - 90 + aside,
    altitudeM: (order['altitude'] as num? ?? 0).toDouble(),
    turnDegrees: (order['turn'] as num? ?? 0).toDouble(),
    horizontalScale: (order['scale'] as num? ?? 1).toDouble(),
    basis: CavePlacementBasis.approximate,
  );
}

Future<TerrainSceneCommand> _command(
  Map<String, dynamic> order,
  Map<String, InventedTerrain> terrains,
  CaveGeometryCache caves,
) async {
  double number(String name) => (order[name] as num? ?? 0).toDouble();
  switch (order['command']) {
    case 'open':
      return OpenTerrain(terrains[order['terrain'] ?? 'whole']!);
    case 'setCave':
      if (order['cave'] == null) return const SetTerrainCave(null);
      final geometry = await _geometry(order, caves);
      final placement = _placement(order, geometry.centreline);
      return SetTerrainCave(
        order['onGround'] == true
            ? TerrainCave.onGround(geometry, placement)
            : TerrainCave(geometry, placement),
      );
    case 'setEntrances':
      final geometry = await _geometry(order, caves);
      final at = _placement(order, geometry.centreline);
      return SetTerrainEntrances([
        TerrainEntrance(
          id: 'main',
          longitude: at.longitude,
          latitude: at.latitude,
          isMain: true,
        ),
        TerrainEntrance(
          id: 'other',
          longitude: at.longitude + 0.004,
          latitude: at.latitude,
          isOther: true,
        ),
      ]);
    case 'setMap':
      return SetTerrainMap(switch (order['map']) {
        null => null,
        final map => _RedMap(refused: map == 'refused'),
      });
    case 'setPictures':
      return SetTerrainPictures(
        TerrainPictures.values.byName(order['pictures'] as String),
      );
    case 'setSurface':
      return SetTerrainSurface(
        TerrainSurfaceMode.values.byName(order['mode'] as String),
      );
    case 'setCaveParts':
      return SetTerrainCaveParts(
        walls: order['walls'] as bool,
        line: order['line'] as bool,
      );
    case 'setCorrection':
      return SetTerrainCorrection(
        PlacementCorrection(
          turnDegrees: number('turn'),
          shiftEast: number('east'),
          shiftNorth: number('north'),
          shiftUp: number('up'),
        ),
      );
    case 'flyTo':
      return FlyToTerrain(
        order['to'] == 'north' ? const NorthUp() : const WholeCave(),
      );
    case 'setQuality':
      return SetTerrainQuality(
        TerrainQuality.values.byName(order['quality'] as String),
      );
    case 'suspend':
      return const SuspendTerrain();
    case 'resume':
      return const ResumeTerrain();
  }
  throw ArgumentError.value(order['command'], 'command');
}

/// The cave the way the page should have it: where each corner of the walls and
/// each end of the line stands by the placement's own arithmetic, read from
/// the survey file and not from the GLB.
Future<Map<String, Object?>> _expected(
  Map<String, dynamic> order,
  CaveGeometryCache caves,
) async {
  final file = File('test_data/cave_models/${order['cave']}');
  final geometry = readLox(file.readAsBytesSync());
  final placement = _placement(order, geometry.centreline);
  List<double> world(SurveyPoint point) {
    final at = placement.toWorld(point);
    return [at.longitude, at.latitude, at.altitudeM!];
  }

  final corners = geometry.walls.positions;
  return {
    'corners': [
      for (var i = 0; i < corners.length; i += 3)
        world(SurveyPoint(corners[i], corners[i + 1], corners[i + 2])),
    ],
    'triangles': geometry.walls.triangles.toList(),
    'legs': [
      for (final leg in geometry.centreline.legs)
        if (!leg.isSplay) [world(leg.from), world(leg.to)],
    ],
    'pivot': [placement.longitude, placement.latitude],
    // What the finest tiles were made from.
    'ground': inventedHeight(
      12,
      placement.longitude * math.pi / 180,
      placement.latitude * math.pi / 180,
    ),
  };
}
