import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/terrain/terrain_drawn_cave.dart';
import 'package:speleoloc/screens/terrain/terrain_ground.dart';
import 'package:speleoloc/screens/terrain/terrain_layers_controller.dart';
import 'package:speleoloc/screens/terrain/terrain_placed_cave.dart';
import 'package:speleoloc/screens/terrain/terrain_surveyed_cave.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement_repository.dart';
import 'package:speleoloc/services/terrain/areas/terrain_area_store.dart';
import 'package:speleoloc/services/terrain/areas/terrain_grid.dart';
import 'package:speleoloc/services/terrain/areas/terrain_tile_source.dart';
import 'package:speleoloc/services/terrain/convert/tile_ids.dart';
import 'package:speleoloc/services/terrain_scene/other_entrances.dart';
import 'package:speleoloc/services/terrain_scene/terrain_cave_loader.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_command.dart';
import 'package:speleoloc/services/terrain_scene/terrain_scene_event.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/widgets/terrain_view/terrain_view_controller.dart';

enum TerrainScenePhase {
  /// The cave and the ground are being read.
  loading,

  /// They could not be read.
  unreadable,

  /// Nothing says where the cave is.
  noPlace,

  /// The ground of that place is not on this phone.
  noGround,

  /// The view is up, or coming up.
  open,

  /// The view ended with [TerrainSceneController.failure].
  failed,
}

/// What the 3D terrain screen shows: it reads the cave and the ground, tells
/// the view what to draw, and keeps what the view answers.
class TerrainSceneController extends ChangeNotifier {
  TerrainSceneController({
    required TerrainAreaStore areas,
    required TerrainCaveLoader caves,
    required EntrancePlacementRepository placements,
    required OtherEntrances others,
    required this.layers,
    required this.pageTimeout,
    this.caveUuid,
    this.model,
    WorldPoint? spot,
  }) : _caves = caves,
       _placements = placements,
       _others = others,
       _givenSpot = spot {
    _ground = TerrainGround(
      areas,
      place: () => this.spot,
      onChanged: _onGroundChanged,
    );
    layers.addListener(_onLayersChanged);
  }

  static final _log = AppLogger.of('TerrainSceneController');

  final TerrainCaveLoader _caves;
  final EntrancePlacementRepository _placements;
  final OtherEntrances _others;
  final WorldPoint? _givenSpot;

  /// The maps and marks chosen for this view. Not closed with this.
  final TerrainLayersController layers;
  late final TerrainGround _ground;

  /// How long the page may take to come up.
  final Duration pageTimeout;
  final Uuid? caveUuid;

  /// The survey model asked for; the cave's own choice when null.
  final DocumentationFile? model;

  /// Reaches the view that is up.
  final TerrainViewController view = TerrainViewController();

  TerrainScenePhase get phase => _phase;
  TerrainScenePhase _phase = TerrainScenePhase.loading;

  /// Why the view ended, in [TerrainScenePhase.failed].
  TerrainSceneFailure? get failure => _failure;
  TerrainSceneFailure? _failure;

  /// Counts the views built. One that ended or was parked cannot be used
  /// again, so each gets a number, and a widget, of its own.
  int get viewNumber => _viewNumber;
  int _viewNumber = 0;

  /// What was found of the cave; null when the screen shows only a place.
  TerrainCaveSubject? get subject => _subject;
  TerrainCaveSubject? _subject;

  /// Null when there is no cave to draw.
  TerrainDrawnCave? get cave => _cave;
  TerrainDrawnCave? _cave;

  /// [cave] when it hangs on an entrance and can be moved by hand; null also
  /// for one that stands where its survey puts it.
  TerrainPlacedCave? get movableCave => switch (_cave) {
    final TerrainPlacedCave cave => cave,
    _ => null,
  };

  /// The page could not read the cave's survey line.
  bool get caveFailed => _caveFailed;
  bool _caveFailed = false;

  /// The page draws the cave only once it knows the height of the ground there.
  bool get caveWaits => _caveWaits;
  bool _caveWaits = false;

  /// There is a cave in the picture, or on its way there.
  bool get showsCave => _cave != null && !_caveFailed && !_caveWaits;

  /// What became of the walls; null until the cave is drawn.
  TerrainWallsState? get walls => _walls;
  TerrainWallsState? _walls;

  /// The system took the graphics, and the page is building the scene again.
  bool get isRebuilding => _rebuilding;
  bool _rebuilding = false;

  /// How the ground over the cave is, as the page says.
  TerrainSurfaceChanged? get surface => _surface;
  TerrainSurfaceChanged? _surface;

