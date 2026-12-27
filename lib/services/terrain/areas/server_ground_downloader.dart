import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/ground_manifest.dart';
import 'package:speleoloc/services/terrain/areas/isolate_worker.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/source_tile_cache.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_making.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/server_ground_conversion.dart';
import 'package:speleoloc/services/terrain/convert/server_ground_plan.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';

/// Makes one area out of the ready-made ground of a SilexGIS installation:
/// copies its tiles, draws the pictures from their heights and puts the
/// finished file in the store.
///
/// The tiles are plain files anyone may read. No credential is ever sent with
/// a request for one: their address may be on another host than the
/// installation.
class ServerGroundDownloader {
  /// [http] has to wait for a server that asks for a rest, and to stay on the
  /// host it is given.
  ServerGroundDownloader({
    required TerrainAreaStore store,
    required TerrainHttp http,
    required Future<int?> Function() freeBytes,
    Clock clock = const SystemClock(),
  }) : _making = TerrainAreaMaking(store: store, freeBytes: freeBytes),
       _store = store,
       _http = http,
       _clock = clock;

  final TerrainAreaMaking _making;
  final TerrainAreaStore _store;
  final TerrainHttp _http;
  final Clock _clock;

  static final _log = AppLogger.of('ServerGroundDownloader');

  /// As many as the server's makers call fine.
  static const int _parallel = 4;
  static const int _tilesPerAnswer = 8;

  /// Many times the largest tile there should be, and list of tiles.
  static const int _mostTileBytes = 2 * 1024 * 1024;
  static const int _mostManifestBytes = 8 * 1024 * 1024;

  /// Whether [ground] has any of [cell], and so could be downloaded there.
  /// Only the list of all its tiles is asked for, which tells the server
  /// nothing.
  Future<Set<GroundTileId>> covered(
    ServerGround ground,
    Set<GroundTileId> cells,
    DownloadCancel cancel,
  ) async {
    final bytes = await _manifest(ground, cancel);
    if (bytes == null) return const {};
    return _read(_coverage(bytes, cells));
  }

  /// Completes once the area is on the phone, or throws a
  /// [TerrainDownloadException]; for the rest it behaves as
  /// `TerrainAreaDownloader.download` does.
  ///
  /// The areas [replaced] go once the new one is there: copies of the same
  /// cell from ground its server no longer has.
  Future<void> download(
    ServerGround ground,
    GroundTileId cell, {
    Set<TerrainAreaKey> replaced = const {},
    required DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  }) async {
    final key = TerrainAreaKey(
      sourceId: ground.sourceId,
      fullLevel: TerrainAreaPlan.standardLevel,
      cell: cell,
    );
    await _making.run(
      key,
      neededBytes: TerrainAreaSizes.serverCell.neededBytes,
      make: (draft) async {
        try {
          await _make(draft, ground, cancel, mayFetch, onProgress);
        } on TerrainDownloadException catch (e) {
          // It is not known which tile is damaged, and those of ground that
          // is gone fit no other.
          if (e.problem == TerrainDownloadProblem.damaged ||
              e.problem == TerrainDownloadProblem.groundGone) {
            await draft.discardTiles();
          }
          rethrow;
        }
      },
    );
    for (final old in replaced) {
      if (old == key) continue;
      try {
        await _store.delete(old);
      } on FileSystemException catch (e, st) {
        // The new one is there, which is what was asked for.
        _log.warning('A replaced terrain area was not deleted', e, st);
      }
    }
  }

