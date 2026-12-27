import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';

/// The cave in the 3D view, wherever it is known to stand from.
abstract class TerrainDrawnCave {
  TerrainDrawnCave(this.geometry);

  final CaveGeometry geometry;

  /// Where the cave is, for the ground it needs and for the camera.
  WorldPoint get spot;

  /// Where its height is read from the drawn ground, when that is elsewhere:
  /// the whole ground is needed there too. A square beside has far coarser
  /// ground, off by tens of metres.
  WorldPoint? get heightFrom => null;

  /// The page has been given the cave and has not said yet what became of it.
  bool get isOnItsWay;

  /// Gives the page the cave as it stands now.
  void draw();

  /// The page has drawn the cave, or failed to.
  void arrived();
}
