import 'dart:math' as math;

import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// Whether [a] and [b] are the line of one and the same survey, as the
/// `.lox` and the `.3d` of one compile are: nearly all the stations of each
/// are in the other, by the same name and at the same point.
///
/// Told by the lines, because nothing else tells it: the files are named by
/// whoever exported or uploaded them. A part of a survey is not the survey,
/// so stations only one of them has count against it.
bool isSameSurvey(SurveyCentreline a, SurveyCentreline b) {
  var inA = 0, shared = 0;
  for (final station in a.stations) {
    if (station.isAnonymous) continue;
    inA++;
    final other = b.stationNamed(station.name)?.position;
    if (other != null && _isAt(station.position, other)) shared++;
  }
  final inB = b.stations.where((station) => !station.isAnonymous).length;
  return shared > 0 && shared >= 0.9 * math.max(inA, inB);
}

/// A `.3d` is written to the centimetre, a `.lox` in full.
bool _isAt(SurveyPoint a, SurveyPoint b) =>
    (a.x - b.x).abs() < 0.1 &&
    (a.y - b.y).abs() < 0.1 &&
    (a.z - b.z).abs() < 0.1;
