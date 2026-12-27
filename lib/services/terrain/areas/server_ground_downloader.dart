import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/ground_detail.dart';
import 'package:speleoloc/services/terrain/areas/ground_manifest.dart';
import 'package:speleoloc/services/terrain/areas/isolate_worker.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_files.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_gathering.dart';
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
class ServerGroundDownloader {
  /// [http] has to wait for a server that asks for a rest, and to stay on the
  /// host it is given.
  ServerGroundDownloader({
    required TerrainAreaStore store,
    required TerrainHttp http,
    required Future<int?> Function() freeBytes,
    Clock clock = const SystemClock(),
    Duration patience = const Duration(seconds: 10),
  }) : _making = TerrainAreaMaking(store: store, freeBytes: freeBytes),
       _store = store,
       _files = ServerGroundFiles(http),
       _clock = clock,
       _patience = patience;

  final TerrainAreaMaking _making;
  final TerrainAreaStore _store;
  final ServerGroundFiles _files;
  final Clock _clock;

  /// How long [covered] may take. A caver waits for it.
  final Duration _patience;

  static final _log = AppLogger.of('ServerGroundDownloader');

  /// Those of [cells] that [ground] has any of, and that could so be
  /// downloaded. Only the list of all its tiles is asked for, which does not
  /// tell its host which squares are wanted.
  ///
  /// It is asked for once and soon given up, for there is other ground to be
  /// had. A list larger than [mostBytes] is faulty.
  Future<Set<GroundTileId>> covered(
    ServerGround ground,
    Set<GroundTileId> cells,
    DownloadCancel cancel, {
    int mostBytes = ServerGroundFiles.mostManifestBytes,
  }) async {
    final asking = DownloadCancel();
    cancel.whenCancelled.then((_) => asking.cancel()).ignore();
    try {
      final bytes = await _files
          .manifest(ground, asking, mostBytes: mostBytes, once: true)
          .timeout(_patience);
      return bytes == null ? const {} : await _read(_coverage(bytes, cells));
    } on TimeoutException catch (e) {
      throw TerrainDownloadException(TerrainDownloadProblem.offline, e);
    } finally {
      // Hangs up on a host that is still at it.
      asking.cancel();
    }
  }

  /// Completes once the area is on the phone, or throws a
  /// [TerrainDownloadException]; for the rest it behaves as
  /// `TerrainAreaDownloader.download` does.
  ///
  /// A copy of the same ground that is clearly better stays, and the download
  /// fails: the server may have lost tiles it still names. The areas
  /// [replaced], copies of the same cell from earlier versions of the ground,
  /// go once the new one is there, unless they are clearly better.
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
    late final GroundDetail made;
    await _making.run(
      key,
      neededBytes: TerrainAreaSizes.serverCell.neededBytes,
      make: (draft) async {
        try {
          made = await _make(draft, ground, cancel, mayFetch, onProgress);
        } on TerrainDownloadException catch (e) {
          // Going on from there would only end the same way. Tiles of ground
          // that is gone fit no other, and those once missing may be back.
          if (const {
            TerrainDownloadProblem.faulty,
            TerrainDownloadProblem.lessThanKept,
            TerrainDownloadProblem.groundGone,
          }.contains(e.problem)) {
            await draft.discardTiles();
          }
          rethrow;
        }
      },
    );
    for (final old in replaced) {
      if (old == key) continue;
      try {
        final had = await _store.detailOf(old);
        if (had?.isClearlyBetterThan(made) ?? false) continue;
        await _store.delete(old);
      } on FileSystemException catch (e, st) {
        // The new one is there, which is what was asked for.
        _log.warning('A replaced terrain area was not deleted', e, st);
      }
    }
  }

  Future<GroundDetail> _make(
    TerrainAreaDraft draft,
    ServerGround ground,
    DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  ) async {
    final cell = draft.key.cell;
    final manifest = await _files.manifest(ground, cancel);
    if (manifest == null) throw _gone;
    final plan = await _read(_planning(manifest, cell));
    if (plan == null) throw _gone;

    final total = plan.fetched.length + plan.kept.length + plan.pictures.length;
    var done = 0;
    void step() => onProgress?.call(++done, total);

    await draft.tiles.belongTo(manifest);
    await ServerGroundGathering(
      files: _files,
      tiles: draft.tiles,
      ground: ground,
      cancel: cancel,
      mayFetch: mayFetch,
    ).run(plan.fetched, step);
    // Taken away or made again meanwhile, some of its tiles are missing or of
    // the new ground, and nothing says which. A single tile that is named and
    // not there is nothing unusual.
    final now = await _files.manifest(ground, cancel);
    if (now == null || !const ListEquality<int>().equals(now, manifest)) {
      throw _gone;
    }

    final making = await _start(
      draft.areaPath,
      draft.tiles.folder.path,
      ground.heightOffsetM,
    );
    final GroundDetail made;
    try {
      var tiles = 0, inCell = 0, level = 0;
      for (final id in plan.kept) {
        _checkNot(cancel);
        if (await _addGround(making, id)) {
          tiles++;
          if (id.z >= TerrainAreaPlan.cellLevel && _isIn(cell, id)) {
            inCell++;
            level = math.max(level, id.z);
          }
        }
        step();
      }
      if (inCell == 0) throw _gone;
      made = GroundDetail(tiles: inCell, level: level);
      final held = await _store.detailOf(draft.key);
      if (held != null && held.isClearlyBetterThan(made)) {
        throw TerrainDownloadException(
          TerrainDownloadProblem.lessThanKept,
          '$made, and $held on the phone',
        );
      }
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
      // Every tile could be read, and together they still make no picture.
      throw TerrainDownloadException(TerrainDownloadProblem.faulty, e);
    } finally {
      await making.close();
    }
    await _making.publish(draft, cancel);
    return made;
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
