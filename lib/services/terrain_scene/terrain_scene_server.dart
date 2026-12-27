import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:speleoloc/services/cave_geometry/walls_glb_placement.dart';
import 'package:speleoloc/services/loopback_site.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/cave_lines_json.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_layer_json.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';
import 'package:speleoloc/services/terrain_scene/terrain_viewer_assets.dart';

/// The addresses of one set of areas, relative to the page.
typedef ServedGround = ({String terrain, String shading});

/// The addresses of one placed cave, relative to the page. [walls] is null
/// when there are none to draw.
typedef ServedCave = ({String id, String lines, String? walls});

/// Serves the terrain page, the engine it is built from, the downloaded
/// ground, a map to lay over it and one placed cave to the WebView, on a
/// loopback port, while the 3D view is open.
///
/// The engine keeps ground, pictures and walls whose address is unchanged.
/// So an address here changes whenever what it answers does, and only then:
/// walls are read again for a turn, but not for a move.
class TerrainSceneServer {
  TerrainSceneServer({required AssetBytesLoader loadAsset, Random? random}) {
    _site = LoopbackSite(loadAsset: loadAsset, route: _respond, random: random);
  }

  // Not through AppLogger, which needs Flutter: the page check serves the page
  // from plain Dart.
  static final _log = Logger('TerrainSceneServer');

  late final LoopbackSite _site;
  Uri? _page;

  TerrainTileSource? _source;
  int _groundCount = 0;
  TerrainMapSource? _map;
  int _mapCount = 0;
  TerrainCave? _cave;
  int _caveCount = 0;

  /// Starts serving, or starts again on a new port, and returns the address
  /// of the page.
  Future<Uri> start() async {
    await _site.stop();
    return _page = await _site.start('page/index.html');
  }

