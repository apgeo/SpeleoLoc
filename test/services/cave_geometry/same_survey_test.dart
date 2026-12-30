import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/cave_geometry/same_survey.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_reader.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';

/// Which files are taken for one survey. All of them are invented.
void main() {
  SurveyCentreline read(String name) => readSurveyGeometry(
    File('test_data/cave_models/$name').readAsBytesSync(),
    name.endsWith('.lox') ? SurveyModelFormat.lox : SurveyModelFormat.survex3d,
  ).centreline;

  SurveyCentreline line(
    int count, {
    double x = 0,
    String name = 'cave',
    bool isAnonymous = false,
  }) => SurveyCentreline(
    stations: [
      for (var i = 0; i < count; i++)
        SurveyStation(
          name: '$name.$i',
          position: SurveyPoint(x + i * 10, 0, 0),
          isAnonymous: isAnonymous,
        ),
    ],
    legs: const [],
  );

  test('the .lox and the .3d of one compile are', () {
    for (final name in ['test_cave', 'test_surface']) {
      expect(isSameSurvey(read('$name.lox'), read('$name.3d')), isTrue);
      expect(isSameSurvey(read('$name.3d'), read('$name.lox')), isTrue);
    }
  });

  test('those of two caves are not', () {
    expect(
      isSameSurvey(read('test_cave.lox'), read('test_surface.3d')),
      isFalse,
    );
  });

  test('a part of a survey, one moved and one named otherwise are not', () {
    expect(isSameSurvey(line(20), line(20)), isTrue);
    expect(isSameSurvey(line(20), line(12)), isFalse);
    expect(isSameSurvey(line(12), line(20)), isFalse);
    expect(isSameSurvey(line(20), line(20, x: 3)), isFalse);
    expect(isSameSurvey(line(20), line(20, name: 'other')), isFalse);
  });

  test('stations without a name of their own tell nothing', () {
    final unnamed = line(20, isAnonymous: true);
    expect(isSameSurvey(unnamed, unnamed), isFalse);
  });
}
