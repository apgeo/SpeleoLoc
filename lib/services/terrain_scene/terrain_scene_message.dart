import 'dart:convert';

import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_server.dart';

/// Puts commands into the page's words (`tool/terrain_viewer/src/protocol.ts`),
/// and has [_server] serve what they are about.
class TerrainSceneMessages {
  TerrainSceneMessages(this._server);

  final TerrainSceneServer _server;

  /// What the ground's shading is, for as long as that ground is drawn.
  Map<String, Object?>? _shading;

  /// How much higher than from sea level that ground counts.
  double _heightOffsetM = 0;

  /// The message for [command]. From here on the server answers for what it
  /// names, and for nothing it replaces.
  String of(TerrainSceneCommand command) => jsonEncode({
    'v': TerrainSceneEvent.protocol,
    ...switch (command) {
      final OpenTerrain open => _open(open),
      SetTerrainCave(:final cave) => {'type': 'setCave', 'cave': _cave(cave)},
      SetTerrainEntrances(:final entrances) => {
        'type': 'setEntrances',
        'entrances': [
          for (final entrance in entrances)
            {
              'id': entrance.id,
              'longitude': entrance.longitude,
              'latitude': entrance.latitude,
              'isMain': entrance.isMain,
              'isOther': entrance.isOther,
            },
        ],
      },
      SetTerrainPictures(:final pictures) => {
        'type': 'setPictureLayer',
        'layer': switch (pictures) {
          TerrainPictures.none => null,
          TerrainPictures.shading => _shading,
        },
      },
      SetTerrainMap(:final map) => {'type': 'setMap', 'map': _map(map)},
      SetTerrainSurface(:final mode) => {
        'type': 'setSurface',
        'mode': mode.name,
      },
      SetTerrainCaveParts(:final walls, :final line) => {
        'type': 'setCaveParts',
        'walls': walls,
        'line': line,
      },
      SetTerrainCorrection(:final by) => {
        'type': 'setCorrection',
        'turnDegrees': by.turnDegrees,
        'east': by.shiftEast,
        'north': by.shiftNorth,
        'up': by.shiftUp,
      },
      FlyToTerrain(:final target) => {'type': 'flyTo', ..._flight(target)},
      SetTerrainQuality(:final quality) => {
        'type': 'setQuality',
        'quality': quality.name,
      },
      SuspendTerrain() => {'type': 'suspend'},
      ResumeTerrain() => {'type': 'resume'},
    },
  });

  Map<String, Object?> _open(OpenTerrain open) {
    final source = open.source;
    final served = _server.serveGround(source);
    _heightOffsetM = source.heightOffsetM;
    return {
      'type': 'open',
      'terrain': {
        'url': served.terrain,
        'credits': [for (final credit in source.credits) credit.text],
      },
      'layer': _shading = {
        'url': served.shading,
        'maximumLevel': source.picturesToZoom,
        'bounds': _bounds(source.pictureBounds),
      },
      'area': _bounds(
        open.lookAt ?? source.areas.firstOrNull ?? source.pictureBounds,
      ),
      'quality': open.quality.name,
    };
  }

  Map<String, Object?>? _map(TerrainMapSource? map) {
    if (map == null) {
      _server.withdrawMap();
      return null;
    }
    return {
      'url': _server.serveMap(map),
      'maximumLevel': map.maximumLevel,
      'bounds': _bounds(map.bounds),
      'credit': map.credit,
    };
  }

  static List<double> _bounds(GeoBounds b) => [
    b.west,
    b.south,
    b.east,
    b.north,
  ];

  Map<String, Object?>? _cave(TerrainCave? cave) {
    if (cave == null) {
      _server.withdrawCave();
      return null;
    }
    final served = _server.serveCave(cave.raisedBy(_heightOffsetM));
    return {
      'id': served.id,
      'lines': served.lines,
      'walls': served.walls,
      'standsOnGround': cave.standsOnGround,
    };
  }

  static Map<String, Object?> _flight(TerrainFlight target) => switch (target) {
    WholeCave() => {'to': 'cave'},
    NorthUp() => {'to': 'north'},
    TerrainPlace(:final longitude, :final latitude, :final distanceM) => {
      'to': 'place',
      'longitude': longitude,
      'latitude': latitude,
      'distanceM': distanceM,
    },
  };
}
