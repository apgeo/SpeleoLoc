import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/utils/cave_place_flags.dart';

/// Why no entrance of a cave can place its model, each to be put right in
/// its own way.
///
/// In the order an entrance is looked at: when the entrances of a cave fail
/// for different reasons, the last of them here is given, which is the one
/// closest to a placed model.
enum EntrancePlacementProblem {
  noEntrance,
  noCoordinates,

  /// No entrance with coordinates is mapped to a station of this model.
  notMapped,

  /// The mapped station is not in the model's file, which may be another
  /// version than the one it was mapped in.
  stationNotInFile,
}

/// The point of [line] a place is mapped to: its station, or the end of the
/// wall shot from there. Null when the station is not in this file.
SurveyPoint? mappedPoint(CavePlaceModelStation mapping, SurveyCentreline line) {
  final station = line.stationNamed(mapping.station)?.position;
  if (station == null) return null;
  return SurveyPoint(
    station.x + (mapping.splayEast ?? 0),
    station.y + (mapping.splayNorth ?? 0),
    station.z + (mapping.splayUp ?? 0),
  );
}

/// An entrance that says where a survey model stands: it has coordinates,
/// and is mapped to a station of the model's file.
class PlacementEntrance {
  PlacementEntrance._(
    this._place,
    this._mapping,
    this._fileSha256, {
    required this.filePoint,
    required CaveModelPlacementData? saved,
  }) : longitude = _place.longitude!,
       latitude = _place.latitude!,
       _saved = saved;

  final CavePlace _place;
  final CavePlaceModelStation _mapping;
  final String _fileSha256;
  final CaveModelPlacementData? _saved;

  Uuid get placeUuid => _place.uuid;

  /// The document of the survey model.
  Uuid get modelUuid => _mapping.documentationFileUuid;
  String get title => _place.title;
  bool get isMain => _place.isMainEntrance == 1;

  final double longitude;
  final double latitude;

  /// The entrance in the file's own coordinates.
  final SurveyPoint filePoint;

  /// What the caver saved for this entrance, or no correction.
  late final PlacementCorrection correction = switch (_saved) {
    final saved? => PlacementCorrection(
      turnDegrees: saved.turnDegrees,
      shiftEast: saved.shiftEast,
      shiftNorth: saved.shiftNorth,
      shiftUp: saved.shiftUp,
    ),
    null => PlacementCorrection.none,
  };

  /// Whether the entrance's coordinates, the station it is mapped to or the
  /// model's file are others than when [correction] was saved. The
  /// correction still counts; saving it again settles it.
  bool get needsCheck =>
      correction != PlacementCorrection.none &&
      _saved!.entranceCheck != entranceCheck;

  /// A check value over the entrance's coordinates, its station and the
  /// content of the model's file: the same station can lie elsewhere, or the
  /// whole cave be turned, in a file that took the place of another.
  ///
  /// The rows' change stamps would not do: a new title moves them, and so do
  /// a sync and the renumbering of a cave sent again to a server. Kept to
  /// 16 bits on purpose. The coordinates can be withdrawn while the
  /// correction stays, and a longer value could be tried against every spot
  /// of a hillside until one fits. The price is that one change in 65,536
  /// goes unnoticed.
  late final int entranceCheck = _checkOf(_place, _mapping, _fileSha256);

  static int _checkOf(
    CavePlace place,
    CavePlaceModelStation mapping,
    String fileSha256,
  ) {
    // To the centimetre: a value that went through a server and back may
    // differ in its last digits.
    int degrees(double value) => (value * 1e7).round();
    int? metres(double? value) => value == null ? null : (value * 100).round();
    final digest = sha256.convert(
      utf8.encode(
        jsonEncode([
          degrees(place.longitude!),
          degrees(place.latitude!),
          mapping.station,
          metres(mapping.splayEast),
          metres(mapping.splayNorth),
          metres(mapping.splayUp),
          fileSha256,
        ]),
      ),
    );
    return digest.bytes[0] << 8 | digest.bytes[1];
  }

