import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';

/// What the app asks of the terrain page.
///
/// The page remembers nothing between two of its lives. It is opened anew
/// when the system closed the server or threw the page away, and each time
/// says [TerrainSceneReady] first: whoever drives it answers that with the
/// whole scene, [OpenTerrain] before anything else.
sealed class TerrainSceneCommand {
  const TerrainSceneCommand();
}

/// How much the ground may ask of the phone.
enum TerrainQuality { standard, reduced }

/// Draws the ground of [source] and, over it, [lookAt]. Given again with
/// another source it changes the ground and leaves the camera where it is.
final class OpenTerrain extends TerrainSceneCommand {
  const OpenTerrain(
    this.source, {
    this.lookAt,
    this.quality = TerrainQuality.standard,
  });

  final TerrainTileSource source;

  /// What the camera first looks down on; the source's first area when null.
  final GeoBounds? lookAt;
  final TerrainQuality quality;
}

/// Draws [cave] in place of the one drawn before, or none. Answered with a
/// `TerrainCaveDrawn` or, when its line cannot be read, a failure.
final class SetTerrainCave extends TerrainSceneCommand {
  const SetTerrainCave(this.cave);

  final TerrainCave? cave;
}

class TerrainEntrance {
  const TerrainEntrance({
    required this.id,
    required this.longitude,
    required this.latitude,
    this.isMain = false,
    this.isOther = false,
  });

  /// Comes back in `TerrainEntranceTapped`.
  final String id;
  final double longitude;
  final double latitude;
  final bool isMain;

  /// Of another cave than the one drawn; marked smaller.
  final bool isOther;
}

/// Marks [entrances] on the ground, in place of those marked before.
final class SetTerrainEntrances extends TerrainSceneCommand {
  const SetTerrainEntrances(this.entrances);

  final List<TerrainEntrance> entrances;
}

/// The pictures drawn on the ground.
enum TerrainPictures { none, shading }

final class SetTerrainPictures extends TerrainSceneCommand {
  const SetTerrainPictures(this.pictures);

  final TerrainPictures pictures;
}

/// Lays [map] over those pictures, in place of the map laid before, or none.
/// Given the same map again, it is fetched afresh: the page does not ask a
/// second time for a picture it was refused.
final class SetTerrainMap extends TerrainSceneCommand {
  const SetTerrainMap(this.map);

  final TerrainMapSource? map;
}

enum TerrainSurfaceMode {
  /// The cave is drawn over the ground, as if that were see-through.
  overlay,

  /// The ground over the cave is taken away. The engine goes back to
  /// [overlay] for as long as the camera could not look into the opening.
  cutaway,
}

final class SetTerrainSurface extends TerrainSceneCommand {
  const SetTerrainSurface(this.mode);

  final TerrainSurfaceMode mode;
}

/// Which parts of the cave are drawn.
final class SetTerrainCaveParts extends TerrainSceneCommand {
  const SetTerrainCaveParts({required this.walls, required this.line});

  final bool walls;
  final bool line;
}

/// Moves and turns the drawn cave under the caver's finger, [by] so much
/// from where [SetTerrainCave] put it.
///
/// Meant for every step of a drag. The walls do not turn with the line, since
/// the engine would have to load them again, and are hidden for as long as
/// it is turned; [SetTerrainCave] with the new placement ends that.
final class SetTerrainCorrection extends TerrainSceneCommand {
  const SetTerrainCorrection(this.by);

  final PlacementCorrection by;
}

final class FlyToTerrain extends TerrainSceneCommand {
  const FlyToTerrain(this.target);

  final TerrainFlight target;
}

sealed class TerrainFlight {
  const TerrainFlight();
}

/// The whole cave in view, from the direction the camera looks in. Given
/// while the cave is still being loaded, it is done as soon as it is there.
final class WholeCave extends TerrainFlight {
  const WholeCave();
}

/// Turns the view so that north is up, about the middle of the screen.
final class NorthUp extends TerrainFlight {
  const NorthUp();
}

/// The ground at one place, seen from [distanceM] metres away.
final class TerrainPlace extends TerrainFlight {
  const TerrainPlace({
    required this.longitude,
    required this.latitude,
    this.distanceM = 2000,
  });

  final double longitude;
  final double latitude;
  final double distanceM;
}

final class SetTerrainQuality extends TerrainSceneCommand {
  const SetTerrainQuality(this.quality);

  final TerrainQuality quality;
}

/// Stops drawing until [ResumeTerrain]. What the page is told in between it
/// still takes in.
final class SuspendTerrain extends TerrainSceneCommand {
  const SuspendTerrain();
}

final class ResumeTerrain extends TerrainSceneCommand {
  const ResumeTerrain();
}
