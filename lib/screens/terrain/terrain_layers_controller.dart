import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/services/map/map_mbtiles_config.dart';
import 'package:speleoloc/services/map/mbtiles_isolate_reader.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/services/network/network_kind_probe.dart';
import 'package:speleoloc/services/protected_caves/cave_guard.dart';
import 'package:speleoloc/services/terrain_scene/online_map.dart';
import 'package:speleoloc/services/terrain_scene/own_map.dart';
import 'package:speleoloc/services/terrain_scene/terrain_map_source.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/constants.dart';

/// Why none of the caver's own maps can be laid over the ground.
enum OwnMapsLack {
  noFiles,

  /// The caver turned loading them off, for the surface map and so for here.
  notLoaded,

  /// There are files, but only with vector tiles, which the page cannot draw.
  onlyVector,
}

/// Why the map that was chosen is not drawn, and only the shading is.
enum TerrainMapProblem {
  /// It is an online map, and there is no network, or its server is silent.
  offline,

  /// It is an online map, whose maker would learn where a protected cave is,
  /// and the caver has not asked for it here.
  withheld,

  /// It is the caver's own file, and cannot be read.
  unreadable,
}

/// Which map lies over the 3D ground and whether other caves' entrances are
/// marked. The choice is kept on this phone, apart from the surface map's: a
/// map that suits one of the two may not suit the other.
class TerrainLayersController extends ChangeNotifier {
  TerrainLayersController({
    required IConfigurationRepository config,
    required Future<List<MbTilesDescriptor>> Function() scanMaps,
    required Stream<MbTilesFileChange> mapChanges,
    required NetworkKindProbe network,
    required http.Client client,
    required Future<CaveGuard> Function() readGuard,
  }) : _readGuard = readGuard,
       _config = config,
       _scanMaps = scanMaps,
       _network = network,
       _client = client {
    _changes = mapChanges.listen((change) => unawaited(_onFile(change)));
  }

  static final _log = AppLogger.of('TerrainLayersController');

  /// The choice of no map: the ground's own shading.
  static const String shadingId = 'shading';

  final IConfigurationRepository _config;
  final Future<List<MbTilesDescriptor>> Function() _scanMaps;
  final NetworkKindProbe _network;
  final http.Client _client;
  final Future<CaveGuard> Function() _readGuard;
  late final StreamSubscription<MbTilesFileChange> _changes;

  /// [shadingId], the id of an online map, or that of a file as on the
  /// surface map.
  String get chosenId => _chosenId;
  String _chosenId = shadingId;

  /// Whether the location of the cave in the view is protected.
  CaveGuard get guard => _guard;
  CaveGuard _guard = CaveGuard.unknown;

  /// The caver asked for an online map in this very view. Never kept: a yes
  /// for one cave says nothing about the next, nor about another day.
  bool _shownAnyway = false;

  /// What lies on the ground as far as the caver chose it: [chosenId], or the
  /// shading while that map is withheld.
  String get shownId =>
      _problem == TerrainMapProblem.withheld ? shadingId : _chosenId;

  bool get showOthers => _showOthers;
  bool _showOthers = true;

  /// The caver's own maps on this phone.
  List<MbTilesDescriptor> get ownMaps => _ownMaps;
  List<MbTilesDescriptor> _ownMaps = const [];

  /// Why there are no [ownMaps]; null when there are some.
  OwnMapsLack? get ownMapsLack => _ownMaps.isEmpty ? _ownMapsLack : null;
  OwnMapsLack _ownMapsLack = OwnMapsLack.noFiles;

  List<TileLayerSource> get onlineMaps => builtInTileSources;

  /// What is to be drawn over the shading; null for nothing.
  TerrainMapSource? get map => _map;
  TerrainMapSource? _map;

  TerrainMapProblem? get problem => _problem;
  TerrainMapProblem? _problem;

  /// What the chosen map is called.
  String? get chosenName =>
      findTileSourceById(_chosenId)?.name ?? _ownMap(_chosenId)?.displayName;

  MbTilesIsolateReader? _reader;

  /// Counts the choices: a file may take longer to open than the caver to
  /// choose another map.
  int _choices = 0;
  bool _disposed = false;

