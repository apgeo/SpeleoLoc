import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/cave_geometry/survey_foot.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/clock.dart';

/// Finds the entrances that place a cave's survey model, and keeps the
/// caver's corrections on this device.
class EntrancePlacementRepository {
  EntrancePlacementRepository(
    this._db, {
    required ICavePlaceRepository places,
    required IPlaceStationMappingRepository mappings,
    Clock clock = const SystemClock(),
  }) : _places = places,
       _mappings = mappings,
       _clock = clock;

  final AppDatabase _db;
  final ICavePlaceRepository _places;
  final IPlaceStationMappingRepository _mappings;
  final Clock _clock;

  /// The entrances of [caveUuid] that say where the model in [modelUuid],
  /// whose survey line is [line], stands. [fileSha256] is of the very file
  /// the line was read from (`CaveGeometry.sha256Hex`), which the hash kept
  /// with the document need not be.
  Future<EntrancePlacements> find({
    required Uuid caveUuid,
    required Uuid modelUuid,
    required SurveyCentreline line,
    required String fileSha256,
  }) async => EntrancePlacements.of(
    places: await _places.getCavePlaces(caveUuid),
    mappings: await _mappings.mappingsForModel(modelUuid),
    saved: await (_db.select(
      _db.caveModelPlacement,
    )..where((t) => t.documentationFileUuid.equalsValue(modelUuid))).get(),
    line: line,
    fileSha256: fileSha256,
  );

  /// The point the model in [modelUuid] is set on the ground by when its
  /// survey says where the cave is but not how high.
  Future<SurveyFoot> footOf({
    required Uuid caveUuid,
    required Uuid modelUuid,
    required SurveyCentreline line,
  }) async => SurveyFoot.of(
    places: await _places.getCavePlaces(caveUuid),
    mappings: await _mappings.mappingsForModel(modelUuid),
    line: line,
  );

  /// Keeps [correction] for [entrance] and makes it the one its model stands
  /// by. [PlacementCorrection.none] undoes a correction, or chooses the
  /// entrance without one.
  ///
  /// Returns false, keeping nothing, when the entrance is no longer mapped
  /// to the model: a sync may have removed the mapping meanwhile.
  Future<bool> save(
    PlacementEntrance entrance,
    PlacementCorrection correction,
  ) => _db.transaction(() async {
    final mappings = await _mappings.mappingsForModel(entrance.modelUuid);
    if (!mappings.any((m) => m.cavePlaceUuid == entrance.placeUuid)) {
      return false;
    }
    final last = _db.caveModelPlacement.updatedAt.max();
    final latest =
        await (_db.selectOnly(_db.caveModelPlacement)
              ..addColumns([last])
              ..where(
                _db.caveModelPlacement.documentationFileUuid.equalsValue(
                  entrance.modelUuid,
                ),
              ))
            .map((row) => row.read(last))
            .getSingle();
    await _db
        .into(_db.caveModelPlacement)
        .insertOnConflictUpdate(
          CaveModelPlacementCompanion.insert(
            documentationFileUuid: entrance.modelUuid,
            cavePlaceUuid: entrance.placeUuid,
            turnDegrees: correction.turnDegrees,
            shiftEast: correction.shiftEast,
            shiftNorth: correction.shiftNorth,
            shiftUp: correction.shiftUp,
            // Of the entrance as the caver saw it, not as it is by now.
            entranceCheck: entrance.entranceCheck,
            // Which entrance was saved last is read from this, so it goes
            // on from there also after the phone's clock was set back.
            updatedAt: math.max(_clock.nowMs(), (latest ?? 0) + 1),
          ),
        );
    return true;
  });
}
