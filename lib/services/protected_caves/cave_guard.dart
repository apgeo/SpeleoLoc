import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/cave_place_flags.dart';

/// Whether where a cave is may be shown to others.
enum CaveGuard {
  /// Nobody guards its location.
  none,

  protected,

  /// The marks that would tell are not all on this phone yet, or could not be
  /// read. Whoever would show the place to others takes this for [protected].
  unknown,
}

/// Tells [CaveGuard] before a place goes to a map or ground service, which
/// learns it from what it is asked for. Asks nobody but this phone, and never
/// throws.
class CaveGuardCheck {
  const CaveGuardCheck({
    required ProtectedCavesService caves,
    required ICavePlaceRepository places,
  }) : _caves = caves,
       _places = places;

  static final _log = AppLogger.of('CaveGuardCheck');

  final ProtectedCavesService _caves;
  final ICavePlaceRepository _places;

  /// The same caves count as protected as carry the mark on their page.
  Future<CaveGuard> ofCave(Uuid cave) => _check(() async => {cave});

  /// Of the caves that have an entrance in one of [rectangles].
  Future<CaveGuard> ofEntrancesIn(List<GeoBounds> rectangles) =>
      _check(() async {
        return {
          for (final place in await _places.getCavePlacesWithCoordinates())
            if (place.isAnyEntrance &&
                rectangles.any(
                  (r) =>
                      place.longitude! >= r.west &&
                      place.longitude! <= r.east &&
                      place.latitude! >= r.south &&
                      place.latitude! <= r.north,
                ))
              place.caveUuid,
        };
      });

  Future<CaveGuard> _check(Future<Set<Uuid>> Function() find) async {
    try {
      final caves = await find();
      if (caves.isEmpty) return CaveGuard.none;
      final guarded = await _caves.protectedCavesIn(LeavingCaves(caves));
      if (guarded.isNotEmpty) return CaveGuard.protected;
      return await _caves.coverage.isComplete()
          ? CaveGuard.none
          : CaveGuard.unknown;
    } catch (e, st) {
      _log.warning('Could not tell whether a cave is protected', e, st);
      return CaveGuard.unknown;
    }
  }
}
