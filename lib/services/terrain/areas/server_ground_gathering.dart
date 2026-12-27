import 'dart:io';
import 'dart:isolate';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_files.dart';
import 'package:speleoloc/services/terrain/areas/source_tile_cache.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Brings together the tiles of ready-made ground that one area is made from,
/// each of them there and readable, or known not to be.
class ServerGroundGathering {
  ServerGroundGathering({
    required ServerGroundFiles files,
    required SourceTileCache tiles,
    required ServerGround ground,
    required DownloadCancel cancel,
    Future<void> Function()? mayFetch,
  }) : _files = files,
       _tiles = tiles,
       _ground = ground,
       _cancel = cancel,
       _mayFetch = mayFetch;

  final ServerGroundFiles _files;
  final SourceTileCache _tiles;
  final ServerGround _ground;
  final DownloadCancel _cancel;
  final Future<void> Function()? _mayFetch;

  /// As many as the server's makers call fine.
  static const int _parallel = 4;
  static const int _tilesPerAnswer = 8;

  /// So many tiles that cannot be read are left out of an area. With more the
  /// ground would be full of coarse patches and still pass for good.
  static const int mostLeftOut = 5;

  /// Whether the source has a tile, for those known by now.
  final Map<GroundTileId, bool> _has = {};
  int _bytes = 0, _fetched = 0;

  /// Fetches those of [wanted] that are not kept from an earlier attempt, and
  /// for one the source turns out not to have the tile above, which stands in
  /// for it. [step] is called once for each of [wanted].
  ///
  /// A tile that cannot be read is fetched once more, for it may have been
  /// damaged on the way. If it still cannot, it is left out like one that is
  /// not there.
  Future<void> run(List<GroundTileId> wanted, void Function() step) async {
    final read = <GroundTileId>{}, refused = <GroundTileId>{};
    var leftOut = 0;
    while (true) {
      final all = await _fetchAll(wanted, refused.isEmpty ? step : null);
      final bad = await _unreadable([
        for (final id in all)
          if (_has[id]! && read.add(id)) id,
      ]);
      if (bad.isEmpty) return;
      read.removeAll(bad);
      for (final id in bad) {
        if (refused.add(id)) {
          _has.remove(id);
          await _tiles.forgetGround(id);
          continue;
        }
        if (++leftOut > mostLeftOut) {
          throw const TerrainDownloadException(
            TerrainDownloadProblem.faulty,
            'too many tiles cannot be read',
          );
        }
        _has[id] = false;
        await _tiles.writeGround(id, null);
      }
    }
  }

  /// Those of [ids] whose file is no ground, a few at a time so that a cancel
  /// is not kept waiting.
  Future<List<GroundTileId>> _unreadable(List<GroundTileId> ids) async {
    const few = 64;
    final bad = <GroundTileId>[];
    for (var at = 0; at < ids.length; at += few) {
      _checkNot(_cancel);
      bad.addAll(
        await Isolate.run(
          _reading(_tiles.folder.path, ids.skip(at).take(few).toList()),
        ),
      );
    }
    return bad;
  }

  // Static, so that a job sent to the isolate takes nothing else along.
  static List<GroundTileId> Function() _reading(
    String folder,
    List<GroundTileId> ids,
  ) => () {
    final tiles = SourceTileCache(Directory(folder));
    return [
      for (final id in ids)
        if (tiles.readGroundSync(id) case final bytes?
            when !QuantizedMesh.canRead(bytes))
          id,
    ];
  };

  /// Every tile looked at, those above missing ones included.
  Future<Set<GroundTileId>> _fetchAll(
    List<GroundTileId> wanted,
    void Function()? step,
  ) async {
    final queue = [...wanted];
    final queued = queue.toSet();
    var next = 0;
    // Ends the other requests under way too, once one has failed.
    final requests = DownloadCancel();
    _cancel.whenCancelled.then((_) => requests.cancel()).ignore();

    Future<void> work() async {
      while (next < queue.length) {
        final at = next++;
        final id = queue[at];
        _checkNot(requests);
        final has = _has[id] ??= await _fetch(id, requests);
        // The one above stands in for it, in the pictures as in the view.
        if (!has && id.z > 0 && queued.add(id.parent)) queue.add(id.parent);
        if (at < wanted.length) step?.call();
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
    _checkNot(_cancel);
    if (failure case (final error, final stack)?) {
      Error.throwWithStackTrace(error, stack);
    }
    if (cancelled case final e?) throw e;
    return queued;
  }

  /// Whether the source has [id], which is kept then.
  Future<bool> _fetch(GroundTileId id, DownloadCancel requests) async {
    if (await _tiles.groundSize(id) case final size?) {
      _weigh(size);
      return size > 0;
    }
    if (++_fetched % _tilesPerAnswer == 0) await _mayFetch?.call();
    final tile = await _files.tile(_ground, id, requests);
    _weigh(tile?.cost ?? 0);
    _checkNot(requests);
    await _tiles.writeGround(id, tile?.bytes);
    return tile != null;
  }

  /// Each tile may be large, but not all of them: the caver was told what a
  /// square takes.
  void _weigh(int bytes) {
    _bytes += bytes;
    if (_bytes > TerrainAreaSizes.mostServerCellBytes) {
      throw const TerrainDownloadException(
        TerrainDownloadProblem.faulty,
        'the square is far too large',
      );
    }
  }

  static void _checkNot(DownloadCancel cancel) {
    if (cancel.isCancelled) {
      throw const TerrainDownloadException(TerrainDownloadProblem.cancelled);
    }
  }
}
