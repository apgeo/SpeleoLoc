import 'dart:math' as math;

import 'package:speleoloc/screens/cave_map/cave_map_measure.dart';
import 'package:speleoloc/services/cave_geometry/survey_fit.dart';
import 'package:speleoloc/services/cave_geometry/survey_foot.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave_loader.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/utils/localization.dart';

/// How the 3D terrain screen puts into words what stands in its way.
abstract final class TerrainViewTexts {
  static String failure(TerrainSceneFailure failure) =>
      LocServ.inst.t(switch (failure) {
        TerrainSceneFailure.page => 'terrain_view_failed_page',
        TerrainSceneFailure.tooOld => 'terrain_view_failed_too_old',
        TerrainSceneFailure.graphicsUnsupported =>
          'terrain_view_failed_unsupported',
        TerrainSceneFailure.graphicsLost => 'terrain_view_failed_graphics',
        TerrainSceneFailure.drawing => 'terrain_view_failed_drawing',
        TerrainSceneFailure.ground => 'terrain_view_failed_ground',
        TerrainSceneFailure.cave => 'terrain_view_cave_failed',
        TerrainSceneFailure.renderer => 'terrain_view_failed_renderer',
      });

  static String problem(TerrainCaveProblem problem) =>
      LocServ.inst.t(switch (problem) {
        TerrainCaveProblem.noModel => 'terrain_view_no_model',
        TerrainCaveProblem.fileMissing => 'terrain_view_file_missing',
        TerrainCaveProblem.damaged => 'terrain_view_file_damaged',
        TerrainCaveProblem.unsupported => 'terrain_view_file_unsupported',
        TerrainCaveProblem.empty => 'terrain_view_file_empty',
        TerrainCaveProblem.tooLarge => 'terrain_view_file_too_large',
        TerrainCaveProblem.notShown => 'terrain_view_file_not_shown',
        TerrainCaveProblem.noEntrance => 'terrain_view_no_entrance',
        TerrainCaveProblem.noCoordinates => 'terrain_view_no_coordinates',
        TerrainCaveProblem.notMapped => 'terrain_view_not_mapped',
        TerrainCaveProblem.stationNotInFile => 'terrain_view_station_missing',
      });

  /// Why the height of a cave that is otherwise exactly placed is not sure.
  static String estimatedHeight(SurveyFoot foot) {
    final loc = LocServ.inst;
    final name = foot.name ?? '?';
    return switch (foot.reason) {
      SurveyFootReason.mappedEntrance => loc.t(
        'terrain_view_height_estimated_text',
        {'entrance': name},
      ),
      SurveyFootReason.markedEntrance => loc.t(
        'terrain_view_height_marked_text',
        {'station': name},
      ),
      SurveyFootReason.highestStation => loc.t(
        'terrain_view_height_highest_text',
        {'station': name},
      ),
    };
  }

  /// That coordinates and survey put entrances at different places.
  static String fit(SurveyFit fit) {
    final loc = LocServ.inst;
    if (fit.compared == 1) {
      return loc.t('terrain_view_apart_one', {
        'entrance': fit.far.single.title,
        'distance': distance(fit.far.single.distanceM),
      });
    }
    if (fit.isMost) {
      return loc.t('terrain_view_apart_most', {
        'far': '${fit.far.length}',
        'total': '${fit.compared}',
        'distance': distance(fit.usualDistanceM),
      });
    }
    return loc.t('terrain_view_apart_some', {
      'entrances': [
        for (final gap in fit.far) '${gap.title} (${distance(gap.distanceM)})',
      ].join(', '),
    });
  }

  /// As exact as it means something: centimetres only below a metre.
  static String distance(double metres) => switch (metres) {
    < 1 => '${math.max(1, (metres * 100).round())} cm',
    < 10 => '${metres.toStringAsFixed(1)} m',
    _ => MeasurePath.formatMeters(metres),
  };

  /// What the button that puts [problem] right says; null when there is
  /// nothing the app can open for it.
  static String? fix(TerrainCaveProblem problem) => switch (problem) {
    TerrainCaveProblem.noEntrance => LocServ.inst.t('terrain_view_fix_places'),
    TerrainCaveProblem.noCoordinates => LocServ.inst.t(
      'terrain_view_fix_entrance',
    ),
    TerrainCaveProblem.notMapped || TerrainCaveProblem.stationNotInFile =>
      LocServ.inst.t('terrain_view_fix_station'),
    TerrainCaveProblem.noModel ||
    TerrainCaveProblem.fileMissing ||
    TerrainCaveProblem.damaged ||
    TerrainCaveProblem.unsupported ||
    TerrainCaveProblem.empty ||
    TerrainCaveProblem.tooLarge ||
    TerrainCaveProblem.notShown => null,
  };
}
