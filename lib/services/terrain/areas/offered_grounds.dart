import 'package:speleoloc/services/terrain/areas/server_ground.dart';

/// What the caver's SilexGIS installations said about their ground just now.
class OfferedGrounds {
  const OfferedGrounds(
    this.offered, {
    Map<String, Set<String>> had = const {},
    this.heightOffsetsM = const {},
  }) : _had = had;

  /// Nobody was asked, or nobody answered.
  static const OfferedGrounds unknown = OfferedGrounds([]);

  /// What can be copied now, newest first within an installation.
  final List<ServerGround> offered;

  /// How much higher than from sea level each ground counts, by its source id.
  final Map<String, double> heightOffsetsM;

  /// The source ids of all the ground each installation that answered has, by
  /// its address. One that was not reached is not in it.
  final Map<String, Set<String>> _had;

  /// Whether the installation has replaced or removed that ground since it was
  /// copied. Only when it said so: not being able to ask means nothing.
  bool isOutOfDate(ServerGroundOrigin origin) =>
      !(_had[origin.server]?.contains(origin.sourceId) ?? true);
}
