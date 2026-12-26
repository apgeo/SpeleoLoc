import 'dart:typed_data';

import 'package:speleoloc/services/cave_geometry/lox_reader.dart';
import 'package:speleoloc/services/cave_geometry/survex_3d_reader.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';

/// Reads the whole cave out of a survey model's [bytes], or throws a
/// `SurveyGeometryException`.
///
/// Works on the calling isolate and takes seconds for a large cave.
SurveyGeometry readSurveyGeometry(Uint8List bytes, SurveyModelFormat format) =>
    switch (format) {
      SurveyModelFormat.lox => readLox(bytes),
      SurveyModelFormat.survex3d => readSurvex3d(bytes),
    };
