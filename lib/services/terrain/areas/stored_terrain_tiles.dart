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
    this._onDamaged,
  ) : _byPath = {
        for (final a in areas)
          if (!a.info!.damaged) a.path: a,
      },
      setId = _setIdOf(areas),
      areas = [
        for (final a in areas)
          if (a.key.part == null) TerrainGrid.boundsOf(a.key.cell),
      ],
      credits = {for (final a in areas) ...a.info!.credits}.toList(),
      sourceId = areas.first.key.sourceId,
      // They differ only when an administrator put the number right for the
      // same tiles, and then the last one told is the right one.
      heightOffsetM = areas
          .map((a) => a.info!)
          .reduce((a, b) => b.created.isAfter(a.created) ? b : a)
          .heightOffsetM,
      // The coarse pictures reach round the world, but only around the areas
      // are they worth drawing.
      pictureBounds = TerrainGrid.boundsAround([
        for (final a in areas) a.key.cell,
      ], margin: 1)!;

  /// Opens [areas], all of them usable and of one source. One that cannot be
  /// read after all is left out; null when no cell's ground is left.
  ///
  /// [onDamaged] is called, once each, for areas not known to be damaged that
  /// turn out to be when a tile is read. Their other tiles are still served.
  static Future<StoredTerrainTiles?> open(
    List<TerrainArea> areas, {
    required void Function(TerrainArea area) onDamaged,
  }) async {
    final worker = await _openFiles([for (final a in areas) a.path]);
    try {
      final opened = await worker.run(_paths);
      if (!areas.any((a) => a.isUsableCell && opened.contains(a.path))) {
        await worker.close();
        return null;
      }
      return StoredTerrainTiles._(
        worker,
        [
          for (final a in areas)
            if (opened.contains(a.path)) a,
        ],
        await worker.run(_picturesToZoom),
        onDamaged,
      );
    } catch (_) {
      await worker.close();
      rethrow;
    }
  }

  final IsolateWorker<List<TerrainAreaFile>> _worker;
  final void Function(TerrainArea area) _onDamaged;

  /// The areas not known to be damaged.
  final Map<String, TerrainArea> _byPath;

  @override
  final String setId;

  /// The source of all of it, as `TerrainAreaKey` names it.
  final String sourceId;
  @override
  final double heightOffsetM;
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
      _worker.isClosed ? null : _told(await _ground(_worker, id));

  /// Null once closed.
  @override
  Future<Uint8List?> picture(SourceTileId id) async =>
      _worker.isClosed ? null : _told(await _picture(_worker, id));

  Uint8List? _told(_Found found) {
    for (final path in found.damaged) {
      if (_byPath.remove(path) case final area?) _onDamaged(area);
    }
    return found.bytes;
  }

  Future<void> close() => _worker.close();

  static String _setIdOf(List<TerrainArea> areas) {
    final names = [
      for (final a in areas)
        '${a.key.fileName} ${a.info!.created.microsecondsSinceEpoch} '
            // A corrected one puts the cave elsewhere on the same tiles.
            '${a.info!.heightOffsetM}',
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
      for (final path in paths) {
        if (_openFile(path) case final file?) files.add(file);
      }
      return files;
    },
    _closeAll,
    name: 'terrain areas',
  );

  /// Null when the file cannot tell which tiles it has.
  static TerrainAreaFile? _openFile(String path) {
    TerrainAreaFile? file;
    try {
      return file = TerrainAreaFile.open(path)
        ..picturesToZoom
        ..groundTiles();
    } on SqliteException {
      file?.close();
      return null;
    }
  }

  static void _closeAll(List<TerrainAreaFile> files) {
    for (final file in files) {
      file.close();
    }
  }

  static Set<String> _paths(List<TerrainAreaFile> files) => {
    for (final file in files) file.path,
  };

  static int _picturesToZoom(List<TerrainAreaFile> files) =>
      files.map((f) => f.picturesToZoom).reduce(math.max);

  static List<List<GroundTileRange>> _available(List<TerrainAreaFile> files) =>
      TileRanges.of({for (final file in files) ...file.groundTiles()});

  static Future<_Found> _ground(
    IsolateWorker<List<TerrainAreaFile>> worker,
    GroundTileId id,
  ) => _run(worker, _groundJob(id));

  static _Found Function(List<TerrainAreaFile>) _groundJob(GroundTileId id) =>
      (files) => _first(files, (file) => file.ground(id));

  static Future<_Found> _picture(
    IsolateWorker<List<TerrainAreaFile>> worker,
    SourceTileId id,
  ) => _run(worker, _pictureJob(id));

  static _Found Function(List<TerrainAreaFile>) _pictureJob(SourceTileId id) =>
      (files) => _first(files, (file) => file.picture(id));

  static Future<_Found> _run(
    IsolateWorker<List<TerrainAreaFile>> worker,
    _Found Function(List<TerrainAreaFile>) job,
  ) => worker.run(job);

  /// Areas share the tiles above their cells, and any copy will do. So one
  /// that cannot be read is passed over for the next.
  static _Found _first(
    List<TerrainAreaFile> files,
    Uint8List? Function(TerrainAreaFile file) read,
  ) {
    final damaged = <String>[];
    for (final file in files) {
      try {
        final bytes = read(file);
        if (bytes != null) return (bytes: bytes, damaged: damaged);
      } on SqliteException catch (e) {
        // Anything else, such as a lack of memory, may pass.
        if (_damage.contains(e.resultCode)) damaged.add(file.path);
      }
    }
    return (bytes: null, damaged: damaged);
  }

  /// SQLite's "corrupt" and "not a database".
  static const Set<int> _damage = {11, 26};
}

/// A tile, if any, and the files that turned out to be damaged on the way.
typedef _Found = ({Uint8List? bytes, List<String> damaged});
