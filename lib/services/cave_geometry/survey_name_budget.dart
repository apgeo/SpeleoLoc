import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';

/// Limits the text a file's names may add up to.
///
/// Both formats write a survey's name once and repeat it in the full name of
/// every station below it, so a small damaged file can ask for names of many
/// gigabytes.
class SurveyNameBudget {
  int _left = 64 * 1024 * 1024;

  void spend(int characters) {
    _left -= characters;
    if (_left < 0) {
      throw const SurveyGeometryException.damaged('the names are too long');
    }
  }
}
