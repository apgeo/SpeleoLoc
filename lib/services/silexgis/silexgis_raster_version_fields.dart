import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_rasters.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';

/// What differs between the phone's raster map or pin and the server's.
class SilexgisRasterVersionFields {
  const SilexgisRasterVersionFields._();

  static List<SilexgisFieldDifference> forMap(
    RasterMap map,
    Map<String, Object?> current,
  ) {
    final server = SyncRasterMap.fromJson(current);
    return silexgisDifferences(
      <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(map.title),
        SilexgisComparedField.mapType: SilexgisMapTypeValue(map.mapType),
        SilexgisComparedField.mapOrder: SilexgisCountValue(map.orderIndex),
      },
      <SilexgisComparedField, SilexgisFieldValue?>{
        // A map the server gives no title keeps the phone's.
        SilexgisComparedField.name:
            SilexgisTextValue.of(server.title?.trim()) ??
            SilexgisTextValue.of(map.title),
        SilexgisComparedField.mapType: SilexgisMapTypeValue(
          server.mapType.localName,
        ),
        // A map the server gives no place in the list keeps the phone's.
        SilexgisComparedField.mapOrder: SilexgisCountValue(
          server.sortOrder ?? map.orderIndex,
        ),
      },
    );
  }

  /// [placeTitles] names the places this phone holds, by identifier.
  static List<SilexgisFieldDifference> forPin(
    CavePlaceToRasterMapDefinition pin,
    Map<String, Object?> current, {
    required Map<String, String> placeTitles,
  }) {
    final server = SyncRasterPin.fromJson(current);
    final mine = pin.cavePlaceUuid.toString();
    return silexgisDifferences(
      <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.place: SilexgisReferenceValue(
          mine,
          label: placeTitles[mine],
        ),
        SilexgisComparedField.pinPosition: SilexgisPixelValue.of(
          pin.xCoordinate,
          pin.yCoordinate,
        ),
      },
      <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.place: SilexgisReferenceValue(
          server.placeId,
          label: placeTitles[server.placeId.toLowerCase()],
        ),
        SilexgisComparedField.pinPosition: SilexgisPixelValue(
          server.x,
          server.y,
        ),
      },
    );
  }
}
