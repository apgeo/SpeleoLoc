import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/map/place_label_resolver.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/cave_place_flags.dart';

/// An entrance of some cave, named as on the surface map.
typedef NamedEntrance = ({
  Uuid uuid,
  String label,
  double longitude,
  double latitude,
});

/// The entrances that have coordinates, for the 3D view of one cave.
class OtherEntrances {
  const OtherEntrances({
    required ICavePlaceRepository places,
    required ICaveRepository caves,
  }) : _places = places,
       _caves = caves;

  final ICavePlaceRepository _places;
  final ICaveRepository _caves;

  /// Those of all caves but [cave].
  Future<List<NamedEntrance>> beside(Uuid? cave) async {
    final (places, counts, caves) = await (
      _places.getCavePlacesWithCoordinates(),
      _places.getEntranceCountsByCave(),
      _caves.getCaves(),
    ).wait;
    final titles = {for (final c in caves) c.uuid: c.title};
    return [
      for (final place in places)
        if (place.isAnyEntrance && place.caveUuid != cave)
          (
            uuid: place.uuid,
            label: resolvePlaceLabel(
              caveTitle: titles[place.caveUuid] ?? '',
              placeTitle: place.title,
              isEntrance: true,
              caveEntranceCount: counts[place.caveUuid] ?? 0,
            ),
            longitude: place.longitude!,
            latitude: place.latitude!,
          ),
    ];
  }
}
