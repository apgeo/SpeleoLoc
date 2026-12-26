import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/isolate_worker.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_sizes.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_credits.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/areas/terrain_http.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/convert/area_converter.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/clock.dart';
import 'package:sqlite3/sqlite3.dart';

/// Makes one area, or the finer ground of a part of one: fetches its heights and credits, converts them and puts
/// the finished file in the store.
class TerrainAreaDownloader {
  TerrainAreaDownloader({
    required TerrainAreaStore store,
    required TerrainHttp http,
    required Future<int?> Function() freeBytes,
    AreaConverter converter = const AreaConverter(),
    Clock clock = const SystemClock(),
  }) : _store = store,
       _http = http,
       _credits = TerrainCredits(http),
       _freeBytes = freeBytes,
       _converter = converter,
       _clock = clock;

  final TerrainAreaStore _store;
  final TerrainHttp _http;
  final TerrainCredits _credits;
  final Future<int?> Function() _freeBytes;
  final AreaConverter _converter;
  final Clock _clock;

  static final _log = AppLogger.of('TerrainAreaDownloader');

  /// Completes once the area is on the phone, or throws a
  /// [TerrainDownloadException]. An area being replaced stays as it is until
  /// the new one is whole. What was fetched before a failure, or before
  /// [cancel], is used by the next attempt.
  ///
  /// With [part] it is the finer ground of that part of [cell]. False when
  /// the source has none there, which is then kept in the store as well.
  ///
  /// [mayFetch] is asked now and then before tiles are fetched, so that never
  /// more than about a megabyte comes after its answer has changed. It says no
  /// by throwing, which ends the download like any other failure.
  Future<bool> download(
    GroundTileId cell, {
    FineGroundPart? part,
    required DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  }) async {
    final plan = part == null
        ? TerrainAreaPlan(cell)
        : TerrainAreaPlan.fine(part);
    final key = TerrainAreaKey(
      sourceId: TerrainSource.id,
      fullLevel: plan.fullLevel,
      cell: cell,
      part: part,
    );
    final size = part == null
        ? TerrainAreaSizes.cell
        : TerrainAreaSizes.ofPart(part);
    try {
      final free = await _freeBytes();
      if (free != null && free < size.neededBytes) {
        throw const TerrainDownloadException(TerrainDownloadProblem.diskFull);
      }
      final draft = await _store.beginDraft(key);
      try {
        return await _make(draft, plan, cancel, mayFetch, onProgress);
      } finally {
        await draft.end();
      }
    } on TerrainDownloadException {
      rethrow;
    } on SqliteException catch (e) {
      throw TerrainDownloadException(
        e.resultCode == _sqliteFull
            ? TerrainDownloadProblem.diskFull
            : TerrainDownloadProblem.storage,
        e,
      );
    } on FileSystemException catch (e) {
      throw TerrainDownloadException(
        e.osError?.errorCode == _noSpaceLeft
            ? TerrainDownloadProblem.diskFull
            : TerrainDownloadProblem.storage,
        e,
      );
    }
  }

  /// How many tiles may be fetched on one answer. Asking costs a call to the
  /// platform and a look into the database.
  static const int _tilesPerAnswer = 8;

  static const int _sqliteFull = 13;

  /// The same number on Android, iOS and Linux.
  static const int _noSpaceLeft = 28;

  Future<bool> _make(
    TerrainAreaDraft draft,
    TerrainAreaPlan plan,
    DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  ) async {
    final credits = await _credits.of(plan.cell, cancel);
    final file = await _createFile(draft.areaPath);
    final ({int ground, int pictures}) counts;
    try {
      counts = await _convert(draft, plan, file, cancel, mayFetch, onProgress);
      await _finish(
        file,
        draft.key,
        TerrainAreaInfo(
          created: _clock.now(),
          credits: credits,
          groundTiles: counts.ground,
          pictureTiles: counts.pictures,
        ),
      );
    } finally {
      await file.close();
    }
    if (!await draft.publish(cancel)) {
      throw TerrainDownloadException(
        cancel.isCancelled
            ? TerrainDownloadProblem.cancelled
            : TerrainDownloadProblem.storage,
      );
    }
    return counts.ground > 0;
  }

