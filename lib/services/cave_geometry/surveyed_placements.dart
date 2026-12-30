import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';

/// A placement and the name for who says so, which means something only to
/// the one that gave it.
typedef ListedPlacement = ({String source, CavePlacement placement});

/// Where survey models stand by the coordinate system their survey was made
/// in, for those somebody has worked that out for.
abstract interface class SurveyedPlacements {
  /// The placements of the model in [documentUuid], always in the same order.
  /// Empty when none is known for the very file whose SHA-256 is
  /// [fileSha256]: a placement belongs to one file, and is wrong for the one
  /// before or after it.
  ///
  /// They have no altitude when the file's heights only count from each other.
  Future<List<ListedPlacement>> surveyedPlacements(
    Uuid documentUuid, {
    required String fileSha256,
  });
}
