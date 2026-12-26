import 'dart:io';
import 'dart:typed_data';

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

  /// How many steps [add] yields over the whole area.
  static int stepCount(TerrainAreaPlan plan) =>
      plan.sources.length + plan.groundCount;

  /// Takes one of the plan's source tiles, or null when the source has none
  /// there. Yields one step for the tile itself and, once a zoom is complete,
  /// one for each ground tile made from it; a step without a result is null.
  ///
  /// The tiles may come in any order, each once. Heights are held until their
  /// zoom is complete, so coarsest first needs the least memory.
  Iterable<ConvertedTile?> add(SourceTileId id, Uint8List? bytes) sync* {
    final zoom = _zooms[id.z] ??= _Zoom(id.z, plan.sourceCount(id.z));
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

    if (--zoom.missing > 0) return;
    for (final tile in plan.groundFrom(id.z)) {
      yield _ground(tile, zoom.sampler);
    }
    _zooms.remove(id.z);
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

class _Zoom {
  _Zoom(int zoom, this.missing) : sampler = HeightSampler(zoom);

  final HeightSampler sampler;

  /// Source tiles still to come.
  int missing;
}
