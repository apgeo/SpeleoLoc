import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/screens/cave_model/cave_model_viewer_page.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave_loader.dart';
import 'package:speleoloc/utils/app_routes.dart';
import 'package:speleoloc/utils/file_utils.dart';

/// Opens the screen where the caver puts [problem] of [subject] right: the
/// cave's places, its entrance, or the 3D model, which asks for the
/// entrance's station.
Future<void> openTerrainProblemFix(
  BuildContext context, {
  required Uuid caveUuid,
  required TerrainCaveSubject subject,
  required TerrainCaveProblem problem,
}) async {
  switch (problem) {
    case TerrainCaveProblem.noEntrance:
      await AppRoutes.pushCave(context, caveUuid);
    case TerrainCaveProblem.noCoordinates:
      await AppRoutes.pushCavePlace(
        context,
        caveUuid: caveUuid,
        cavePlaceUuid: subject.entrances.first.uuid,
      );
    case TerrainCaveProblem.notMapped || TerrainCaveProblem.stationNotInFile:
      final model = subject.model!;
      final file = await getDocumentsFile(model.fileName);
      if (file == null || !context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CaveModelViewerPage(
            file: file,
            title: model.title,
            model: model,
            caveUuid: caveUuid,
            focusPlaceUuid: subject.entrances.first.uuid,
            choosesStation: true,
          ),
        ),
      );
    case TerrainCaveProblem.noModel ||
        TerrainCaveProblem.fileMissing ||
        TerrainCaveProblem.damaged ||
        TerrainCaveProblem.unsupported ||
        TerrainCaveProblem.empty ||
        TerrainCaveProblem.tooLarge ||
        TerrainCaveProblem.notShown:
  }
}
