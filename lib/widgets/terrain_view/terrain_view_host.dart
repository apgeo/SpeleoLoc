import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';

/// What a 3D terrain widget offers its `TerrainViewController`: the one way
/// to reach the page that draws the scene.
abstract interface class TerrainViewHost {
  Future<void> send(TerrainSceneCommand command);
}
