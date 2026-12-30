import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_host.dart';

/// Lets a screen drive the 3D terrain widget it shows, whichever widget the
/// platform builds. Commands sent while none is attached are dropped: the
/// page asks for the whole scene when it is ready.
class TerrainViewController {
  TerrainViewHost? _host;

  void attach(TerrainViewHost host) => _host = host;

  void detach(TerrainViewHost host) {
    if (identical(_host, host)) _host = null;
  }

  Future<void> send(TerrainSceneCommand command) async {
    await _host?.send(command);
  }
}