  /// Writes each tile as it comes: until written it waits in memory.
  Future<({int ground, int pictures})> _convert(
    TerrainAreaDraft draft,
    TerrainAreaPlan plan,
    IsolateWorker<TerrainAreaFile> file,
    DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  ) async {
    var ground = 0, pictures = 0, fetched = 0;
    Future<void> beforeFetch() async {
      if (++fetched % _tilesPerAnswer == 0) await mayFetch?.call();
    }

    final over = Completer<void>();
    void fail(Object error, [StackTrace? stack]) {
      if (!over.isCompleted) over.completeError(error, stack);
    }

    // Ends the other requests under way too, once one has failed.
    final requests = DownloadCancel();
    unawaited(
      cancel.whenCancelled.then((_) {
        requests.cancel();
        fail(const TerrainDownloadException(TerrainDownloadProblem.cancelled));
      }),
    );
    // Whether the source has a tile of the plan's coarsest zoom, by tile.
    final coarsest = plan.sources.first.z;
    final exists = <SourceTileId, Future<bool>>{};
    Future<Uint8List?> height(SourceTileId id) async {
      // Finer ground that is not known at one zoom is not known below it, so
      // the service is not asked for each of the many tiles there.
      if (plan.part != null && id.z > coarsest) {
        final above = exists[SourceTileId(id.z - 1, id.x >> 1, id.y >> 1)];
        if (above != null && !await above) return null;
      }
      return _height(draft, id, requests, beforeFetch);
    }

    late final StreamSubscription<ConvertedTile> tiles;
    tiles = _converter
        .convert(plan, (id) {
          final loading = height(id);
          if (id.z == coarsest) {
            // A failure is told by the load itself.
            exists[id] = loading.then((b) => b != null, onError: (_) => true);
          }
          return loading;
        }, onProgress: onProgress)
        .listen(
          (tile) {
            tile is ConvertedGround ? ground++ : pictures++;
            // Held until written, which also keeps the end from being
            // reached before the last tile is in the file.
            tiles.pause(_add(file, tile).catchError(fail));
          },
          // What the conversion itself could not read reaches us as this.
          onError: (Object e, StackTrace stack) => fail(
            e is RemoteError
                ? TerrainDownloadException(TerrainDownloadProblem.damaged, e)
                : e,
            stack,
          ),
          onDone: () {
            if (!over.isCompleted) over.complete();
          },
          cancelOnError: true,
        );
    try {
      await over.future;
    } on TerrainDownloadException catch (e) {
      // It does not say which tile it was, so all are fetched again.
      if (e.problem == TerrainDownloadProblem.damaged) {
        // First, so that none of the requests under way adds another.
        requests.cancel();
        await draft.discardTiles();
      }
      rethrow;
    } finally {
      requests.cancel();
      await tiles.cancel();
    }
    _log.fine('converted $ground ground tiles and $pictures pictures');
    return (ground: ground, pictures: pictures);
  }

  Future<Uint8List?> _height(
    TerrainAreaDraft draft,
    SourceTileId id,
    DownloadCancel cancel,
    Future<void> Function() beforeFetch,
  ) async {
    final kept = await draft.tiles.read(id);
    if (kept.held) return kept.bytes;
    await beforeFetch();
    final bytes = await _http.get(TerrainSource.tile(id), cancel);
    // The conversion takes a missing tile for sea. The tile of the whole
    // world is never missing, so then it is the service that has gone; and
    // a Wi-Fi that wants a login answers everything with its own page.
    if (bytes == null ? id.z == 0 : !_isPicture(bytes)) {
      throw const TerrainDownloadException(
        TerrainDownloadProblem.service,
        'no height tile',
      );
    }
    if (!cancel.isCancelled) await draft.tiles.write(id, bytes);
    return bytes;
  }

  static bool _isPicture(Uint8List bytes) {
    bool at(int offset, String text) =>
        bytes.length >= offset + text.length &&
        String.fromCharCodes(bytes, offset, offset + text.length) == text;
    return at(0, 'RIFF') && at(8, 'WEBP') || at(1, 'PNG');
  }

  // Static, so that a job sent to the worker takes nothing else along.

  static Future<IsolateWorker<TerrainAreaFile>> _createFile(String path) =>
      IsolateWorker.start(
        () => TerrainAreaFile.create(path),
        (file) => file.close(),
        name: 'terrain area',
      );

  static Future<void> _add(
    IsolateWorker<TerrainAreaFile> file,
    ConvertedTile tile,
  ) => file.run(_adding(tile));

  static void Function(TerrainAreaFile) _adding(ConvertedTile tile) =>
      (file) => file.add(tile);

  static Future<void> _finish(
    IsolateWorker<TerrainAreaFile> file,
    TerrainAreaKey key,
    TerrainAreaInfo info,
  ) => file.run(_finishing(key, info));

  static void Function(TerrainAreaFile) _finishing(
    TerrainAreaKey key,
    TerrainAreaInfo info,
  ) =>
      (file) => file.finish(key, info);
}
