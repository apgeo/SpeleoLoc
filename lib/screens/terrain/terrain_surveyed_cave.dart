import 'package:speleoloc/screens/terrain/terrain_drawn_cave.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_foot.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';

/// The cave in the 3D view, standing where its survey puts it.
///
/// Nothing here moves it: a correction the caver saved is about an entrance
/// it would otherwise hang on, and waits for the day it does again.
class TerrainSurveyedCave extends TerrainDrawnCave {
  /// [groundedAt] is needed when [_placement] has no altitude.
  TerrainSurveyedCave(
    super.geometry,
    this._placement,
    this._send, {
    this.groundedAt,
  }) : assert((_placement.altitudeM == null) == (groundedAt != null));

  final CavePlacement _placement;
  final void Function(TerrainSceneCommand command) _send;

  /// What is set on the drawn ground, because the survey says where the cave
  /// is but not how high; null when it says both.
  final SurveyFoot? groundedAt;

  bool _onItsWay = false;

  @override
  bool get isOnItsWay => _onItsWay;

  @override
  late final WorldPoint spot = _placement.wallsAnchor(geometry.centreline);

  @override
  late final WorldPoint? heightFrom = switch (groundedAt) {
    final foot? => _placement.toWorld(foot.point),
    null => null,
  };

  @override
  void draw() {
    _onItsWay = true;
    _send(
      SetTerrainCave(switch (groundedAt?.point) {
        null => TerrainCave(geometry, _placement),
        // Moved in height only: where that point is on the ground is the
        // survey's word too, not that of an entrance's own coordinates.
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
