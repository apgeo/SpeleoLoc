/// How much ground a copy has inside its own square, the coarse surroundings
/// aside.
class GroundDetail {
  const GroundDetail({required this.tiles, required this.level});

  final int tiles;

  /// The finest level among them.
  final int level;

  /// Whether much would be lost by putting [other] in its place: a level, or
  /// more than a tenth of the tiles. A few may be missing from any copy.
  bool isClearlyBetterThan(GroundDetail other) =>
      other.level < level || other.tiles * 10 < tiles * 9;

  @override
  String toString() => '$tiles tiles to level $level';
}
