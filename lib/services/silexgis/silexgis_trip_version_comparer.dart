import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_titles.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_upload_answers.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison_service.dart';

/// Compares the phone's trip recording or scan with the server's.
class SilexgisTripVersionComparer implements SilexgisVersionComparer {
  const SilexgisTripVersionComparer(this._db);

  final AppDatabase _db;

  @override
  Set<SyncUploadSection> get sections => const <SyncUploadSection>{
    SyncUploadSection.tripRecordings,
    SyncUploadSection.tripPoints,
  };

  @override
  Future<List<SilexgisFieldDifference>?> differences(
    SilexgisHeldItem held,
    Map<String, Object?> current,
  ) async {
    final uuid = held.entityUuid;
    switch (held.entityTable) {
      case SilexgisTripTables.recordings:
        final trip = await (_db.select(
          _db.caveTrips,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        return trip == null
            ? null
            : SilexgisTripVersionFields.forRecording(trip, current);
      case SilexgisTripTables.scans:
        final point = await (_db.select(
          _db.caveTripPoints,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        if (point == null) return null;
        return SilexgisTripVersionFields.forScan(
          point,
          current,
          placeTitles: await SilexgisPlaceTitles(
            _db,
          ).of(<Object?>[point.cavePlaceUuid?.toString(), current['placeId']]),
        );
    }
    return null;
  }
}
