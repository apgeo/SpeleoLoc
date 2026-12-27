import 'dart:async';

import 'package:speleoloc/services/terrain/areas/download_cancel.dart';
import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/server_ground_downloader.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_download_problem.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// A downloader of server ground that fetches nothing and ends when the test
/// says so.
class FakeServerGroundDownloader implements ServerGroundDownloader {
  /// What each ground has, by its id; everything for one not named here.
  final Map<String, Set<GroundTileId>> tiles = {};

  final List<
    ({ServerGround ground, GroundTileId cell, Set<TerrainAreaKey> replaced})
  >
  begun = [];
  late Completer<void> _current;
  Future<void> Function()? _mayFetch;

  /// Asks whether more may be fetched, as before a tile. A no ends it.
  Future<void> fetch() async {
    try {
      await _mayFetch?.call();
    } on TerrainDownloadException catch (e) {
      _current.completeError(e);
    }
  }

  void finish() => _current.complete();

  void fail(TerrainDownloadProblem problem) =>
      _current.completeError(TerrainDownloadException(problem));

  @override
  Future<Set<GroundTileId>> covered(
    ServerGround ground,
    Set<GroundTileId> cells,
    DownloadCancel cancel,
  ) async => switch (tiles[ground.origin.groundId]) {
    null => cells,
    final has => cells.intersection(has),
  };

  @override
  Future<void> download(
    ServerGround ground,
    GroundTileId cell, {
    Set<TerrainAreaKey> replaced = const {},
    required DownloadCancel cancel,
    Future<void> Function()? mayFetch,
    void Function(int done, int total)? onProgress,
  }) {
    begun.add((ground: ground, cell: cell, replaced: replaced));
    final current = _current = Completer<void>();
    _mayFetch = mayFetch;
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
