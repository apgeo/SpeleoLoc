import 'dart:math' as math;

import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/surveyed_placements.dart';

/// Where a cave stands by its survey, when more than one server may have said
/// so of the same file.
class SurveyedPlace {
  const SurveyedPlace._(this.placement, this.source, this.apartM);

  /// The one of [listed] that [line] is drawn by; null when there is none.
  ///
  /// One is drawn even when they part. Which is right cannot be told here, and
  /// without either the cave would hang on an entrance's own coordinates,
  /// mostly far less exact than two servers are apart. That they part is what
  /// the caver is told, by [apartM].
  static SurveyedPlace? of(
    List<ListedPlacement> listed,
    SurveyCentreline line,
  ) {
    final chosen =
        // One that knows the altitude says more.
        listed.where((one) => one.placement.altitudeM != null).firstOrNull ??
        listed.firstOrNull;
    if (chosen == null) return null;
    final apart = [
      for (final other in listed)
        _apartM(chosen.placement, other.placement, line),
    ].reduce(math.max);
    return SurveyedPlace._(
      chosen.placement,
      chosen.source,
      apart > _sameM ? apart : null,
    );
  }

  /// Numbers rounded on their way may move a station by some millimetres.
  static const double _sameM = 0.01;

  final CavePlacement placement;

  /// Whose [placement] is.
  final String source;

  /// How far from here another server has the cave, at the point of it where
  /// they part most; null when all agree.
  final double? apartM;

  /// Over the corners of the box around the cave: two placements can agree on
  /// one point and turn or stretch the rest differently.
  static double _apartM(
    CavePlacement a,
    CavePlacement b,
    SurveyCentreline line,
  ) {
    var most = 0.0;
    for (final x in [line.min.x, line.max.x]) {
      for (final y in [line.min.y, line.max.y]) {
        final point = SurveyPoint(x, y, line.min.z);
        final atA = a.toWorld(point), atB = b.toWorld(point);
        final across = groundDistanceM(atA, atB);
        final up = switch ((atA.altitudeM, atB.altitudeM)) {
          (final ofA?, final ofB?) => ofA - ofB,
          // One that gives no altitude contradicts none.
          _ => 0,
        };
        most = math.max(most, math.sqrt(across * across + up * up));
      }
    }
    return most;
  }
}
