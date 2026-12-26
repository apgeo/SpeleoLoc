import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';

/// Which area a file holds: one cell of the grid, from one source, to one
/// level of detail. It is the file's name, so that a file whose content this
/// version cannot read still says what to download again.
class TerrainAreaKey {
  const TerrainAreaKey({
    required this.sourceId,
    required this.fullLevel,
    required this.cell,
  });

  final String sourceId;

  /// The finest ground level of the area.
  final int fullLevel;
  final GroundTileId cell;

  static const String extension = '.area';
  static final RegExp _name = RegExp(
    r'^([a-z0-9]+)_(\d{1,2})_(\d{1,4})_(\d{1,3})\.area$',
  );

  String get fileName =>
      '${sourceId}_${fullLevel}_${cell.x}_${cell.y}$extension';

  static TerrainAreaKey? ofFileName(String name) {
    final match = _name.firstMatch(name);
    if (match == null) return null;
    return TerrainAreaKey(
      sourceId: match[1]!,
      fullLevel: int.parse(match[2]!),
      cell: GroundTileId(
        TerrainAreaPlan.cellLevel,
        int.parse(match[3]!),
        int.parse(match[4]!),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TerrainAreaKey && other.fileName == fileName;

  @override
  int get hashCode => fileName.hashCode;

  @override
  String toString() => fileName;
}

/// What a finished area file says of itself.
class TerrainAreaInfo {
  const TerrainAreaInfo({
    required this.created,
    required this.credits,
    required this.groundTiles,
    required this.pictureTiles,
    this.damaged = false,
  });

  final DateTime created;
  final List<GroundCredit> credits;
  final int groundTiles;
  final int pictureTiles;

  /// Whether a tile in it could not be read. The rest is still drawn: far
  /// from any network a hole is better than no ground.
  final bool damaged;
}

/// An area on this phone.
class TerrainArea {
  const TerrainArea({
    required this.key,
    required this.path,
    required this.sizeBytes,
    required this.info,
  });

  final TerrainAreaKey key;
  final String path;
  final int sizeBytes;

  /// Null when the file cannot be used and must be downloaded again: another
  /// version of the app laid it out differently, or it is damaged so far that
  /// it does not tell which tiles it has.
  final TerrainAreaInfo? info;

  bool get isUsable => info != null;
}
