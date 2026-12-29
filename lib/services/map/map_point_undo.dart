import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geo_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';

enum MapPointUndoResult {
  /// The point is back as it was.
  undone,

  /// The point was edited again in the meantime; the newer value stays.
  changedSince,

  /// The place or the map no longer exists.
  gone,
}

/// One edit of a point on a map that can still be taken back. It holds no
/// widget, so it works after the page that made the edit is closed.
abstract interface class MapPointUndo {
  /// Puts the earlier state back, unless the point is no longer as the edit
  /// left it. The write is an ordinary edit, change log included.
  Future<MapPointUndoResult> run();
}

/// Edits the points of cave places, on survey images and on the surface map,
/// and hands back what it takes to undo each edit.
class MapPointEdits {
  MapPointEdits(this._db, this._definitions, this._places, this._geo);

  final AppDatabase _db;
  final IDefinitionRepository _definitions;
  final ICavePlaceRepository _places;
  final CaveGeoService _geo;

  /// Stores the point of a place on a survey image. There is no undo when it
  /// was stored on that very pixel already.
  Future<({CavePlaceToRasterMapDefinition saved, SurveyPointUndo? undo})>
  saveSurveyPoint(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
    double imageX,
    double imageY,
  ) => _db.transaction(() async {
    final earlier = await _definitions.findDefinition(
      cavePlaceUuid,
      rasterMapUuid,
    );
    final saved = await _definitions.saveDefinition(
      cavePlaceUuid,
      rasterMapUuid,
      imageX,
      imageY,
    );
    final undo = SurveyPointUndo._(
      this,
      cavePlaceUuid: cavePlaceUuid,
      rasterMapUuid: rasterMapUuid,
      earlier: earlier,
      left: saved,
    );
    return (saved: saved, undo: _samePoint(earlier, saved) ? null : undo);
  });

  /// Removes the point of a place from a survey image; null when it had none.
  Future<SurveyPointUndo?> removeSurveyPoint(
    Uuid cavePlaceUuid,
    Uuid rasterMapUuid,
  ) => _db.transaction(() async {
    final earlier = await _definitions.findDefinition(
      cavePlaceUuid,
      rasterMapUuid,
    );
    if (earlier == null) return null;
    await _definitions.deleteDefinition(cavePlaceUuid, rasterMapUuid);
    return SurveyPointUndo._(
      this,
      cavePlaceUuid: cavePlaceUuid,
      rasterMapUuid: rasterMapUuid,
      earlier: earlier,
      left: null,
    );
  });

  /// Moves a place on the surface map. There is no undo when it was there
  /// already.
  Future<PlaceMoveUndo?> movePlace(
    Uuid cavePlaceUuid, {
    required double latitude,
    required double longitude,
  }) => _db.transaction(() async {
    final earlier = await _places.findById(cavePlaceUuid);
    await _geo.setPlaceLocation(
      cavePlaceUuid: cavePlaceUuid,
      latitude: latitude,
      longitude: longitude,
    );
    final left = await _places.findById(cavePlaceUuid);
    if (earlier == null || left == null || _sameSpot(earlier, left)) {
      return null;
    }
    return PlaceMoveUndo._(this, earlier: earlier, left: left);
  });

  Future<bool> _mapExists(Uuid uuid) async {
    final map = await (_db.select(
      _db.rasterMaps,
    )..where((m) => m.uuid.equalsValue(uuid))).getSingleOrNull();
    return map != null;
  }

  static bool _samePoint(
    CavePlaceToRasterMapDefinition? a,
    CavePlaceToRasterMapDefinition? b,
  ) =>
      (a == null) == (b == null) &&
      a?.xCoordinate == b?.xCoordinate &&
      a?.yCoordinate == b?.yCoordinate;

  static bool _sameSpot(CavePlace a, CavePlace b) =>
      a.latitude == b.latitude && a.longitude == b.longitude;
}

/// Takes back the saving or removing of a point on a survey image.
class SurveyPointUndo implements MapPointUndo {
  SurveyPointUndo._(
    this._edits, {
    required this.cavePlaceUuid,
    required this.rasterMapUuid,
    required CavePlaceToRasterMapDefinition? earlier,
    required CavePlaceToRasterMapDefinition? left,
  }) : _earlier = earlier,
       _left = left;

  final MapPointEdits _edits;
  final Uuid cavePlaceUuid;
  final Uuid rasterMapUuid;
  final CavePlaceToRasterMapDefinition? _earlier;
  final CavePlaceToRasterMapDefinition? _left;

  /// Whether the place had a point on the map before the edit.
  bool get hadPoint => _earlier != null;

  @override
  Future<MapPointUndoResult> run() => _edits._db.transaction(() async {
    if (await _edits._places.findById(cavePlaceUuid) == null ||
        !await _edits._mapExists(rasterMapUuid)) {
      return MapPointUndoResult.gone;
    }
    final now = await _edits._definitions.findDefinition(
      cavePlaceUuid,
      rasterMapUuid,
    );
    if (!MapPointEdits._samePoint(now, _left)) {
      return MapPointUndoResult.changedSince;
    }
    final earlier = _earlier;
    if (earlier == null) {
      await _edits._definitions.deleteDefinition(cavePlaceUuid, rasterMapUuid);
    } else {
      await _edits._definitions.restoreDefinition(earlier);
    }
    return MapPointUndoResult.undone;
  });
}

/// Takes back a move on the surface map. A move writes the latitude and the
/// longitude only, so those are all it puts back: the altitude is still the
/// one from before the move, or one entered since.
class PlaceMoveUndo implements MapPointUndo {
  PlaceMoveUndo._(
    this._edits, {
    required CavePlace earlier,
    required CavePlace left,
  }) : _earlier = earlier,
       _left = left;

  final MapPointEdits _edits;
  final CavePlace _earlier;
  final CavePlace _left;

  @override
  Future<MapPointUndoResult> run() => _edits._db.transaction(() async {
    final now = await _edits._places.findById(_earlier.uuid);
    if (now == null) return MapPointUndoResult.gone;
    if (!MapPointEdits._sameSpot(now, _left)) {
      return MapPointUndoResult.changedSince;
    }
    await _edits._places.updateCavePlace(
      _earlier.uuid,
      CavePlacesCompanion(
        latitude: Value(_earlier.latitude),
        longitude: Value(_earlier.longitude),
      ),
    );
    return MapPointUndoResult.undone;
  });
}
