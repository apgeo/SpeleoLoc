import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Where ground is downloaded from: Mapterhorn, an open service of heights
/// for the whole world. It allows keeping its tiles offline and adds no
/// licence to those of the surveys behind them.
abstract final class TerrainSource {
  /// In the names of the area files, so never to be changed.
  static const String id = 'mapterhorn';

  static const String name = 'Mapterhorn';
  static const String siteName = 'mapterhorn.com';

  static const GroundCredit credit = (
    text: '© Mapterhorn',
    licence: null,
    link: 'https://mapterhorn.com/attribution',
  );

  static Uri tile(SourceTileId id) =>
      Uri.https('tiles.mapterhorn.com', '/${id.z}/${id.x}/${id.y}.webp');

  /// Every survey behind the heights, with its owner and licence.
  static final Uri surveys = Uri.https(
    'download.mapterhorn.com',
    '/attribution.json',
  );

  /// Which of the surveys lie under a tile, as a vector tile.
  static Uri surveysAt(SourceTileId id) => Uri.https(
    'single-archive-tiles.mapterhorn.com',
    '/coverage/${id.z}/${id.x}/${id.y}.mvt',
  );
}
