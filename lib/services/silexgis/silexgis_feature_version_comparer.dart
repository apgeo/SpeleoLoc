import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison_service.dart';

/// Compares the phone's cave, area or place with the server's row of it.
class SilexgisFeatureVersionComparer implements SilexgisVersionComparer {
  const SilexgisFeatureVersionComparer(this._db);

  final AppDatabase _db;

  @override
  Set<SyncUploadSection> get sections => const <SyncUploadSection>{
    SyncUploadSection.rows,
  };

  @override
  Future<List<SilexgisFieldDifference>?> differences(
    SilexgisHeldItem held,
    Map<String, Object?> current,
  ) async {
    final uuid = held.entityUuid;
    switch (held.entityTable) {
      case 'caves':
        final cave = await (_db.select(
          _db.caves,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        return cave == null
            ? null
            : SilexgisFeatureVersionFields.forCave(cave, current);
      case 'surface_areas':
        final area = await (_db.select(
          _db.surfaceAreas,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        return area == null
            ? null
            : SilexgisFeatureVersionFields.forSurfaceArea(area, current);
      case 'cave_areas':
        final area = await (_db.select(
          _db.caveAreas,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        return area == null
            ? null
            : SilexgisFeatureVersionFields.forCaveArea(area, current);
      case 'cave_places':
        final place = await (_db.select(
          _db.cavePlaces,
        )..where((t) => t.uuid.equalsValue(uuid))).getSingleOrNull();
        return place == null
            ? null
            : SilexgisFeatureVersionFields.forCavePlace(place, current);
    }
    return null;
  }
}
