import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/converted_tile.dart';
import 'package:speleoloc/services/terrain/convert/ground_grid.dart';
import 'package:speleoloc/services/terrain/convert/height_sampler.dart';
import 'package:speleoloc/services/terrain/convert/quantized_mesh_writer.dart';
import 'package:speleoloc/services/terrain/convert/shading_tile.dart';
import 'package:speleoloc/services/terrain/convert/terrain_mesher.dart';
import 'package:speleoloc/services/terrain/convert/terrarium_tile.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// The conversion of one area, a source tile at a time, on the isolate it is
/// called from. The app goes through `AreaConverter`.
class AreaConversion {
  AreaConversion(this.plan);

  /// To this zoom the source covers the whole world: a tile it does not have
  /// is sea. Beyond it a missing tile only means that no finer ground is
  /// known there.
  static const int worldwideZoom = 12;

  final TerrainAreaPlan plan;

  final Map<int, _Zoom> _zooms = {};
  final Float32List _seaHeights = Float32List(sourceTileSize * sourceTileSize);
  final Float32List _heights = Float32List(
    GroundGrid.paddedSize * GroundGrid.paddedSize,
  );
  final TerrainMesher _mesher = TerrainMesher();
  final QuantizedMeshWriter _writer = QuantizedMeshWriter();
  final ShadingTile _shading = ShadingTile();

  /// How many source tiles' heights are held now, a megabyte each.
  @visibleForTesting
  int get heldTiles =>
      _zooms.values.fold(0, (n, zoom) => n + zoom.sampler.heldTiles);

  /// How many steps [add] yields over the whole area.
  static int stepCount(TerrainAreaPlan plan) =>
      plan.sources.length + plan.groundCount;

  /// Takes one of the plan's source tiles, or null when the source has none
  /// there. Yields one step for the tile itself and one for each ground tile
  /// that waited for nothing else; a step without a result is null.
  ///
  /// The tiles may come in any order, each once. Heights are held for as long
  /// as a ground tile still needs them, so the plan's order needs the least
  /// memory.
  Iterable<ConvertedTile?> add(SourceTileId id, Uint8List? bytes) sync* {
    final zoom = _zooms[id.z] ??= _Zoom(plan, id.z);
    final sea = bytes == null && id.z <= worldwideZoom;
    Uint8List? picture;
    if (bytes != null) {
      final heights = decodeTerrariumTile(bytes);
      zoom.sampler.add(id, heights);
      if (plan.hasPicture(id)) picture = _shading.draw(id, heights);
    } else if (sea) {
      zoom.sampler.add(id, _seaHeights);
      if (plan.hasPicture(id)) picture = _shading.seaPicture;
    }
    yield picture == null ? null : ConvertedPicture(id, picture);

    for (final tile in zoom.arrived(id)) {
      yield _ground(tile, zoom.sampler);
      zoom.done(tile);
    }
    if (zoom.isDone) _zooms.remove(id.z);
  }

  ConvertedGround? _ground(GroundTileId tile, HeightSampler sampler) {
    final grid = GroundGrid(tile);
    if (!grid.sourcesRead.every(sampler.holds)) return null;
    sampler.sample(grid, _heights);
    final triangles = _mesher.mesh(tile.z, _heights);
    final mesh = _writer.write(grid, _heights, triangles);
    return ConvertedGround(tile, gzip.encode(mesh) as Uint8List);
  }
}

/// The heights of one source zoom, and which ground tiles wait for which.
class _Zoom {
  _Zoom(TerrainAreaPlan plan, int zoom) : sampler = HeightSampler(zoom) {
    for (final tile in plan.groundFrom(zoom)) {
      // A set: around the whole earth a tile reads the same source twice.
      final read = _reads[tile] = GroundGrid(tile).sourcesRead.toSet();
      _missing[tile] = read.length;
      for (final id in read) {
        (_readers[id] ??= {}).add(tile);
      }
    }
  }

  final HeightSampler sampler;

  /// By ground tile: the source tiles it reads, and how many of them are
  /// still to come.
  final Map<GroundTileId, Set<SourceTileId>> _reads = {};
  final Map<GroundTileId, int> _missing = {};

  /// By source tile: the ground tiles not made yet that read it.
  final Map<SourceTileId, Set<GroundTileId>> _readers = {};

  bool get isDone => _reads.isEmpty;

  /// The ground tiles that waited for [id] alone.
  List<GroundTileId> arrived(SourceTileId id) => [
    for (final tile in _readers[id]!)
      if ((_missing[tile] = _missing[tile]! - 1) == 0) tile,
  ];

  /// Lets go of the heights that only [tile] still needed.
  void done(GroundTileId tile) {
    _missing.remove(tile);
    for (final id in _reads.remove(tile)!) {
      final readers = _readers[id]!..remove(tile);
      if (readers.isEmpty) sampler.remove(id);
    }
  }
}
