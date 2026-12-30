import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/mesh_heights.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Which tiles of ready-made ground make one downloaded area, for a source
/// that has only the tiles [has] says.
///
/// An area holds the same tiles as a [TerrainAreaPlan], as far as the source
/// has them. Its pictures reach a little beyond some of them, and the ground
/// there is fetched as well, only to be read: the same picture then comes out
/// the same in the area next to it. All of it follows from the cell alone, so
/// that what is asked for says no more than which cell it is.
class ServerGroundPlan {
  factory ServerGroundPlan(
    GroundTileId cell, {
    required bool Function(GroundTileId id) has,
  }) {
    final plan = TerrainAreaPlan(cell);
    final zooms = {for (final source in plan.sources) source.z};
    final kept = [
      for (final zoom in zooms)
        for (final tile in plan.groundFrom(zoom))
          if (tile.z == 0 || has(tile)) tile,
    ];
    final wanted = {...kept.where(has)};
    final pictures = <SourceTileId>[];
    for (final picture in plan.sources.where(plan.hasPicture)) {
      final under = MeshHeights.tilesUnder(picture);
      // Without ground as fine as this it would only show the coarser picture
      // again, which is drawn there anyway.
      if (picture.z > 0 && !under.any(has)) continue;
      pictures.add(picture);
      for (final tile in under) {
        if (nearest(tile, has) case final found?) wanted.add(found);
      }
    }
    return ServerGroundPlan._(
      cell,
      kept,
      pictures,
      wanted.toList()..sort((a, b) => a.z.compareTo(b.z)),
    );
  }

  const ServerGroundPlan._(this.cell, this.kept, this.pictures, this.fetched);

  final GroundTileId cell;

  /// The ground tiles the area holds. Both halves of the world are among them
  /// even where the source lacks one: the engine starts from the two.
  final List<GroundTileId> kept;

  /// The pictures to be made, coarsest first and near ones after one another.
  final List<SourceTileId> pictures;

  /// Every tile to be fetched, coarsest first.
  final List<GroundTileId> fetched;

  /// [tile], or the nearest one above it that there is.
  static GroundTileId? nearest(
    GroundTileId tile,
    bool Function(GroundTileId id) has,
  ) {
    GroundTileId? at = tile;
    while (at != null && !has(at)) {
      at = at.z == 0 ? null : at.parent;
    }
    return at;
  }
}
