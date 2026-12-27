import 'dart:math' as math;

import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';

/// How far an entrance's own coordinates are from where the survey has it.
typedef EntranceGap = ({String title, double distanceM});

/// Whether the entrances of a cave that stands by its survey are where the
/// survey has them, by their own coordinates.
///
/// It says that the two part, not which is wrong: the coordinates, the station
/// an entrance was put at and the survey's place all can be. Only when most
/// entrances fit is it likely the others that are off.
class SurveyFit {
  const SurveyFit._(this.far, this.compared);

  /// Of the [entrances] that have both coordinates and a station, against
  /// [surveyed]. Null when none of them is far off.
  static SurveyFit? of(
    CavePlacement surveyed,
    List<PlacementEntrance> entrances,
  ) {
    final far = [
      for (final entrance in entrances)
        if (_distanceM(surveyed, entrance) case final distance
            when distance > farM)
          (title: entrance.title, distanceM: distance),
    ];
    return far.isEmpty ? null : SurveyFit._(far, entrances.length);
  }

  /// From here on two places are not the same. A phone at a cave entrance,
  /// under trees or a rock face, is often 10 to 50 m off and now and then
  /// more, which is nothing to report; a wrong station, a slip in the
  /// coordinates or a wrong coordinate system is mostly more than this.
  static const double farM = 100;

  /// The entrances further than [farM] from where the survey has them.
  final List<EntranceGap> far;

  /// How many entrances could be compared.
  final int compared;

  /// More entrances are off than fit, so that it is not about one of them.
  bool get isMost => far.length * 2 > compared;

  /// The middle one of the distances, which a single slip does not move.
  double get usualDistanceM {
    final sorted = [for (final gap in far) gap.distanceM]..sort();
    return sorted[(sorted.length - 1) ~/ 2];
  }

  static double _distanceM(CavePlacement surveyed, PlacementEntrance at) {
    final by = surveyed.toWorld(at.filePoint);
    final perMetre = degreesPerMetreAt(at.latitude);
    final across = (by.longitude - at.longitude + 540) % 360 - 180;
    final east = across / perMetre.east;
    final north = (by.latitude - at.latitude) / perMetre.north;
    return math.sqrt(east * east + north * north);
  }
}
