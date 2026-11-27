import 'package:speleoloc/data/source/database/app_database.dart';

/// The map to show after [maps] was reloaded while [selectedUuid] was
/// shown: the reloaded row for the same map, so a rename or a replaced
/// picture is picked up, or the first map when that one was deleted. Null
/// when no map is left.
///
/// The reloaded row is returned rather than the one held before: a held
/// row outlives its deletion, and a save against it then breaks the
/// foreign key to `raster_maps`.
RasterMap? reselectRasterMap(List<RasterMap> maps, Uuid? selectedUuid) {
  for (final map in maps) {
    if (map.uuid == selectedUuid) return map;
  }
  return maps.isEmpty ? null : maps.first;
}