  /// Where the model stands when this entrance is at its coordinates, moved
  /// and turned by [correction], or by the saved one when that is null.
  ///
  /// [groundHeightM] is the height of the ground as it is drawn where the
  /// entrance then stands, its shift included. Without it the placement has
  /// no heights yet, but already says which spot to ask the height of. The
  /// altitude stored for the entrance is not used: it would leave the cave
  /// hanging above the drawn ground, or sunk below it.
  CavePlacement placement({
    double? groundHeightM,
    PlacementCorrection? correction,
  }) {
    final by = correction ?? this.correction;
    final perMetre = degreesPerMetreAt(latitude);
    return CavePlacement(
      filePoint: filePoint,
      longitude: longitude + by.shiftEast * perMetre.east,
      latitude: latitude + by.shiftNorth * perMetre.north,
      altitudeM: groundHeightM == null ? null : groundHeightM + by.shiftUp,
      turnDegrees: by.turnDegrees,
      horizontalScale: 1,
      basis: CavePlacementBasis.approximate,
    );
  }
}

/// The entrances of one cave that can place one of its survey models.
class EntrancePlacements {
  const EntrancePlacements._(this.entrances, this.chosen, this.problem);

  /// Works them out from the cave's [places], the [mappings] of the model,
  /// what was [saved] for it, its [line] and the SHA-256 of the file that
  /// line was read from.
  factory EntrancePlacements.of({
    required Iterable<CavePlace> places,
    required Iterable<CavePlaceModelStation> mappings,
    required Iterable<CaveModelPlacementData> saved,
    required SurveyCentreline line,
    required String fileSha256,
  }) {
    final mappingOf = {for (final m in mappings) m.cavePlaceUuid: m};
    final savedOf = {for (final s in saved) s.cavePlaceUuid: s};
    final entrances = <PlacementEntrance>[];
    var problem = EntrancePlacementProblem.noEntrance;
    void failed(EntrancePlacementProblem reason) {
      if (reason.index > problem.index) problem = reason;
    }

    for (final place in places) {
      if (!place.isAnyEntrance) continue;
      if (!_hasCoordinates(place)) {
        failed(EntrancePlacementProblem.noCoordinates);
        continue;
      }
      final mapping = mappingOf[place.uuid];
      if (mapping == null) {
        failed(EntrancePlacementProblem.notMapped);
        continue;
      }
      final point = mappedPoint(mapping, line);
      if (point == null) {
        failed(EntrancePlacementProblem.stationNotInFile);
        continue;
      }
      entrances.add(
        PlacementEntrance._(
          place,
          mapping,
          fileSha256,
          filePoint: point,
          saved: savedOf[place.uuid],
        ),
      );
    }
    if (entrances.isEmpty) return EntrancePlacements._(const [], null, problem);

    entrances.sort((a, b) {
      if (a.isMain != b.isMain) return a.isMain ? -1 : 1;
      final byTitle = a.title.compareTo(b.title);
      return byTitle != 0 ? byTitle : a.placeUuid.compareTo(b.placeUuid);
    });
    PlacementEntrance? last;
    for (final entrance in entrances) {
      final at = entrance._saved?.updatedAt;
      if (at != null && at > (last?._saved?.updatedAt ?? -1)) last = entrance;
    }
    return EntrancePlacements._(entrances, last ?? entrances.first, null);
  }

  /// The main entrance first, then by title.
  final List<PlacementEntrance> entrances;

  /// The one the caver saved last, or else the first; null when there is
  /// none.
  final PlacementEntrance? chosen;

  /// Set exactly when [entrances] is empty.
  final EntrancePlacementProblem? problem;

  static bool _hasCoordinates(CavePlace place) {
    final longitude = place.longitude;
    final latitude = place.latitude;
    return longitude != null &&
        latitude != null &&
        longitude.abs() <= 180 &&
        latitude.abs() < 90;
  }
}