  Future<void> _make(
    TerrainAreaDraft draft,
    ServerGround ground,
    DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  ) async {
    final cell = draft.key.cell;
    final manifest = await _manifest(ground, cancel);
    if (manifest == null) throw _gone;
    final plan = await _read(_planning(manifest, cell));
    if (plan == null) throw _gone;

    final total = plan.fetched.length + plan.kept.length + plan.pictures.length;
    var done = 0;
    void step() => onProgress?.call(++done, total);

    final missed = await _fetchAll(
      draft.tiles,
      ground,
      plan,
      cancel,
      mayFetch,
      step,
    );
    // A tile that is named and not there is nothing unusual. But when the
    // whole ground is taken away meanwhile every tile is missing, and the
    // area would be made of what came before that.
    if (missed && await _manifest(ground, cancel) == null) throw _gone;

    final making = await _start(
      draft.areaPath,
      draft.tiles.folder.path,
      ground.heightOffsetM,
    );
    try {
      var tiles = 0, inCell = 0;
      for (final id in plan.kept) {
        _checkNot(cancel);
        if (await _addGround(making, id)) {
          tiles++;
          if (id.z >= TerrainAreaPlan.cellLevel && _isIn(cell, id)) inCell++;
        }
        step();
      }
      if (inCell == 0) throw _gone;
      for (final id in plan.pictures) {
        _checkNot(cancel);
        await _addPicture(making, id);
        step();
      }
      _log.fine('copied $tiles tiles, drew ${plan.pictures.length} pictures');
      await _finish(
        making,
        draft.key,
        TerrainAreaInfo(
          created: _clock.now(),
          credits: ground.credits,
          groundTiles: tiles,
          pictureTiles: plan.pictures.length,
          heightOffsetM: ground.heightOffsetM,
          origin: ground.origin,
        ),
      );
    } on FormatException catch (e) {
      throw TerrainDownloadException(TerrainDownloadProblem.damaged, e);
    } finally {
      await making.close();
    }
    await _making.publish(draft, cancel);
  }

  static const _gone = TerrainDownloadException(
    TerrainDownloadProblem.groundGone,
  );

  static void _checkNot(DownloadCancel cancel) {
    if (cancel.isCancelled) {
      throw const TerrainDownloadException(TerrainDownloadProblem.cancelled);
    }
  }

  static bool _isIn(GroundTileId cell, GroundTileId id) {
    final shift = id.z - cell.z;
    return id.x >> shift == cell.x && id.y >> shift == cell.y;
  }

  /// The `layer.json` of [ground], or null when it is gone.
  Future<Uint8List?> _manifest(
    ServerGround ground,
    DownloadCancel cancel,
  ) async {
    final answer = await _http.fetch(
      ground.address.resolve('layer.json'),
      cancel,
      mostBytes: _mostManifestBytes,
    );
    return answer == null ? null : _unpacked(answer, _mostManifestBytes);
  }

  /// Runs [read] on another isolate, on what may be megabytes from a server
  /// that need not mean well.
  static Future<T> _read<T>(T Function() read) async {
    try {
      return await Isolate.run(read);
    } on FormatException catch (e) {
      // Most often the page of a Wi-Fi that wants a login.
      throw TerrainDownloadException(TerrainDownloadProblem.service, e);
    }
  }

  // Static, so that a job sent to the isolate takes nothing else along.

  static Set<GroundTileId> Function() _coverage(
    Uint8List manifest,
    Set<GroundTileId> cells,
  ) =>
      () => cells.where(GroundManifest.parse(manifest).has).toSet();

  static ServerGroundPlan? Function() _planning(
    Uint8List manifest,
    GroundTileId cell,
  ) => () {
    final tiles = GroundManifest.parse(manifest);
    return tiles.has(cell) ? ServerGroundPlan(cell, has: tiles.has) : null;
  };

