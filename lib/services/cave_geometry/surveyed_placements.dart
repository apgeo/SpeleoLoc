import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';

/// Where survey models stand by the coordinate system their survey was made
/// in, for those somebody has worked that out for.
abstract interface class SurveyedPlacements {
  /// The placement of the model in [documentUuid], or null when it is not
  /// known for the very file whose SHA-256 is [fileSha256]: a placement
  /// belongs to one file, and is wrong for the one before or after it.
  ///
  /// It has no altitude when the file's heights only count from each other.
  Future<CavePlacement?> surveyedPlacement(
    Uuid documentUuid, {
    required String fileSha256,
  });
}
