import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh_writer.dart';
import 'package:speleoloc/services/terrain/convert/terrain_mesher.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Ready-made ground of an invented installation, served as its web server
/// would: a `layer.json` and one file for each tile. The world is flat unless
/// [tile] says otherwise.
class FakeServerGround {
  FakeServerGround({
    this.toLevel = 13,
    Set<GroundTileId>? cells,
    this.heightOffsetM = 0,
    this.version = '1.1.0-aaaaaaaaaaaa',
    this.id = 'invented-ground',
    this.address = 'https://club.example.org/terrain/builds/invented/',
    this.attribution = 'Invented region model; Țară inventată',
    this.licence = 'Free for any use, with attribution.',
  }) : cells = cells ?? {const GroundTileId(9, 426, 384)};

  final int toLevel;

  /// The squares there is ground of to [toLevel]. Around them, to level 11.
  final Set<GroundTileId> cells;
  final double heightOffsetM;
  final String version;
  final String id;
  final String address;
  final String? attribution;
  final String? licence;

  /// May replace any answer; null lets the usual one through.
  FutureOr<http.Response?> Function(Uri uri)? answer;

  /// The tile as the baker made it; the flat one when not set.
  Uint8List Function(GroundTileId id)? tile;

  final List<http.BaseRequest> requests = [];
  int open = 0;
  int mostOpen = 0;

  ServerGround get ground => ServerGround(
    origin: ServerGroundOrigin(
      server: 'https://club.example.org:443',
      serverName: 'Invented club',
      groundId: id,
      version: version,
    ),
    address: Uri.parse(address),
    isOnServer: true,
    heightOffsetM: heightOffsetM,
    attribution: attribution,
    licence: licence,
  );

  /// The tiles asked for, in order.
  List<GroundTileId> get tiles => [for (final r in requests) ?tileOf(r.url)];

  static GroundTileId? tileOf(Uri uri) {
    final parts = uri.pathSegments;
    if (!parts.last.endsWith('.terrain')) return null;
    return GroundTileId(
      int.parse(parts[parts.length - 3]),
      int.parse(parts[parts.length - 2]),
      int.parse(parts.last.split('.').first),
    );
  }

  late final http.Client client = MockClient((request) async {
    requests.add(request);
    open++;
    if (open > mostOpen) mostOpen = open;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return await answer?.call(request.url) ?? usual(request.url);
    } finally {
      open--;
    }
  });

  /// What the server answers when nothing is wrong with it.
  http.Response usual(Uri uri) {
    if (uri.path.endsWith('/layer.json')) {
      return http.Response.bytes(utf8.encode(jsonEncode(layerJson)), 200);
    }
    final id = tileOf(uri);
    if (id == null || !has(id)) return http.Response('', 404);
    return http.Response.bytes(tile?.call(id) ?? flatMesh, 200);
  }

  bool has(GroundTileId id) {
    final levels = layerJson['available']! as List<List<Map<String, int>>>;
    return id.z < levels.length &&
        levels[id.z].any(
          (r) =>
              id.x >= r['startX']! &&
              id.x <= r['endX']! &&
              id.y >= r['startY']! &&
              id.y <= r['endY']!,
        );
  }

  late final Map<String, Object?> layerJson = {
    'tilejson': '2.1.0',
    'format': 'quantized-mesh-1.0',
    'scheme': 'tms',
    'projection': 'EPSG:4326',
    'tiles': ['{z}/{x}/{y}.terrain?v={version}'],
    'extensions': ['octvertexnormals'],
    'available': [
      for (var z = 0; z <= toLevel; z++)
        [
          if (z == 0)
            {'startX': 0, 'startY': 0, 'endX': 1, 'endY': 0}
          else
            for (final cell in cells) _around(cell, z),
        ],
    ],
  };

  /// Up to the cell's level what lies above it, below that with a cell more
  /// on every side, and from level 12 the cell alone.
  static Map<String, int> _around(GroundTileId cell, int z) {
    if (z < cell.z) {
      final up = cell.z - z;
      return {
        'startX': (cell.x - 1) >> up,
        'startY': (cell.y - 1) >> up,
        'endX': (cell.x + 1) >> up,
        'endY': (cell.y + 1) >> up,
      };
    }
    final n = 1 << (z - cell.z), more = z > 11 ? 0 : 1;
    return {
      'startX': (cell.x - more) * n,
      'startY': (cell.y - more) * n,
      'endX': (cell.x + 1 + more) * n - 1,
      'endY': (cell.y + 1 + more) * n - 1,
    };
  }

  static final Uint8List flatMesh = inventedMesh(
    const GroundTileId(13, 426 * 16, 384 * 16),
    (_, _) => 0,
  );
}

/// The ground tile [id] of [height], which is asked in radians, not
/// compressed. With [whole] at every point there is; else with as few
/// triangles as the app itself would take.
Uint8List inventedMesh(
  GroundTileId id,
  double Function(double longitude, double latitude) height, {
  bool whole = false,
}) {
  final grid = GroundGrid(id);
  const n = GroundGrid.paddedSize, size = GroundGrid.size;
  final heights = Float32List(n * n);
  for (var row = 0; row < n; row++) {
    for (var col = 0; col < n; col++) {
      heights[row * n + col] = height(
        grid.longitudes[col],
        grid.latitudes[row],
      );
    }
  }
  final triangles = !whole
      ? TerrainMesher().mesh(id.z, heights)
      : Uint16List.fromList([
          for (var row = 0; row < size - 1; row++)
            for (var col = 0; col < size - 1; col++) ...[
              row * size + col,
              (row + 1) * size + col,
              row * size + col + 1,
              row * size + col + 1,
              (row + 1) * size + col,
              (row + 1) * size + col + 1,
            ],
        ]);
  return QuantizedMeshWriter().write(grid, heights, triangles);
}

/// Invented hills some kilometres wide, the same at every level.
double inventedHills(double longitude, double latitude) =>
    700 +
    400 * math.sin(3000 * longitude) * math.cos(2500 * latitude) +
    60 * math.sin(21000 * longitude + 1) * math.sin(17000 * latitude);

/// A real server on this machine's loopback, for what only the platform's own
/// client does. Packs the tiles when [packed].
Future<HttpServer> serveGround(
  FakeServerGround ground, {
  required bool packed,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final answer = ground.usual(request.uri);
    final response = request.response..statusCode = answer.statusCode;
    if (packed && answer.statusCode == 200) {
      response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
      response.add(gzip.encode(answer.bodyBytes));
    } else {
      response.add(answer.bodyBytes);
    }
    await response.close();
  });
  return server;
}

/// The square beside [cell].
GroundTileId eastOf(GroundTileId cell) =>
    GroundTileId(cell.z, (cell.x + 1) % TerrainGrid.columns, cell.y);
