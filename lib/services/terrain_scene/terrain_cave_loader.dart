import 'dart:io';

import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement_repository.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_exception.dart';
import 'package:speleoloc/services/cave_model/cave_model_locator.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/cave_place_flags.dart';

/// Why a cave cannot be drawn into the ground, each to be put right in its
/// own way.
enum TerrainCaveProblem {
  noModel,
  fileMissing,

  /// The survey file is damaged, or no survey file at all.
  damaged,

  /// A kind of survey file that only the 3D model viewer reads.
  unsupported,

  /// The survey file has no survey line.
  empty,

  /// More of a survey than the 3D view on a phone can hold.
  tooLarge,

  /// The survey gave nothing to draw for any other reason.
  notShown,

  noEntrance,
  noCoordinates,
  notMapped,
  stationNotInFile,
}

/// What there is to draw of one cave on the ground.
class TerrainCaveSubject {
  const TerrainCaveSubject({
    required this.model,
    required this.geometry,
    required this.placements,
    required this.problem,
    required this.entrances,
    this.isOneOfSeveral = false,
  });

  /// The survey model drawn, or the one its [problem] is about.
  final DocumentationFile? model;

  /// The cave has other survey models too, and nobody asked for this one.
  final bool isOneOfSeveral;
  final CaveGeometry? geometry;
  final EntrancePlacements? placements;

  /// Null exactly when the cave can be drawn.
  final TerrainCaveProblem? problem;

  /// The cave's entrances, those with coordinates and the main one first.
  final List<CavePlace> entrances;

  /// Where the cave is as far as is known without its survey model.
  CavePlace? get locatedEntrance {
    final first = entrances.firstOrNull;
    return first != null && _isLocated(first) ? first : null;
  }

  static bool _isLocated(CavePlace place) =>
      place.latitude != null && place.longitude != null;
}

/// Finds a cave's survey model, reads it and works out where it stands.
class TerrainCaveLoader {
  TerrainCaveLoader({
    required CaveModelLocator models,
    required ICavePlaceRepository places,
    required CaveGeometryCache geometry,
    required EntrancePlacementRepository placements,
    required Future<File?> Function(String fileName) findFile,
  }) : _models = models,
       _places = places,
       _geometry = geometry,
       _placements = placements,
       _findFile = findFile;

  static final _log = AppLogger.of('TerrainCaveLoader');

  final CaveModelLocator _models;
  final ICavePlaceRepository _places;
  final CaveGeometryCache _geometry;
  final EntrancePlacementRepository _placements;
  final Future<File?> Function(String fileName) _findFile;

  /// The cave with [model], or with the first of its models that can be
  /// drawn. When none can, the problem is that of the cave's first model,
  /// which is the one the other screens open.
  Future<TerrainCaveSubject> load(
    Uuid caveUuid, {
    DocumentationFile? model,
  }) async {
    final entrances = [
      for (final place in await _places.getCavePlaces(caveUuid))
        if (place.isAnyEntrance) place,
    ]..sort((a, b) => _rank(a).compareTo(_rank(b)));
    final models = model == null ? await _models.modelsOf(caveUuid) : [model];
    TerrainCaveSubject? first;
    for (final candidate in models) {
      final subject = await _read(
        caveUuid,
        candidate,
        entrances,
        isOneOfSeveral: models.length > 1,
      );
      if (subject.problem == null) return subject;
      first ??= subject;
    }
    return first ??
        TerrainCaveSubject(
          model: null,
          geometry: null,
          placements: null,
          problem: TerrainCaveProblem.noModel,
          entrances: entrances,
        );
  }

  static int _rank(CavePlace place) =>
      (TerrainCaveSubject._isLocated(place) ? 0 : 2) +
      (place.isMainEntrance == 1 ? 0 : 1);

  Future<TerrainCaveSubject> _read(
    Uuid caveUuid,
    DocumentationFile model,
    List<CavePlace> entrances, {
    required bool isOneOfSeveral,
  }) async {
    TerrainCaveSubject subject({
      CaveGeometry? geometry,
      EntrancePlacements? placements,
      TerrainCaveProblem? problem,
    }) => TerrainCaveSubject(
      model: model,
      geometry: geometry,
      placements: placements,
      problem: problem,
      entrances: entrances,
      isOneOfSeveral: isOneOfSeveral,
    );

    final CaveGeometry geometry;
    try {
      final file = await _findFile(model.fileName);
      if (file == null) return subject(problem: TerrainCaveProblem.fileMissing);
      final format = await SurveyModelFormat.of(file);
      if (format == null) return subject(problem: TerrainCaveProblem.damaged);
      geometry = await _geometry.open(file, format);
    } on SurveyGeometryException catch (e) {
      _log.warning('a survey model gave no geometry: $e');
      return subject(
        // Not a switch over all: a reason added to the readers still has a
        // text here.
        problem:
            const {
              SurveyGeometryFailure.damaged: TerrainCaveProblem.damaged,
              SurveyGeometryFailure.unsupported: TerrainCaveProblem.unsupported,
              SurveyGeometryFailure.empty: TerrainCaveProblem.empty,
              SurveyGeometryFailure.tooLarge: TerrainCaveProblem.tooLarge,
            }[e.failure] ??
            TerrainCaveProblem.notShown,
      );
    }
    final placements = await _placements.find(
      caveUuid: caveUuid,
      modelUuid: model.uuid,
      line: geometry.centreline,
      fileSha256: geometry.sha256Hex,
    );
    return subject(
      geometry: geometry,
      placements: placements,
      problem: switch (placements.problem) {
        null => null,
        EntrancePlacementProblem.noEntrance => TerrainCaveProblem.noEntrance,
        EntrancePlacementProblem.noCoordinates =>
          TerrainCaveProblem.noCoordinates,
        EntrancePlacementProblem.notMapped => TerrainCaveProblem.notMapped,
        EntrancePlacementProblem.stationNotInFile =>
          TerrainCaveProblem.stationNotInFile,
      },
    );
  }
}
