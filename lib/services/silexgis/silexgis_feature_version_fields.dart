import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_feature_row.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_mapper.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';

/// What differs between the phone's cave, area or place and the server's row
/// of it.
///
/// The server's row is read the way the download reads it, so a field shows
/// as different exactly when going back to the server's version would change
/// it here.
class SilexgisFeatureVersionFields {
  const SilexgisFeatureVersionFields._();

  static List<SilexgisFieldDifference> forCave(
    Cave cave,
    Map<String, Object?> current,
  ) => silexgisDifferences(<SilexgisComparedField, SilexgisFieldValue?>{
    SilexgisComparedField.name: SilexgisTextValue.of(cave.title),
    SilexgisComparedField.description: SilexgisTextValue.of(cave.description),
    SilexgisComparedField.caveIndex: SilexgisTextValue.of(cave.caveLocalIndex),
  }, server(current));

  static List<SilexgisFieldDifference> forSurfaceArea(
    SurfaceArea area,
    Map<String, Object?> current,
  ) => silexgisDifferences(<SilexgisComparedField, SilexgisFieldValue?>{
    SilexgisComparedField.name: SilexgisTextValue.of(area.title),
    SilexgisComparedField.description: SilexgisTextValue.of(area.description),
    SilexgisComparedField.areaIdentifier: SilexgisTextValue.of(
      area.generalAreaIdentifier,
    ),
  }, server(current));

  static List<SilexgisFieldDifference> forCaveArea(
    CaveArea area,
    Map<String, Object?> current,
  ) => silexgisDifferences(<SilexgisComparedField, SilexgisFieldValue?>{
    SilexgisComparedField.name: SilexgisTextValue.of(area.title),
    SilexgisComparedField.description: SilexgisTextValue.of(area.description),
  }, server(current));

  static List<SilexgisFieldDifference> forCavePlace(
    CavePlace place,
    Map<String, Object?> current,
  ) => silexgisDifferences(<SilexgisComparedField, SilexgisFieldValue?>{
    SilexgisComparedField.name: SilexgisTextValue.of(place.title),
    SilexgisComparedField.description: SilexgisTextValue.of(place.description),
    SilexgisComparedField.position: SilexgisPositionValue.of(
      place.latitude,
      place.longitude,
    ),
    SilexgisComparedField.altitude: SilexgisMetresValue.of(place.altitude),
    SilexgisComparedField.depth: SilexgisMetresValue.of(place.depthInCave),
    SilexgisComparedField.placeCode: SilexgisTextValue.of(
      place.placeCodeIdentifier,
    ),
    SilexgisComparedField.qrCode: SilexgisTextValue.of(
      place.qrCodeResourceIdentifier,
    ),
  }, server(current));

  /// The server's row in the same fields, for whichever kind it is.
  static SilexgisVersionFields server(Map<String, Object?> current) {
    final mapped = const SilexgisFeatureMapper().read(
      SyncFeatureRow.fromJson(current),
    );
    return switch (mapped) {
      MappedCave() => <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(mapped.title),
        SilexgisComparedField.description: SilexgisTextValue.of(
          mapped.description,
        ),
        SilexgisComparedField.caveIndex: SilexgisTextValue.of(
          mapped.caveLocalIndex,
        ),
      },
      MappedSurfaceArea() => <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(mapped.title),
        SilexgisComparedField.description: SilexgisTextValue.of(
          mapped.description,
        ),
        SilexgisComparedField.areaIdentifier: SilexgisTextValue.of(
          mapped.generalAreaIdentifier,
        ),
      },
      MappedCaveArea() => <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(mapped.title),
        SilexgisComparedField.description: SilexgisTextValue.of(
          mapped.description,
        ),
      },
      MappedCavePlace() => <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(mapped.title),
        SilexgisComparedField.description: SilexgisTextValue.of(
          mapped.description,
        ),
        SilexgisComparedField.position: SilexgisPositionValue.of(
          mapped.latitude,
          mapped.longitude,
        ),
        SilexgisComparedField.altitude: SilexgisMetresValue.of(mapped.altitude),
        SilexgisComparedField.depth: SilexgisMetresValue.of(mapped.depthInCave),
        SilexgisComparedField.placeCode: SilexgisTextValue.of(
          mapped.placeCodeIdentifier,
        ),
        SilexgisComparedField.qrCode: SilexgisTextValue.of(
          mapped.qrCodeResourceIdentifier,
        ),
      },
      UnmappedFeature() => <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(mapped.row.name),
        SilexgisComparedField.description: SilexgisTextValue.of(
          mapped.row.description,
        ),
      },
    };
  }
}
