import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/utils/cave_place_flags.dart';

/// Why a point of a survey is taken to lie on the ground, the surest first.
enum SurveyFootReason {
  /// An entrance of the cave is mapped to it.
  mappedEntrance,

  /// The survey itself marks its station as an entrance.
  markedEntrance,

  /// It is the highest station: a cave lies below the ground, so this one is
  /// the likeliest to be near it.
  highestStation,
}

/// The point a survey is set on the ground by, when it says where the cave is
/// but not how high.
class SurveyFoot {
  const SurveyFoot._(this.point, this.reason, this.name);

  /// There always is one. An entrance needs no coordinates for this: where it
  /// is the survey says.
  factory SurveyFoot.of({
    required Iterable<CavePlace> places,
    required Iterable<CavePlaceModelStation> mappings,
    required SurveyCentreline line,
  }) {
    final mappingOf = {for (final m in mappings) m.cavePlaceUuid: m};
    final entrances =
        [
          for (final place in places)
            if (place.isAnyEntrance && mappingOf.containsKey(place.uuid)) place,
        ]..sort((a, b) {
          final byMain = b.isMainEntrance.compareTo(a.isMainEntrance);
          final byTitle = byMain != 0 ? byMain : a.title.compareTo(b.title);
          return byTitle != 0 ? byTitle : a.uuid.compareTo(b.uuid);
        });
    for (final place in entrances) {
      final point = mappedPoint(mappingOf[place.uuid]!, line);
      if (point != null) {
        return SurveyFoot._(
          point,
          SurveyFootReason.mappedEntrance,
          place.title,
        );
      }
    }

    SurveyStation? marked, highest, anywhere;
    SurveyStation higher(SurveyStation? than, SurveyStation station) =>
        than == null || station.position.z > than.position.z ? station : than;
    for (final station in line.stations) {
      if (station.isAnonymous) continue;
      if (station.isEntrance) marked = higher(marked, station);
      if (!station.isSurface) highest = higher(highest, station);
      anywhere = higher(anywhere, station);
    }
    if (marked != null) {
      return SurveyFoot._(
        marked.position,
        SurveyFootReason.markedEntrance,
        marked.name,
      );
    }
    final top = highest ?? anywhere;
    return SurveyFoot._(
      top?.position ?? _highestEnd(line),
      SurveyFootReason.highestStation,
      top?.name,
    );
  }

  final SurveyPoint point;
  final SurveyFootReason reason;

  /// Of the entrance, or of the station; null in a file that names none.
  final String? name;

  static SurveyPoint _highestEnd(SurveyCentreline line) => line.legs
      .expand((leg) => [leg.from, leg.to])
      .reduce((a, b) => b.z > a.z ? b : a);
}