  /// Fetches what is not kept from an earlier attempt. Whether the source
  /// lacked a tile that was asked for now.
  Future<bool> _fetchAll(
    SourceTileCache tiles,
    ServerGround ground,
    ServerGroundPlan plan,
    DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function() step,
  ) async {
    final queue = [...plan.fetched];
    final queued = queue.toSet();
    var next = 0, fetched = 0;
    var missed = false;
    // Ends the other requests under way too, once one has failed.
    final requests = DownloadCancel();
    cancel.whenCancelled.then((_) => requests.cancel()).ignore();

    Future<bool> fetch(GroundTileId id) async {
      if (await tiles.hasGround(id) case final known?) return known;
      if (++fetched % _tilesPerAnswer == 0) await mayFetch?.call();
      final bytes = await _tile(ground, id, requests);
      missed |= bytes == null;
      _checkNot(requests);
      await tiles.writeGround(id, bytes);
      return bytes != null;
    }

    Future<void> work() async {
      while (next < queue.length) {
        final at = next++;
        final id = queue[at];
        _checkNot(requests);
        // The one above stands in for it, in the pictures as in the view.
        if (!await fetch(id) && id.z > 0 && queued.add(id.parent)) {
          queue.add(id.parent);
        }
        if (at < plan.fetched.length) step();
      }
    }

    TerrainDownloadException? cancelled;
    (Object, StackTrace)? failure;
    await Future.wait([
      for (var i = 0; i < _parallel; i++)
        work().catchError((Object e, StackTrace stack) {
          if (e is TerrainDownloadException &&
              e.problem == TerrainDownloadProblem.cancelled) {
            cancelled ??= e;
          } else {
            failure ??= (e, stack);
          }
          requests.cancel();
        }),
    ]);
    _checkNot(cancel);
    if (failure case (final error, final stack)?) {
      Error.throwWithStackTrace(error, stack);
    }
    if (cancelled case final e?) throw e;
    return missed;
  }

  Future<Uint8List?> _tile(
    ServerGround ground,
    GroundTileId id,
    DownloadCancel cancel,
  ) async {
    final answer = await _http.fetch(
      ground.address.resolve('${id.z}/${id.x}/${id.y}.terrain'),
      cancel,
      mostBytes: _mostTileBytes,
    );
    if (answer == null) return null;
    if (answer.body.isEmpty ||
        (answer.contentType?.startsWith('text/html') ?? false)) {
      throw const TerrainDownloadException(
        TerrainDownloadProblem.service,
        'no ground tile',
      );
    }
    return _unpacked(answer, _mostTileBytes);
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

  // Static, so that a job sent to the worker takes nothing else along.

  static Future<IsolateWorker<_Making>> _start(
    String path,
    String tilesFolder,
    double heightOffsetM,
  ) => IsolateWorker.start(
    () => (
      file: TerrainAreaFile.create(path),
      conversion: ServerGroundConversion(
        read: SourceTileCache(Directory(tilesFolder)).readGroundSync,
        heightOffsetM: heightOffsetM,
      ),
    ),
    (making) => making.file.close(),
    name: 'server ground',
  );

  /// False where the source has no such tile after all.
  static Future<bool> _addGround(
    IsolateWorker<_Making> making,
    GroundTileId id,
  ) => making.run(_addingGround(id));

  static bool Function(_Making) _addingGround(GroundTileId id) => (making) {
    final tile = making.conversion.ground(id);
    if (tile != null) making.file.add(tile);
    return tile != null;
  };

  static Future<void> _addPicture(
    IsolateWorker<_Making> making,
    SourceTileId id,
  ) => making.run(_addingPicture(id));

  static void Function(_Making) _addingPicture(SourceTileId id) =>
      (making) => making.file.add(making.conversion.picture(id));

  static Future<void> _finish(
    IsolateWorker<_Making> making,
    TerrainAreaKey key,
    TerrainAreaInfo info,
  ) => making.run(_finishing(key, info));

  static void Function(_Making) _finishing(
    TerrainAreaKey key,
    TerrainAreaInfo info,
  ) =>
      (making) => making.file.finish(key, info);
}

typedef _Making = ({TerrainAreaFile file, ServerGroundConversion conversion});

class _Bounded implements Sink<List<int>> {
  _Bounded(this._most);

  final int _most;
  final BytesBuilder bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > _most) {
      throw const FormatException('unpacks to far too much');
    }
    bytes.add(data);
  }

  @override
  void close() {}
}
