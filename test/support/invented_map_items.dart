import 'package:latlong2/latlong.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_item.dart';
import 'package:speleoloc/services/map/place_label_resolver.dart';

/// A place on the surface map, built from invented values. The on-map label
/// follows the app's own rule for a cave with [caveEntranceCount] entrances.
CaveMapPlaceItem inventedMapItem(
  String title, {
  String cave = 'Invented Cave',
  double latitude = 45.0,
  double longitude = 25.0,
  bool entrance = false,
  bool main = false,
  bool focus = true,
  int caveEntranceCount = 2,
  double? altitude,
  double? depth,
  Uuid? uuid,
}) {
  final place = CavePlace(
    uuid: uuid ?? Uuid.v7(),
    caveUuid: Uuid.v7(),
    title: title,
    latitude: latitude,
    longitude: longitude,
    altitude: altitude,
    depthInCave: depth,
    isEntrance: entrance ? 1 : 0,
    isMainEntrance: main ? 1 : 0,
  );
  return CaveMapPlaceItem(
    place: place,
    caveTitle: cave,
    point: LatLng(latitude, longitude),
    label: resolvePlaceLabel(
      caveTitle: cave,
      placeTitle: title,
      isEntrance: entrance,
      caveEntranceCount: caveEntranceCount,
    ),
    isEntrance: entrance,
    isMainEntrance: main,
    isFocus: focus,
  );
}