  TerrainSurfaceMode get surfaceMode => _surfaceMode;
  TerrainSurfaceMode _surfaceMode = TerrainSurfaceMode.overlay;
  bool get showWalls => _showWalls;
  bool _showWalls = true;
  bool get showLine => _showLine;
  bool _showLine = true;

  /// Of all the caves on this phone but this one.
  List<NamedEntrance> _otherEntrances = const [];

  /// The map the page was last given.
  TerrainMapSource? _sentMap;

  /// How high the ground it was last given counts sea level.
  double _sentOffsetM = 0;
  late bool _sentOthers;

  bool _groundDrawn = false;
  Timer? _pageTimer;
  bool _disposed = false;
  int _loads = 0;

  /// Whether something is still on its way to the picture.
  bool get isBusy =>
      _phase == TerrainScenePhase.open &&
      (!_groundDrawn || _rebuilding || (_cave?.isOnItsWay ?? false));

  /// Of everything that is drawn: the ground, then the map over it.
  List<GroundCredit> get credits => [
    ...?_ground.tiles?.credits,
    if (layers.map case final map?)
      (text: map.credit, licence: null, link: null),
  ];

  /// The source of the ground drawn; null without any.
  String? get groundSourceId => _ground.tiles?.sourceId;

  /// The squares to download for this place; empty where there is no ground.
  ///
  /// Only the one it stands in, and that of the point its height is read
  /// from. Offering the next one too because the cave is near its edge would
  /// tell the ground's source just that.
  Set<GroundTileId> get missingSquares => {
    for (final at in _groundNeeded)
      if (!_ground.covers(at)) ?TerrainGrid.cellAt(at.latitude, at.longitude),
  };

  /// The cave's own ground is here, and only that under the point its height
  /// is read from is not.
  bool get lacksOnlyHeight => switch (spot) {
    final spot? => _ground.covers(spot) && !_isCovered,
    null => false,
  };

  List<WorldPoint> get _groundNeeded => [?spot, ?_cave?.heightFrom];

  bool get _isCovered => _groundNeeded.every(_ground.covers);

  /// The place the view is about.
  WorldPoint? get spot {
    if (_cave case final cave?) return cave.spot;
    if (_givenSpot != null) return _givenSpot;
    final entrance = _subject?.locatedEntrance;
    return entrance == null
        ? null
        : WorldPoint(
            longitude: entrance.longitude!,
            latitude: entrance.latitude!,
          );
  }

  /// Reads the cave and the ground, afresh each time, and opens a new view.
  Future<void> load() async {
    final load = ++_loads;
    bool superseded() => _disposed || load != _loads;
    _leaveView(TerrainScenePhase.loading);
    try {
      final subject = switch (caveUuid) {
        final uuid? => await _caves.load(uuid, model: model),
        null => null,
      };
      if (superseded()) return;
      _subject = subject;
      _caveFailed = false;
      _cave = subject != null && subject.problem == null
          ? _caveOf(subject)
          : null;
      await _ground.open();
      await _loadLayers();
    } catch (e, st) {
      _log.warning('the terrain view could not be prepared', e, st);
      if (!superseded()) _leaveView(TerrainScenePhase.unreadable);
      return;
    }
    if (superseded()) return;
    _decide();
  }

  TerrainDrawnCave _caveOf(TerrainCaveSubject subject) =>
      switch (subject.surveyed) {
        final surveyed? => TerrainSurveyedCave(
          subject.geometry!,
          surveyed,
          _send,
          groundedAt: subject.foot,
        ),
        null => TerrainPlacedCave(
          subject.geometry!,
          subject.placements!,
          _send,
        ),
      };

  Future<void> _loadLayers() async {
    await layers.load();
    try {
      _otherEntrances = await _others.beside(caveUuid);
    } on Exception catch (e, st) {
      // This cave can be looked at without them.
      _log.warning('the entrances of other caves were not read', e, st);
    }
  }

  /// Takes the view off the screen, so that another 3D view does not have to
  /// share the phone's graphics memory with it. [load] brings it back.
  void park() {
    _loads++;
    _leaveView(TerrainScenePhase.loading);
  }

  void _decide() {
    if (spot == null) {
      _leaveView(TerrainScenePhase.noPlace);
    } else if (!_isCovered) {
      _leaveView(TerrainScenePhase.noGround);
    } else {
      _openView();
    }
  }

  void _openView() {
    _leaveView(TerrainScenePhase.open);
    _viewNumber++;
    _timePage();
    notifyListeners();
  }

  /// A page whose script does not even start can report nothing.
  void _timePage() {
    _pageTimer?.cancel();
    _pageTimer = Timer(pageTimeout, () {
      _fail(
        const TerrainSceneFailed(
          TerrainSceneFailure.page,
          message: 'the page did not come up in time',
        ),
      );
    });
  }

