import 'package:speleoloc/services/terrain/areas/server_ground.dart';
import 'package:speleoloc/services/terrain/areas/terrain_source.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/area_plan.dart';
import 'package:speleoloc/services/terrain/convert/fine_ground_part.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';

/// Which area a file holds: one cell of the grid, from one source, to one
/// level of detail; or only the finer ground of a [part] of that cell. It is
/// the file's name, so that a file whose content this version cannot read
/// still says what to download again.
///
/// Finer ground has files of its own, so that nothing that happens to it can
/// reach the cell's.
class TerrainAreaKey {
  const TerrainAreaKey({
    required this.sourceId,
    required this.fullLevel,
    required this.cell,
    this.part,
  });

  TerrainAreaKey.ofPart(FineGroundPart part, {required String sourceId})
    : this(
        sourceId: sourceId,
        fullLevel: FineGroundPart.fullLevel,
        cell: part.cell,
        part: part,
      );

  final String sourceId;

  /// Whether it is from the open service and not from an installation. Only
  /// that one has finer ground, and it does not fit on any other.
  bool get isFromService => sourceId == TerrainSource.id;

  /// The finest ground level of the area.
  final int fullLevel;
  final GroundTileId cell;

  /// Null for the cell's own ground.
  final FineGroundPart? part;

  static const String extension = '.area';
  static final RegExp _name = RegExp(
    r'^([a-z0-9]+)_(\d{1,2})_(\d{1,4})_(\d{1,3})'
    r'(?:_(\d{1,2})-(\d{1,2})-(\d{1,2})-(\d{1,2}))?\.area$',
  );

  String get fileName =>
      '${sourceId}_${fullLevel}_${cell.x}_${cell.y}'
      '${part == null ? '' : '_$partName'}$extension';

  /// The corners of [part], counted from the cell's own; empty without one.
  String get partName {
    final part = this.part;
    if (part == null) return '';
    final units = FineGroundPart.unitsAcross(cell);
    final west = cell.x * units, south = cell.y * units;
    return '${part.startX - west}-${part.startY - south}'
        '-${part.endX - west}-${part.endY - south}';
  }

  static TerrainAreaKey? ofFileName(String name) {
    final match = _name.firstMatch(name);
    if (match == null) return null;
    int number(int group) => int.parse(match[group]!);
    final cell = GroundTileId(TerrainAreaPlan.cellLevel, number(3), number(4));
    FineGroundPart? part;
    if (match[5] != null) {
      final units = FineGroundPart.unitsAcross(cell);
      part = FineGroundPart(
        cell: cell,
        startX: cell.x * units + number(5),
        startY: cell.y * units + number(6),
        endX: cell.x * units + number(7),
        endY: cell.y * units + number(8),
      );
      if (!part.isValid) return null;
    }
    return TerrainAreaKey(
      sourceId: match[1]!,
      fullLevel: number(2),
      cell: cell,
      part: part,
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
    this.heightOffsetM = 0,
    this.origin,
    this.damaged = false,
  });

  /// The same, with the height its installation says by now.
  TerrainAreaInfo countingFrom(double heightOffsetM) => TerrainAreaInfo(
    created: created,
    credits: credits,
    groundTiles: groundTiles,
    pictureTiles: pictureTiles,
    heightOffsetM: heightOffsetM,
    origin: origin,
    damaged: damaged,
  );

  final DateTime created;
  final List<GroundCredit> credits;
  final int groundTiles;
  final int pictureTiles;

  /// How much higher the ground counts than from sea level. An altitude is
  /// raised by it before it is drawn against this ground.
  final double heightOffsetM;

  /// The installation it was copied from; null for ground of the open
  /// service, which the app makes itself.
  final ServerGroundOrigin? origin;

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

  /// Whether it is usable ground of a whole cell, on which finer ground can
  /// be laid.
  bool get isUsableCell => isUsable && key.part == null;

  /// Whether the source was asked for finer ground and had none. Kept, so
  /// that nobody has to ask again.
  bool get isKnownEmpty => key.part != null && info?.groundTiles == 0;
}
