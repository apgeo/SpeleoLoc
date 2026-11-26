import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_version_fields.dart';
import 'package:speleoloc/services/silexgis/silexgis_version_comparison.dart';

/// Only what differs between the phone's version and the server's is listed,
/// each with both values, and what differs only in how it is stored is not.
void main() {
  List<SilexgisComparedField> fields(List<SilexgisFieldDifference> diffs) =>
      <SilexgisComparedField>[for (final d in diffs) d.field];

  String? text(SilexgisFieldValue? value) =>
      value is SilexgisTextValue ? value.text : null;

  group('the comparison itself', () {
    test('a field one side leaves blank has no value there', () {
      final diffs = silexgisDifferences(
        <SilexgisComparedField, SilexgisFieldValue?>{
          SilexgisComparedField.description: SilexgisTextValue.of('   '),
          SilexgisComparedField.name: SilexgisTextValue.of('Mine'),
        },
        <SilexgisComparedField, SilexgisFieldValue?>{
          SilexgisComparedField.name: SilexgisTextValue.of('Theirs'),
        },
      );

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.name,
      ]);
      expect(text(diffs.single.phone), 'Mine');
      expect(text(diffs.single.server), 'Theirs');
    });

    test('a value on one side only is a difference', () {
      final diffs = silexgisDifferences(
        <SilexgisComparedField, SilexgisFieldValue?>{
          SilexgisComparedField.altitude: SilexgisMetresValue.of(812.5),
        },
        const <SilexgisComparedField, SilexgisFieldValue?>{},
      );

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.altitude,
      ]);
      expect(diffs.single.server, isNull);
    });

    test('moments are compared to the second', () {
      expect(
        silexgisDifferences(
          <SilexgisComparedField, SilexgisFieldValue?>{
            SilexgisComparedField.startedAt: SilexgisMomentValue.ofEpochMs(
              DateTime.utc(2026, 3, 1, 9, 0, 0, 450).millisecondsSinceEpoch,
            ),
          },
          <SilexgisComparedField, SilexgisFieldValue?>{
            SilexgisComparedField.startedAt: SilexgisMomentValue.ofWire(
              '2026-03-01T09:00:00Z',
            ),
          },
        ),
        isEmpty,
      );
    });
  });

  group('a feature row', () {
    final caveId = Uuid.v7();
    final placeId = Uuid.v7();

    test('a place lists name, position and altitude, not what agrees', () {
      final place = CavePlace(
        uuid: placeId,
        title: 'Invented hall',
        description: 'Same words',
        caveUuid: caveId,
        placeCodeIdentifier: 'P-001',
        latitude: 45.1234567,
        longitude: 23.7654321,
        altitude: 700,
        depthInCave: -12.5,
        isEntrance: 0,
        isMainEntrance: 0,
      );
      final current = <String, Object?>{
        'id': placeId.toString(),
        'kind': 'generic',
        'featureTypeCode': 'cave_place',
        'name': 'Invented chamber',
        'description': 'Same words',
        'geometry': <String, Object?>{
          'type': 'Point',
          // Longitude first, then latitude, then the altitude.
          'coordinates': <Object?>[23.7654321, 45.2, 712.25],
        },
        'properties': <String, Object?>{
          'speleolocPci': 'P-001',
          'speleolocDepthInCave': -12.5,
        },
        'updatedAt': '2026-10-28T07:30:00Z',
      };

      final diffs = SilexgisFeatureVersionFields.forCavePlace(place, current);

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.name,
        SilexgisComparedField.position,
        SilexgisComparedField.altitude,
      ]);
      expect(text(diffs[0].phone), 'Invented hall');
      expect(text(diffs[0].server), 'Invented chamber');
      final serverPosition = diffs[1].server! as SilexgisPositionValue;
      expect(serverPosition.latitude, 45.2);
      expect((diffs[2].server! as SilexgisMetresValue).metres, 712.25);
    });

    test('a cave compares its local index', () {
      final cave = Cave(
        uuid: caveId,
        title: 'Invented cave',
        caveLocalIndex: '07',
      );
      final diffs = SilexgisFeatureVersionFields.forCave(
        cave,
        <String, Object?>{
          'id': caveId.toString(),
          'kind': 'cave',
          'name': 'Invented cave',
          'description': ' ',
          'properties': <String, Object?>{'speleolocCaveLocalIndex': '08'},
          'updatedAt': '2026-10-28T07:30:00Z',
        },
      );

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.caveIndex,
      ]);
    });
  });

  group('a trip', () {
    final tripId = Uuid.v7();
    final caveId = Uuid.v7();
    final placeId = Uuid.v7();
    final otherPlaceId = Uuid.v7();

    test('a recording lists its log and end', () {
      final trip = CaveTrip(
        uuid: tripId,
        caveUuid: caveId,
        title: 'Invented trip',
        tripStartedAt: DateTime.utc(2026, 3, 1, 9).millisecondsSinceEpoch,
        tripEndedAt: DateTime.utc(2026, 3, 1, 15).millisecondsSinceEpoch,
        log: 'Mine',
      );

      final diffs =
          SilexgisTripVersionFields.forRecording(trip, <String, Object?>{
            'id': tripId.toString(),
            'caveId': caveId.toString(),
            'startedAt': '2026-03-01T09:00:00Z',
            'endedAt': '2026-03-01T16:00:00Z',
            'log': 'Theirs',
          });

      // The server gives no title, so the phone's stays.
      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.endedAt,
        SilexgisComparedField.log,
      ]);
    });

    test('a scan names the places it points at', () {
      final point = CaveTripPoint(
        uuid: Uuid.v7(),
        caveTripUuid: tripId,
        cavePlaceUuid: placeId,
        scannedAt: DateTime.utc(2026, 3, 1, 10).millisecondsSinceEpoch,
        notes: 'Same',
      );

      final diffs = SilexgisTripVersionFields.forScan(
        point,
        <String, Object?>{
          'id': point.uuid.toString(),
          'placeId': otherPlaceId.toString(),
          'scannedAt': '2026-03-01T10:00:00Z',
          'notes': 'Same',
        },
        placeTitles: <String, String>{placeId.toString(): 'Invented hall'},
      );

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.place,
      ]);
      expect(
        (diffs.single.phone! as SilexgisReferenceValue).label,
        'Invented hall',
      );
      expect((diffs.single.server! as SilexgisReferenceValue).label, isNull);
    });
  });

  group('a document', () {
    final id = Uuid.v7();

    DocumentationFile file(String title) => DocumentationFile(
      uuid: id,
      title: title,
      fileName: 'invented.jpg',
      fileSize: 1,
      fileType: 'image/jpeg',
    );

    test('a title the phone keeps shorter is not a difference', () {
      const long =
          'An invented photo title that runs well past fifty characters';
      final diffs = SilexgisDocumentVersionFields.forDocument(
        file(long.substring(0, 50)),
        <String, Object?>{'id': id.toString(), 'title': long},
      );

      expect(diffs, isEmpty);
    });

    test('a description changed on the server is', () {
      final diffs = SilexgisDocumentVersionFields.forDocument(
        file('Invented photo'),
        <String, Object?>{
          'id': id.toString(),
          'title': 'Invented photo',
          'description': 'Theirs',
        },
      );

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.description,
      ]);
      expect(diffs.single.phone, isNull);
    });
  });

  group('a raster map', () {
    final mapId = Uuid.v7();
    final caveId = Uuid.v7();
    final placeId = Uuid.v7();

    test('a map lists its type and title', () {
      final map = RasterMap(
        uuid: mapId,
        title: 'Invented plan',
        mapType: 'plane view',
        fileName: 'plan.png',
        orderIndex: 0,
        caveUuid: caveId,
      );

      final diffs = SilexgisRasterVersionFields.forMap(map, <String, Object?>{
        'id': mapId.toString(),
        'caveId': caveId.toString(),
        'title': 'Invented profile',
        'mapType': 'projectedProfile',
      });

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.name,
        SilexgisComparedField.mapType,
      ]);
      expect(
        (diffs[1].server! as SilexgisMapTypeValue).localName,
        'projected profile',
      );
    });

    test('a pin lists where it sits on the picture', () {
      final pin = CavePlaceToRasterMapDefinition(
        uuid: Uuid.v7(),
        xCoordinate: 10,
        yCoordinate: 20,
        cavePlaceUuid: placeId,
        rasterMapUuid: mapId,
      );

      final diffs = SilexgisRasterVersionFields.forPin(
        pin,
        <String, Object?>{
          'id': pin.uuid.toString(),
          'placeId': placeId.toString(),
          'x': 10,
          'y': 35,
        },
        placeTitles: <String, String>{placeId.toString(): 'Invented hall'},
      );

      expect(fields(diffs), <SilexgisComparedField>[
        SilexgisComparedField.pinPosition,
      ]);
      expect((diffs.single.server! as SilexgisPixelValue).y, 35);
    });
  });
}