  void _leaveView(TerrainScenePhase phase) {
    _pageTimer?.cancel();
    _phase = phase;
    _failure = null;
    _groundDrawn = false;
    _pageReady = false;
    _rebuilding = false;
    _surface = null;
    _walls = null;
    _caveWaits = false;
    notifyListeners();
  }

  /// Completes when the view asks for nothing of the ground before.
  Future<void> _onGroundChanged() async {
    switch (_phase) {
      case TerrainScenePhase.open when _isCovered:
        _groundDrawn = false;
        // From this call on the view is given the new tiles only.
        _openGround();
        // Other caves may lie on it.
        _sendEntrances();
        notifyListeners();
        return;
      case TerrainScenePhase.open || TerrainScenePhase.noGround:
        _decide();
      case TerrainScenePhase.loading ||
          TerrainScenePhase.unreadable ||
          TerrainScenePhase.noPlace ||
          TerrainScenePhase.failed:
    }
    // The view, if there was one, leaves with the next frame.
    await WidgetsBinding.instance.endOfFrame;
  }

  // ----------------------------------------------------- what the page says

  void onEvent(TerrainSceneEvent event) {
    if (_phase != TerrainScenePhase.open) return;
    switch (event) {
      case TerrainPageReopened():
        _groundDrawn = false;
        _pageReady = false;
        _timePage();
      case TerrainSceneReady():
        _pageTimer?.cancel();
        _sendScene();
      case TerrainGroundDrawn(:final webglVersion, :final renderer):
        _log.info('ground drawn, WebGL $webglVersion, $renderer');
        // Only now is the height of the ground there known.
        if (!_groundDrawn && _cave == null && !_flown) flyHome();
        _groundDrawn = true;
      case TerrainCaveDrawn(:final walls):
        _walls = walls;
        _caveFailed = _caveWaits = false;
        _cave?.arrived();
      case TerrainCaveWaits():
        final isNews = !_caveWaits;
        _caveWaits = true;
        _cave?.arrived();
        // The camera went to a cave at sea level.
        if (isNews) flyHome();
      case TerrainSurfaceChanged():
        _surface = event;
      case TerrainGraphicsLost():
        _rebuilding = true;
      case TerrainGraphicsRecovered():
        _rebuilding = false;
      case TerrainSceneFailed(failure: TerrainSceneFailure.cave):
        _log.warning('the cave could not be drawn: ${event.message}');
        _caveFailed = true;
        _cave?.arrived();
        flyHome();
      case TerrainSceneFailed():
        _fail(event);
        return;
      case TerrainEntranceTapped():
        return;
    }
    _sendMap();
    notifyListeners();
  }

  void _onLayersChanged() {
    if (_phase == TerrainScenePhase.open && _pageReady) {
      _sendMap();
      if (_sentOthers != layers.showOthers) _sendEntrances();
    }
    notifyListeners();
  }

  /// Gives the page the chosen map, but not before ground and cave stand: the
  /// page finds the cave's height by waiting until all in sight has arrived,
  /// and a slow network must not hold that up.
  void _sendMap() {
    if (!_groundDrawn || (_cave?.isOnItsWay ?? false)) return;
    final map = layers.map;
    if (identical(map, _sentMap)) return;
    _sentMap = map;
    _send(SetTerrainMap(map));
  }

  void _openGround({GeoBounds? lookAt}) {
    final tiles = _ground.tiles!;
    _send(OpenTerrain(tiles, lookAt: lookAt));
    if (tiles.heightOffsetM == _sentOffsetM) return;
    _sentOffsetM = tiles.heightOffsetM;
    // Ground of another source came in its place, with other heights.
    _cave?.draw();
  }

  void _sendEntrances() {
    _sentOthers = layers.showOthers;
    _send(SetTerrainEntrances(_entrances()));
  }

  void _fail(TerrainSceneFailed event) {
    _log.warning('the view ended, ${event.failure.name}: ${event.message}');
    _leaveView(TerrainScenePhase.failed);
    _failure = event.failure;
    notifyListeners();
  }

  /// The camera has been sent to the place since the page came up.
  bool _flown = false;

  /// The page has been told the scene since it came up.
  bool _pageReady = false;

