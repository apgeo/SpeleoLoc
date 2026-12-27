import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/sync_trips.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';

/// What differs between the phone's trip recording or scan and the server's.
class SilexgisTripVersionFields {
  const SilexgisTripVersionFields._();

  static List<SilexgisFieldDifference> forRecording(
    CaveTrip trip,
    Map<String, Object?> current,
  ) {
    final server = SyncTripRecording.fromJson(current);
    return silexgisDifferences(
      <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.name: SilexgisTextValue.of(trip.title),
        SilexgisComparedField.description: SilexgisTextValue.of(
          trip.description,
        ),
        SilexgisComparedField.startedAt: SilexgisMomentValue.ofEpochMs(
          trip.tripStartedAt,
        ),
        SilexgisComparedField.endedAt: SilexgisMomentValue.ofEpochMs(
          trip.tripEndedAt,
        ),
        SilexgisComparedField.log: SilexgisTextValue.of(trip.log),
      },
      <SilexgisComparedField, SilexgisFieldValue?>{
        // A recording the server gives no title keeps the phone's.
        SilexgisComparedField.name: SilexgisTextValue.of(
          server.title ?? trip.title,
        ),
        SilexgisComparedField.description: SilexgisTextValue.of(
          server.description,
        ),
        SilexgisComparedField.startedAt: SilexgisMomentValue.ofWire(
          server.startedAt,
        ),
        SilexgisComparedField.endedAt: SilexgisMomentValue.ofWire(
          server.endedAt,
        ),
        SilexgisComparedField.log: SilexgisTextValue.of(server.log),
      },
    );
  }

  /// [placeTitles] names the places this phone holds, by identifier.
  static List<SilexgisFieldDifference> forScan(
    CaveTripPoint point,
    Map<String, Object?> current, {
    required Map<String, String> placeTitles,
  }) {
    final server = SyncTripPoint.fromJson(current);
    final mine = point.cavePlaceUuid?.toString();
    final theirs = server.placeId;
    return silexgisDifferences(
      <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.scannedAt: SilexgisMomentValue.ofEpochMs(
          point.scannedAt,
        ),
        SilexgisComparedField.place: mine == null
            ? null
            : SilexgisReferenceValue(mine, label: placeTitles[mine]),
        SilexgisComparedField.notes: SilexgisTextValue.of(point.notes),
      },
      <SilexgisComparedField, SilexgisFieldValue?>{
        SilexgisComparedField.scannedAt: SilexgisMomentValue.ofWire(
          server.scannedAt,
        ),
        SilexgisComparedField.place: theirs == null
            ? null
            : SilexgisReferenceValue(
                theirs,
                label: placeTitles[theirs.toLowerCase()],
              ),
        SilexgisComparedField.notes: SilexgisTextValue.of(server.notes),
      },
    );
  }
}
