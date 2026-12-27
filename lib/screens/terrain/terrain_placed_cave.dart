import 'package:speleoloc/screens/terrain/terrain_drawn_cave.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';

/// The cave in the 3D view, standing by one of its entrances and moved by
/// the caver's correction.
///
/// The page draws a cave where it is told to, and then moves it by so much
/// from there. This keeps the two apart, and gives no step of a drag while
/// the page still loads the cave: it would move the one drawn before.
class TerrainPlacedCave extends TerrainDrawnCave {
  TerrainPlacedCave(super.geometry, this._placements, this._send)
    : _entrance = _placements.chosen!,
      _correction = _placements.chosen!.correction;

  final void Function(TerrainSceneCommand command) _send;

  EntrancePlacements _placements;
  PlacementEntrance _entrance;
  PlacementCorrection _correction;

  /// The correction the page was last given the cave with.
  PlacementCorrection _drawnWith = PlacementCorrection.none;

  /// What the page was last told to move it by from there.
  PlacementCorrection _movedBy = PlacementCorrection.none;
  bool _onItsWay = false;

  List<PlacementEntrance> get entrances => _placements.entrances;
  PlacementEntrance get entrance => _entrance;

  /// The one it stands by for good, whichever is being tried out.
  PlacementEntrance get savedEntrance => _placements.chosen!;
  PlacementCorrection get correction => _correction;

  @override
  bool get isOnItsWay => _onItsWay;

  /// Not where an entrance that is only being tried out lies: which ground is
  /// needed must not change with that.
  @override
  WorldPoint get spot => WorldPoint(
    longitude: savedEntrance.longitude,
    latitude: savedEntrance.latitude,
  );

  /// Whether the entrance or the correction differ from what is saved.
  bool get isChanged =>
      _entrance.placeUuid != savedEntrance.placeUuid ||
      _correction != savedEntrance.correction;

  @override
  void draw() {
    _drawnWith = _correction;
    _movedBy = PlacementCorrection.none;
    _onItsWay = true;
    _send(
      SetTerrainCave(
        TerrainCave.onGround(
          geometry,
          _entrance.placement(groundHeightM: 0, correction: _correction),
        ),
      ),
    );
  }

  @override
  void arrived() {
    _onItsWay = false;
    _follow();
  }

  /// One step of moving or turning it.
  void correct(PlacementCorrection to) {
    _correction = to;
    _follow();
  }

  /// The finger was lifted. Walls that were turned have to be loaded again,
  /// and are hidden until then; a move needs nothing more.
  void settle() {
    if (_correction.turnDegrees != _drawnWith.turnDegrees) draw();
  }

  /// Lets it stand by [entrance], with what was saved for that one.
  void standBy(PlacementEntrance entrance) {
    _entrance = entrance;
    _correction = entrance.correction;
    draw();
  }

  void backToSaved() {
    if (isChanged) standBy(savedEntrance);
  }

  /// Takes over what was read back after saving.
  void saved(EntrancePlacements placements) {
    _placements = placements;
    _entrance = placements.chosen!;
    if (_correction != _entrance.correction) {
      _correction = _entrance.correction;
      draw();
    }
  }

  void _follow() {
    if (_onItsWay) return;
    final by = PlacementCorrection(
      turnDegrees: _correction.turnDegrees - _drawnWith.turnDegrees,
      shiftEast: _correction.shiftEast - _drawnWith.shiftEast,
      shiftNorth: _correction.shiftNorth - _drawnWith.shiftNorth,
      shiftUp: _correction.shiftUp - _drawnWith.shiftUp,
    );
    if (by == _movedBy) return;
    _movedBy = by;
    _send(SetTerrainCorrection(by));
  }
}
