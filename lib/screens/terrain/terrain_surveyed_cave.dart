import 'package:speleoloc/screens/terrain/terrain_drawn_cave.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';

/// The cave in the 3D view, standing where its survey puts it.
///
/// Nothing here moves it: a correction the caver saved is about an entrance
/// it would otherwise hang on, and waits for the day it does again.
class TerrainSurveyedCave extends TerrainDrawnCave {
  /// [entrance] is needed when [_placement] has no altitude.
  TerrainSurveyedCave(
    super.geometry,
    this._placement,
    this._send, {
    PlacementEntrance? entrance,
  }) : groundedAt = _placement.altitudeM == null ? entrance! : null;

  final CavePlacement _placement;
  final void Function(TerrainSceneCommand command) _send;

  /// The entrance set on the drawn ground, because the survey says where the
  /// cave is but not how high; null when it says both.
  final PlacementEntrance? groundedAt;

  bool _onItsWay = false;

  @override
  bool get isOnItsWay => _onItsWay;

  @override
  late final WorldPoint spot = _placement.wallsAnchor(geometry.centreline);

  @override
  void draw() {
    _onItsWay = true;
    _send(
      SetTerrainCave(switch (groundedAt?.filePoint) {
        null => TerrainCave(geometry, _placement),
        // Moved in height only: where the entrance is on the ground is the
        // survey's word too, not that of the entrance's own coordinates.
        final foot => TerrainCave.onGround(
          geometry,
          _placement.withPointAt(foot, altitudeM: 0),
          footPoint: foot,
        ),
      }),
    );
  }

  @override
  void arrived() => _onItsWay = false;
}
