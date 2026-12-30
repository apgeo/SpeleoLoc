import 'package:flutter/widgets.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_controller.dart';

/// Builds the widget that draws the 3D terrain, driven through [controller]
/// and reporting through [onEvent].
typedef TerrainViewBuilder =
    Widget Function({
      required TerrainViewController controller,
      required ValueChanged<TerrainSceneEvent> onEvent,
    });
