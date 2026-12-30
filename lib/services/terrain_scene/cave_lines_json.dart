import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';

/// The survey line of a cave where [placement] puts it, for the terrain
/// page. Legs are six numbers each, longitude, latitude and altitude of one
/// end and of the other, all in one list: a big cave has tens of thousands.
///
/// Shots at the passage walls are left out. They tell nothing that the
/// walls do not, and in a cave without walls they bury the line.
///
/// [pivot] is the point of the file at whose spot the page reads the ground's
/// height, and which a turn by hand leaves in place; the placement's own when
/// null.
Map<String, Object?> caveLinesJson(
  SurveyCentreline line,
  CavePlacement placement, {
  SurveyPoint? pivot,
}) {
  var undergroundCount = 0, surfaceCount = 0;
  for (final leg in line.legs) {
    if (leg.isSplay) continue;
    leg.isSurface ? surfaceCount++ : undergroundCount++;
  }
  // As plain numbers: in a growing list each is an object of its own.
  final underground = Float64List(undergroundCount * 6);
  final surface = Float64List(surfaceCount * 6);
  var undergroundAt = 0, surfaceAt = 0;
  for (final leg in line.legs) {
    if (leg.isSplay) continue;
    final from = placement.toWorld(leg.from);
    final to = placement.toWorld(leg.to);
    if (leg.isSurface) {
      _put(surface, surfaceAt, from);
      _put(surface, surfaceAt + 3, to);
      surfaceAt += 6;
    } else {
      _put(underground, undergroundAt, from);
      _put(underground, undergroundAt + 3, to);
      undergroundAt += 6;
    }
  }
  final perMetre = degreesPerMetreAt(placement.latitude);
  final anchor = Float64List(3);
  _put(anchor, 0, placement.wallsAnchor(line));
  final turnsAbout = placement.toWorld(pivot ?? placement.filePoint);
  return {
    'legs': underground,
    'surfaceLegs': surface,
    'pivot': [turnsAbout.longitude, turnsAbout.latitude],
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
void _put(Float64List list, int at, WorldPoint point) {
  list[at] = _round(point.longitude, _degreeSteps);
  list[at + 1] = _round(point.latitude, _degreeSteps);
  list[at + 2] = _round(point.altitudeM!, _altitudeSteps);
}

const _degreeSteps = 1e9;
const _altitudeSteps = 1e4;

double _round(double value, double steps) =>
    (value * steps).roundToDouble() / steps;
