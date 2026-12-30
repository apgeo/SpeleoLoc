import 'dart:async';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// A downloader that fetches nothing and ends when the test says so.
class FakeTerrainDownloader implements TerrainAreaDownloader {
  final List<GroundTileId> begun = [];

  /// By place in [begun]: the part whose finer ground was asked for.
  final List<FineGroundPart?> parts = [];
  late Completer<bool> _current;
  late void Function(int done, int total) _onProgress;
  Future<void> Function()? _mayFetch;

  void progress(int done, int total) => _onProgress(done, total);

  /// Asks whether more may be fetched, as before a tile. A no ends it.
  Future<void> fetch() async {
    try {
      await _mayFetch?.call();
    } on TerrainDownloadException catch (e) {
      _current.completeError(e);
    }
  }

  void finish({bool found = true}) => _current.complete(found);

  void fail(TerrainDownloadProblem problem) =>
      _current.completeError(TerrainDownloadException(problem));

  @override
  Future<bool> download(
    GroundTileId cell, {
    FineGroundPart? part,
    required DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  }) {
    begun.add(cell);
    parts.add(part);
    final current = _current = Completer<bool>();
    _mayFetch = mayFetch;
    _onProgress = onProgress ?? (_, _) {};
    unawaited(
      cancel.whenCancelled.then((_) {
        if (!current.isCompleted) {
          current.completeError(
            const TerrainDownloadException(TerrainDownloadProblem.cancelled),
          );
        }
      }),
    );
    return current.future;
  }
}