  MbTilesDescriptor? _ownMap(String id) => _ownMaps
      .where((file) => mbTilesBaseLayerId(file.fileName) == id)
      .firstOrNull;

  /// Reads the choice and the files. Never throws: the ground can be drawn
  /// without any of it.
  Future<void> load() async {
    try {
      final kept = await _config.readJson(
        terrainViewLayersKey,
        defaults: () => <String, dynamic>{},
      );
      _showOthers = kept['others'] != false;
      await _readFiles();
      if (kept['map'] case final String id) _chosenId = id;
    } catch (e, st) {
      _log.warning('The layers of the 3D terrain could not be read', e, st);
    }
    _guard = await _readGuard();
    if (_disposed) return;
    await _open();
  }

  Future<void> _readFiles() async {
    final config = MapMbTilesConfig.fromJson(
      await _config.readJson(
        mapMbtilesConfigKey,
        defaults: () => <String, dynamic>{},
      ),
    );
    final files = config.autoLoad
        ? await _scanMaps()
        : const <MbTilesDescriptor>[];
    _ownMaps = [
      for (final file in files)
        if (file.metadata.isRaster) file,
    ];
    _ownMapsLack = !config.autoLoad
        ? OwnMapsLack.notLoaded
        : files.isEmpty
        ? OwnMapsLack.noFiles
        : OwnMapsLack.onlyVector;
  }

  /// Choosing an online map is asking for it here, whatever cave this is: the
  /// choice is made below the words on what its maker sees.
  Future<void> choose(String id) async {
    _chosenId = id;
    if (findTileSourceById(id) != null) _shownAnyway = true;
    unawaited(_keep());
    await _open();
  }

  void setShowOthers(bool show) {
    _showOthers = show;
    unawaited(_keep());
    notifyListeners();
  }

  /// Has the chosen map drawn again after a [problem].
  Future<void> tryAgain() => _open();

  /// Has the map drawn that was withheld, for as long as this view is open.
  Future<void> showHere() {
    _shownAnyway = true;
    return _open();
  }

  Future<void> _open() async {
    final choice = ++_choices;
    TerrainMapSource? map;
    MbTilesIsolateReader? reader;
    TerrainMapProblem? problem;
    if (_ownMap(_chosenId) case final file?) {
      try {
        reader = await MbTilesIsolateReader.open(file.path);
        map = OwnMap(reader, credit: file.displayName);
      } catch (e, st) {
        _log.warning('A map file could not be opened', e, st);
        problem = TerrainMapProblem.unreadable;
      }
    } else if (findTileSourceById(_chosenId) case final source?) {
      if (_guard != CaveGuard.none && !_shownAnyway) {
        problem = TerrainMapProblem.withheld;
      } else if (await _network.current() == NetworkKind.none) {
        problem = TerrainMapProblem.offline;
      } else {
        late final OnlineMap online;
        map = online = OnlineMap(
          source,
          client: _client,
          onUnreachable: () => _onUnreachable(online),
        );
      }
    } else {
      // The file was deleted, or this build does not offer that map.
      _chosenId = shadingId;
    }
    if (_disposed || choice != _choices) {
      reader?.dispose();
      return;
    }
    final before = _reader;
    _reader = reader;
    _map = map;
    _problem = problem;
    notifyListeners();
    before?.dispose();
  }

  void _onUnreachable(OnlineMap map) {
    if (_disposed || !identical(map, _map)) return;
    _map = null;
    _problem = TerrainMapProblem.offline;
    notifyListeners();
  }

  Future<void> _onFile(MbTilesFileChange change) async {
    try {
      await _readFiles();
    } catch (e, st) {
      _log.warning('The map files could not be read again', e, st);
    }
    if (_disposed) return;
    if (mbTilesBaseLayerId(change.fileName) == _chosenId) {
      await _open();
    } else {
      notifyListeners();
    }
  }

  Future<void> _keep() async {
    try {
      await _config.writeJson(terrainViewLayersKey, {
        'map': _chosenId,
        'others': _showOthers,
      });
    } catch (e, st) {
      _log.warning('The layers of the 3D terrain were not kept', e, st);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_changes.cancel());
    _reader?.dispose();
    super.dispose();
  }
}
