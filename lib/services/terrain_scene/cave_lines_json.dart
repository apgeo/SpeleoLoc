import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// The survey line of a cave where [placement] puts it, for the terrain
/// page. Legs are six numbers each, longitude, latitude and altitude of one
/// end and of the other, all in one list: a big cave has tens of thousands.
///
/// Shots at the passage walls are left out. They tell nothing that the
/// walls do not, and in a cave without walls they bury the line.
Map<String, Object?> caveLinesJson(
  SurveyCentreline line,
  CavePlacement placement,
) {
  final underground = <num>[];
  final surface = <num>[];
  for (final leg in line.legs) {
    if (leg.isSplay) continue;
    final list = leg.isSurface ? surface : underground;
    _add(list, placement.toWorld(leg.from));
    _add(list, placement.toWorld(leg.to));
  }
  final perMetre = degreesPerMetreAt(placement.latitude);
  final anchor = <num>[];
  _add(anchor, placement.wallsAnchor(line));
  return {
    'legs': underground,
    'surfaceLegs': surface,
    // Where a turn by hand turns about.
    'pivot': [placement.longitude, placement.latitude],
    'degreesPerMetre': [perMetre.east, perMetre.north],
    'wallsAnchor': anchor,
    'topAltitude': _round(
      placement.toWorld(line.max).altitudeM!,
      _altitudeSteps,
    ),
  };
}

/// Rounded to a tenth of a millimetre, or a file would be mostly digits that
/// say nothing.
void _add(List<num> list, WorldPoint point) => list
  ..add(_round(point.longitude, _degreeSteps))
  ..add(_round(point.latitude, _degreeSteps))
  ..add(_round(point.altitudeM!, _altitudeSteps));

const _degreeSteps = 1e9;
const _altitudeSteps = 1e4;

double _round(double value, double steps) =>
    (value * steps).roundToDouble() / steps;
