import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:speleoloc/services/terrain/areas/isolate_worker.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_file.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/areas/tile_ranges.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:sqlite3/sqlite3.dart';

/// The areas on this phone as one set of tiles, read on a worker isolate.
///
/// A picture of the moment it was opened: areas that come, go or are
/// replaced afterwards change nothing here. Whoever holds one listens to the
/// store's changes, opens another and closes this one, which otherwise keeps
/// the space of a deleted area in use.
class StoredTerrainTiles implements TerrainTileSource {
  StoredTerrainTiles._(
    this._worker,
    List<TerrainArea> areas,
    this.picturesToZoom,
  ) : setId = _setIdOf(areas),
      areas = [
        for (final cell in {for (final a in areas) a.key.cell})
          TerrainGrid.boundsOf(cell),
      ],
      credits = {for (final a in areas) ...a.info!.credits}.toList(),
      // The coarse pictures reach round the world, but only around the areas
      // are they worth drawing.
      pictureBounds = TerrainGrid.boundsAround([
        for (final a in areas) a.key.cell,
      ], margin: 1)!;

  /// Opens [areas], at least one, all of them usable and of one source.
  static Future<StoredTerrainTiles> open(List<TerrainArea> areas) async {
    final worker = await _openFiles([for (final a in areas) a.path]);
    try {
      final zoom = await worker.run(_picturesToZoom);
      return StoredTerrainTiles._(worker, areas, zoom);
    } catch (_) {
      await worker.close();
      rethrow;
    }
  }

  final IsolateWorker<List<TerrainAreaFile>> _worker;

  @override
  final String setId;
  @override
  final List<GeoBounds> areas;
  @override
  final List<GroundCredit> credits;
  @override
  final int picturesToZoom;
  @override
  final GeoBounds pictureBounds;

  @override
  Future<List<List<GroundTileRange>>> groundAvailable() =>
      _worker.run(_available);

  /// Null once closed.
  @override
  Future<Uint8List?> ground(GroundTileId id) async =>
      _worker.isClosed ? null : _ground(_worker, id);

  /// Null once closed.
  @override
  Future<Uint8List?> picture(SourceTileId id) async =>
      _worker.isClosed ? null : _picture(_worker, id);

  Future<void> close() => _worker.close();

  static String _setIdOf(List<TerrainArea> areas) {
    final names = [
      for (final a in areas)
        '${a.key.fileName} ${a.info!.created.microsecondsSinceEpoch}',
    ]..sort();
    return sha256
        .convert(utf8.encode(names.join('\n')))
        .toString()
        .substring(0, 16);
  }

  // Static, so that a job sent to the worker takes nothing else along.

  static Future<IsolateWorker<List<TerrainAreaFile>>> _openFiles(
    List<String> paths,
  ) => IsolateWorker.start(
    () {
      final files = <TerrainAreaFile>[];
      try {
        for (final path in paths) {
          files.add(TerrainAreaFile.open(path));
        }
      } catch (_) {
        _closeAll(files);
        rethrow;
      }
      return files;
    },
    _closeAll,
    name: 'terrain areas',
  );

  static void _closeAll(List<TerrainAreaFile> files) {
    for (final file in files) {
      file.close();
    }
  }

  static int _picturesToZoom(List<TerrainAreaFile> files) =>
      files.map((f) => f.picturesToZoom).reduce(math.max);

  static List<List<GroundTileRange>> _available(List<TerrainAreaFile> files) =>
      TileRanges.of({for (final file in files) ...file.groundTiles()});

  static Future<Uint8List?> _ground(
    IsolateWorker<List<TerrainAreaFile>> worker,
    GroundTileId id,
  ) => _run(worker, _groundJob(id));

  static Uint8List? Function(List<TerrainAreaFile>) _groundJob(
    GroundTileId id,
  ) =>
      (files) => _first(files, (file) => file.ground(id));

  static Future<Uint8List?> _picture(
    IsolateWorker<List<TerrainAreaFile>> worker,
    SourceTileId id,
  ) => _run(worker, _pictureJob(id));

  static Uint8List? Function(List<TerrainAreaFile>) _pictureJob(
    SourceTileId id,
  ) =>
      (files) => _first(files, (file) => file.picture(id));

  static Future<Uint8List?> _run(
    IsolateWorker<List<TerrainAreaFile>> worker,
    Uint8List? Function(List<TerrainAreaFile>) job,
  ) => worker.run(job);

  /// Areas share the tiles above their cells, and any copy will do. So one
  /// that cannot be read is passed over for the next.
  static Uint8List? _first(
    List<TerrainAreaFile> files,
    Uint8List? Function(TerrainAreaFile file) read,
  ) {
    for (final file in files) {
      try {
        final bytes = read(file);
        if (bytes != null) return bytes;
      } on SqliteException {
        continue;
      }
    }
    return null;
  }
}
