import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_titles.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison_service.dart';

/// Compares the phone's raster map or pin with the server's.
class SilexgisRasterVersionComparer implements SilexgisVersionComparer {
  const SilexgisRasterVersionComparer(this._db);

  final AppDatabase _db;

  @override
  Set<SyncUploadSection> get sections => const <SyncUploadSection>{
    SyncUploadSection.rasterMaps,
    SyncUploadSection.rasterPins,
  };

  @override
  Future<List<SilexgisFieldDifference>?> differences(
    SilexgisHeldItem held,
    Map<String, Object?> current,
  ) async {
    final uuid = held.entityUuid;
    switch (held.entityTable) {
      case SilexgisRasterTables.maps:
        final map = await (_db.select(
          _db.rasterMaps,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        return map == null
            ? null
            : SilexgisRasterVersionFields.forMap(map, current);
      case SilexgisRasterTables.pins:
        final pin = await (_db.select(
          _db.cavePlaceToRasterMapDefinitions,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        if (pin == null) return null;
        return SilexgisRasterVersionFields.forPin(
          pin,
          current,
          placeTitles: await SilexgisPlaceTitles(
            _db,
          ).of(<Object?>[pin.cavePlaceUuid.toString(), current['placeId']]),
        );
    }
    return null;
  }
}