  /// All of it: the page remembers nothing from one opening to the next.
  void _sendScene() {
    _flown = false;
    _groundDrawn = false;
    _pageReady = true;
    _sentMap = null;
    final spot = this.spot!;
    _sentOffsetM = _ground.tiles!.heightOffsetM;
    _openGround(lookAt: _around(spot));
    _send(SetTerrainSurface(_surfaceMode));
    _send(SetTerrainCaveParts(walls: _showWalls, line: _showLine));
    _sendEntrances();
    if (_cave case final cave?) {
      cave.draw();
      flyHome();
    }
  }

  static GeoBounds _around(WorldPoint spot) => (
    west: spot.longitude - 0.04,
    south: spot.latitude - 0.03,
    east: spot.longitude + 0.04,
    north: spot.latitude + 0.03,
  );

  /// The entrances the cave can hang on. When it hangs on none, all that have
  /// coordinates: beside a cave that stands by its survey they show how well
  /// the two agree, and without a cave they show where it is. Then, if they
  /// are wanted, those of other caves on the ground drawn.
  List<TerrainEntrance> _entrances() => [
    if (movableCave case final cave?)
      for (final entrance in cave.entrances)
        TerrainEntrance(
          id: '${entrance.placeUuid}',
          longitude: entrance.longitude,
          latitude: entrance.latitude,
          isMain: entrance.isMain,
        )
    else
      for (final place in _subject?.entrances ?? const <CavePlace>[])
        if (place.latitude != null && place.longitude != null)
          TerrainEntrance(
            id: '${place.uuid}',
            longitude: place.longitude!,
            latitude: place.latitude!,
            isMain: place.isMainEntrance == 1,
          ),
    if (layers.showOthers)
      for (final entrance in _otherEntrances)
        if (_ground.covers(
          WorldPoint(
            longitude: entrance.longitude,
            latitude: entrance.latitude,
          ),
        ))
          TerrainEntrance(
            id: '${entrance.uuid}',
            longitude: entrance.longitude,
            latitude: entrance.latitude,
            isOther: true,
          ),
  ];

  /// The name of the entrance the page calls [id].
  String? entranceTitle(String id) =>
      _subject?.entrances
          .where((place) => '${place.uuid}' == id)
          .firstOrNull
          ?.title ??
      _otherEntrances
          .where((entrance) => '${entrance.uuid}' == id)
          .firstOrNull
          ?.label;

  void _send(TerrainSceneCommand command) => unawaited(_sendNow(command));

  Future<void> _sendNow(TerrainSceneCommand command) async {
    try {
      await view.send(command);
    } on Exception catch (e, st) {
      // The page is going, or being opened anew and then told everything.
      _log.fine('a command did not reach the page', e, st);
    }
  }

  // --------------------------------------------------- what the caver asks

  void setSurfaceMode(TerrainSurfaceMode mode) {
    _surfaceMode = mode;
    _send(SetTerrainSurface(mode));
    notifyListeners();
  }

  void setParts({bool? walls, bool? line}) {
    _showWalls = walls ?? _showWalls;
    _showLine = line ?? _showLine;
    _send(SetTerrainCaveParts(walls: _showWalls, line: _showLine));
    notifyListeners();
  }

  void turnNorthUp() => _send(const FlyToTerrain(NorthUp()));

  /// To the whole cave, or to the place when no cave is drawn: the one its
  /// height is read from, if that is what is missing.
  void flyHome() {
    _flown = true;
    if (showsCave) {
      _send(const FlyToTerrain(WholeCave()));
    } else if ((_cave?.heightFrom ?? spot) case final spot?) {
      _send(
        FlyToTerrain(
          TerrainPlace(longitude: spot.longitude, latitude: spot.latitude),
        ),
      );
    }
  }

  /// Runs [change] on the cave, which tells the page itself.
  void changeCave(void Function(TerrainPlacedCave cave) change) {
    final cave = movableCave;
    if (cave == null) return;
    change(cave);
    notifyListeners();
  }

  /// Keeps where the cave stands now. False when its entrance no longer says
  /// where the model is; the cave is then as it was last saved.
  Future<bool> savePlacement() async {
    final cave = movableCave!;
    final kept = await _placements.save(cave.entrance, cave.correction);
    final found = await _placements.find(
      caveUuid: caveUuid!,
      modelUuid: _subject!.model!.uuid,
      line: cave.geometry.centreline,
      fileSha256: cave.geometry.sha256Hex,
    );
    if (_disposed || !identical(cave, _cave)) return kept;
    if (found.chosen == null) {
      // The last usable entrance went, by a sync: find out what is left.
      await load();
    } else {
      cave.saved(found);
      notifyListeners();
    }
    return kept;
  }

  @override
  void dispose() {
    _disposed = true;
    layers.removeListener(_onLayersChanged);
    _pageTimer?.cancel();
    unawaited(_ground.dispose());
    super.dispose();
  }
}
