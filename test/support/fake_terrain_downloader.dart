import 'dart:async';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// A downloader that fetches nothing and ends when the test says so.
class FakeTerrainDownloader implements TerrainAreaDownloader {
  final List<GroundTileId> begun = [];
  late Completer<void> _current;
  late void Function(int done, int total) _onProgress;

  void progress(int done, int total) => _onProgress(done, total);

  void finish() => _current.complete();

  void fail(TerrainDownloadProblem problem) =>
      _current.completeError(TerrainDownloadException(problem));

  @override
  Future<void> download(
    GroundTileId cell, {
    required DownloadCancel cancel,
    void Function(int done, int total)? onProgress,
  }) {
    begun.add(cell);
    final current = _current = Completer<void>();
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
