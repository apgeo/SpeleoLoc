import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';

/// The `layer.json` CesiumJS reads before any ground tile: how the tiles are
/// coded and numbered, and which of them exist.
///
/// [available] lists the tiles of each level from 0, holes left out. The
/// engine asks for no tile that is missing here, and draws the coarser one
/// above it instead. Only where finer tiles lie below a missing one does it
/// ask for that, and takes the 404 the same way.
Map<String, Object?> terrainLayerJson(List<List<GroundTileRange>> available) =>
    {
      'tilejson': '2.1.0',
      'format': 'quantized-mesh-1.0',
      'version': '1.0.0',
      'scheme': 'tms',
      'projection': 'EPSG:4326',
      'bounds': [-180, -90, 180, 90],
      'tiles': ['{z}/{x}/{y}.terrain'],
      'extensions': ['octvertexnormals'],
      'available': [
        for (final level in available)
          [
            for (final (:startX, :startY, :endX, :endY) in level)
              {'startX': startX, 'startY': startY, 'endX': endX, 'endY': endY},
          ],
      ],
    };
