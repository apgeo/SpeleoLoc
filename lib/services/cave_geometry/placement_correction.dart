/// How a caver moved and turned a model that stands by one of its entrances.
///
/// Relative to that entrance, so it says nothing about where the cave is.
class PlacementCorrection {
  const PlacementCorrection({
    this.turnDegrees = 0,
    this.shiftEast = 0,
    this.shiftNorth = 0,
    this.shiftUp = 0,
  });

  static const none = PlacementCorrection();

  /// About the entrance, clockwise seen from above.
  final double turnDegrees;

  /// Of the entrance and the model with it, in metres along true east, true
  /// north and up, whatever the turn.
  final double shiftEast;
  final double shiftNorth;
  final double shiftUp;

  @override
  bool operator ==(Object other) =>
      other is PlacementCorrection &&
      other.turnDegrees == turnDegrees &&
      other.shiftEast == shiftEast &&
      other.shiftNorth == shiftNorth &&
      other.shiftUp == shiftUp;

  @override
  int get hashCode => Object.hash(turnDegrees, shiftEast, shiftNorth, shiftUp);

  @override
  String toString() =>
      'PlacementCorrection($turnDegrees, $shiftEast, $shiftNorth, $shiftUp)';
}