  /// Whether the page can still be reached. iOS closes the ports of an app
  /// it has put to sleep, without a word to the app.
  Future<bool> isAnswering() async {
    final page = _page;
    if (page == null) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
    try {
      final request = await client.headUrl(page);
      final response = await request.close().timeout(
        const Duration(seconds: 2),
      );
      return response.statusCode == HttpStatus.ok;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> stop() {
    _page = null;
    return _site.stop();
  }

  /// Serves [source] from now on, in place of the ground served before.
  ServedGround serveGround(TerrainTileSource source) {
    if (_source?.setId != source.setId) _groundCount++;
    _source = source;
    return (terrain: '../terrain/$_groundId/', shading: _shadingUrl);
  }

  String get _groundId => 'g$_groundCount';
  String get _shadingId => 'shading-$_groundId';
  String get _shadingUrl => '../pictures/$_shadingId/{z}/{x}/{y}';

  /// Serves [map] from now on, in place of the one served before, and gives
  /// its address. A new one each time: the page asks an address it was
  /// refused at never again.
  String serveMap(TerrainMapSource map) {
    _map = map;
    _mapCount++;
    return '../pictures/$_mapId/{z}/{x}/{y}';
  }

  void withdrawMap() => _map = null;

  String get _mapId => 'map-$_mapCount';

  /// Serves [cave] from now on, in place of the one served before.
  ServedCave serveCave(TerrainCave cave) {
    _cave = cave;
    _caveCount++;
    return (
      id: _caveId,
      lines: '../cave/$_caveId/lines.json',
      walls: cave.geometry.wallsGlb == null
          ? null
          : '../cave/${_wallsId(cave)}/walls.glb',
    );
  }

  void withdrawCave() {
    _cave = null;
    _caveCount++;
  }

  /// The cave the page was last told to draw. An answer about any other is
  /// about one it no longer draws.
  String get _caveId => 'c$_caveCount';
  bool isCurrentCave(String id) => _cave != null && id == _caveId;

  static String _wallsId(TerrainCave cave) =>
      '${cave.geometry.sha256Hex.substring(0, 16)}'
      '_${cave.placement.turnDegrees}_${cave.placement.horizontalScale}';

  /// Nothing from anywhere but this server, and no text turned into code.
  /// Workers and decoded pictures reach the page as blobs of its own, and
  /// CesiumJS sets up a WebAssembly decoder whether it is needed or not.
  static const _policy =
      "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; worker-src 'self' blob:; "
      "style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; "
      "connect-src 'self' blob: data:; base-uri 'none'; form-action 'none'";

  Future<void> _respond(
    HttpRequest request,
    String area,
    List<String> rest,
  ) async {
    request.response.headers
      ..set('Content-Security-Policy', _policy)
      ..set('X-Content-Type-Options', 'nosniff');
    final source = _source;
    switch ([area, ...rest]) {
      case ['page' || 'cesium', ...]:
        await _site.sendAsset(
          request,
          '${TerrainViewerAssets.dir}/$area/${rest.join('/')}',
        );
      case ['terrain', final set, 'layer.json']
          when source != null && set == _groundId:
        await _sendMade(request, 'layer.json', () async {
          final available = await source.groundAvailable();
          return _json(terrainLayerJson(available));
        });
      case ['terrain', final set, final z, final x, final name]
          when source != null && set == _groundId && name.endsWith('.terrain'):
        final id = _tile(z, x, name.substring(0, name.length - 8));
        await _sendMade(
          request,
          name,
          () async =>
              id == null ? null : source.ground(GroundTileId(id.z, id.x, id.y)),
          gzipped: true,
        );
      case ['pictures', final layer, final z, final x, final y]
          when source != null && layer == _shadingId:
        final id = _tile(z, x, y);
        await _sendMade(
          request,
          '.png',
          () async => id == null
              ? null
              : source.picture(SourceTileId(id.z, id.x, id.y)),
        );
      case ['pictures', final layer, final z, final x, final y]
          when _map != null && layer == _mapId:
        final map = _map!;
        final id = _tile(z, x, y);
        await _sendMade(
          request,
          'a map picture',
          () async =>
              id == null ? null : map.tile(SourceTileId(id.z, id.x, id.y)),
          typeOf: _pictureType,
        );
      case ['cave', final id, 'lines.json'] when isCurrentCave(id):
        final cave = _cave!;
        await _sendMade(
          request,
          'lines.json',
          () async => _json(
            caveLinesJson(
              cave.geometry.centreline,
              cave.placement,
              pivot: cave.footPoint,
            ),
          ),
        );
      case ['cave', final id, 'walls.glb'] when _hasWalls(id):
        final cave = _cave!;
        await _sendMade(request, 'walls.glb', () => _walls(cave));
      default:
        _site.notFound(request);
    }
  }

  bool _hasWalls(String id) => switch (_cave) {
    final cave? => cave.geometry.wallsGlb != null && _wallsId(cave) == id,
    null => false,
  };

  // Read and turned elsewhere: a big cave's walls are tens of megabytes.
  static Future<Uint8List> _walls(TerrainCave cave) {
    final path = cave.geometry.wallsGlb!.path;
    final turn = cave.placement.turnDegrees;
    final scale = cave.placement.horizontalScale;
    return Isolate.run(
      () => placeWallsGlb(
        File(path).readAsBytesSync(),
        turnDegrees: turn,
        horizontalScale: scale,
      ),
    );
  }

  /// Maps come as whatever their maker chose, and not every one says which.
  static String? _pictureType(Uint8List data) {
    bool at(int offset, List<int> bytes) =>
        data.length >= offset + bytes.length &&
        [
          for (final (i, byte) in bytes.indexed) data[offset + i] == byte,
        ].every((same) => same);
    if (at(0, const [0xff, 0xd8])) return LoopbackSite.typeOf('.jpg');
    if (at(8, const [0x57, 0x45, 0x42, 0x50])) {
      return LoopbackSite.typeOf('.webp');
    }
    return LoopbackSite.typeOf('.png');
  }

  static Uint8List _json(Object? value) => utf8.encode(jsonEncode(value));

  static final _number = RegExp(r'^\d{1,8}$');

  static ({int z, int x, int y})? _tile(String z, String x, String y) =>
      [z, x, y].every(_number.hasMatch)
      ? (z: int.parse(z), x: int.parse(x), y: int.parse(y))
      : null;

  /// Sends what [make] gives, or 404 for null. A tile or cave that cannot be
  /// read is answered as an error, which the engine takes like a missing one.
  Future<void> _sendMade(
    HttpRequest request,
    String name,
    Future<Uint8List?> Function() make, {
    bool gzipped = false,
    String? Function(Uint8List data)? typeOf,
  }) async {
    final Uint8List? data;
    try {
      data = await make();
    } catch (e, st) {
      // An error as much as an exception: ground may be closed while the page
      // still asks for it.
      _log.warning('$name could not be served', e, st);
      request.response.statusCode = HttpStatus.internalServerError;
      return;
    }
    if (data == null) {
      _site.notFound(request);
    } else {
      _site.sendBytes(
        request,
        data,
        typeOf == null ? LoopbackSite.typeOf(name) : typeOf(data),
        gzipped: gzipped,
      );
    }
  }
}
