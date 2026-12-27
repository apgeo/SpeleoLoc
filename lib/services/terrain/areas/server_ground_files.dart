import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Fetches the files of ready-made ground, unpacked and never larger than
/// they can honestly be.
///
/// They are plain files anyone may read. No credential is ever sent with a
/// request for one: their address may be on another host than the
/// installation.
class ServerGroundFiles {
  /// [http] has to stay on the host it is given.
  const ServerGroundFiles(this._http);

  final TerrainHttp _http;

  /// Many times the largest tile there should be, and list of tiles.
  static const int _mostTileBytes = 2 * 1024 * 1024;
  static const int mostManifestBytes = 8 * 1024 * 1024;

  /// Kept in the place of a tile that came and cannot be one. No reader takes
  /// it for ground, and it is not empty, which would stand for a tile that the
  /// source does not have.
  static final Uint8List unusable = Uint8List(1);

  /// The `layer.json` of [ground], or null when it is gone. One larger than
  /// [mostBytes] is faulty. With [once] it is asked for a single time.
  Future<Uint8List?> manifest(
    ServerGround ground,
    DownloadCancel cancel, {
    int mostBytes = mostManifestBytes,
    bool once = false,
  }) async {
    final answer = await _http.fetch(
      ground.address.resolve('layer.json'),
      cancel,
      mostBytes: mostBytes,
      once: once,
    );
    return answer == null ? null : _unpacked(answer, mostBytes);
  }

  /// The tile [id], or null when the source does not have it; [unusable] for
  /// one that no reader would take. `cost` is what it weighed, on the way or
  /// unpacked, whichever is more.
  Future<({Uint8List bytes, int cost})?> tile(
    ServerGround ground,
    GroundTileId id,
    DownloadCancel cancel,
  ) async {
    final TerrainAnswer? answer;
    try {
      answer = await _http.fetch(
        ground.address.resolve('${id.z}/${id.x}/${id.y}.terrain'),
        cancel,
        mostBytes: _mostTileBytes,
      );
    } on TerrainDownloadException catch (e) {
      if (e.problem != TerrainDownloadProblem.faulty) rethrow;
      return (bytes: unusable, cost: _mostTileBytes);
    }
    if (answer == null) return null;
    if (answer.contentType?.startsWith('text/html') ?? false) {
      throw const TerrainDownloadException(
        TerrainDownloadProblem.service,
        'no ground tile',
      );
    }
    final came = answer.body.length;
    try {
      final bytes = await _unpacked(answer, _mostTileBytes);
      return (
        bytes: bytes.isEmpty ? unusable : bytes,
        cost: math.max(came, bytes.length),
      );
    } on TerrainDownloadException {
      return (bytes: unusable, cost: came);
    }
  }

  /// The platform's client unpacks a body by itself and still passes on that
  /// it was packed. So the body is looked at too, but only where the server
  /// says so: a tile may begin with any bytes.
  static Future<Uint8List> _unpacked(TerrainAnswer answer, int most) async {
    final body = answer.body;
    if (answer.encoding != 'gzip' ||
        body.length < 3 ||
        body[0] != 0x1f ||
        body[1] != 0x8b ||
        body[2] != 8) {
      return body;
    }
    try {
      return await Isolate.run(() => _gunzip(body, most));
    } on FormatException catch (e) {
      throw TerrainDownloadException(TerrainDownloadProblem.damaged, e);
    }
  }

  /// Stops at [most] bytes, whatever the few that came would unpack to.
  static Uint8List _gunzip(Uint8List body, int most) {
    final out = _Bounded(most);
    final unpack = gzip.decoder.startChunkedConversion(out);
    const piece = 16 * 1024;
    for (var at = 0; at < body.length; at += piece) {
      unpack.add(
        Uint8List.sublistView(body, at, math.min(at + piece, body.length)),
      );
    }
    unpack.close();
    return out.bytes.takeBytes();
  }
}

class _Bounded implements Sink<List<int>> {
  _Bounded(this._most);

  final int _most;
  final BytesBuilder bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > _most) {
      throw const TerrainDownloadException(
        TerrainDownloadProblem.faulty,
        'unpacks to far too much',
      );
    }
    bytes.add(data);
  }

  @override
  void close() {}
}
