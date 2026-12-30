import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';

import '../../support/protection_marks.dart';
import '../../support/sync_device.dart';

/// Which protected caves a selection holds. Every cave is invented.
void main() {
  late SyncTestDevice phone;
  late ProtectedCavesService service;
  late Uuid cave, area, sump, hall, trip, document;
  late Uuid otherCave;

  Future<List<String>> found(LeavingSelection selection) async => [
    for (final c in await service.protectedCavesIn(selection)) c.title,
  ];

  setUp(() async {
    phone = await SyncTestDevice.create();
    final db = phone.db;
    service = ProtectedCavesService(db);
    cave = await phone.caves.addCave('Invented cave');
    otherCave = await phone.caves.addCave('Another cave');
    area = Uuid.v7();
    await db
        .into(db.caveAreas)
        .insert(
          CaveAreasCompanion.insert(
            uuid: area,
            title: 'Lower series',
            caveUuid: cave,
          ),
        );
    await phone.places.addCavePlace(cave, 'Sump');
    await phone.places.addCavePlace(cave, 'Hall');
    sump = await phone.placeUuid(cave, 'Sump');
    hall = await phone.placeUuid(cave, 'Hall');
    await (db.update(db.cavePlaces)..where((t) => t.uuid.equalsValue(sump)))
        .write(CavePlacesCompanion(caveAreaUuid: Value(area)));
    trip = Uuid.v7();
    await db
        .into(db.caveTrips)
        .insert(
          CaveTripsCompanion.insert(
            uuid: trip,
            caveUuid: cave,
            title: 'Invented trip',
            tripStartedAt: 1,
          ),
        );
    document = Uuid.v7();
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: document,
            title: 'Invented note',
            fileName: 'note.txt',
            fileSize: 1,
            fileType: 'text',
          ),
        );
  });
  tearDown(() => phone.dispose());

  Future<Uuid> tripPoint(Uuid place) async {
    final point = Uuid.v7();
    await phone.db
        .into(phone.db.caveTripPoints)
        .insert(
          CaveTripPointsCompanion.insert(
            uuid: point,
            caveTripUuid: trip,
            cavePlaceUuid: Value(place),
            scannedAt: 1,
          ),
        );
    return point;
  }

  Future<void> linkDocument(Uuid to, {int? deletedAt}) => phone.db
      .into(phone.db.documentationFilesToGeofeatures)
      .insert(
        DocumentationFilesToGeofeaturesCompanion.insert(
          uuid: Uuid.v7(),
          geofeatureUuid: Value(to),
          geofeatureType: 'cave',
          documentationFileUuid: document,
          deletedAt: Value(deletedAt),
        ),
      );

  test('nothing is protected until an installation says so', () async {
    await linkDocument(cave);
    for (final selection in [
      const LeavingEverything(),
      LeavingCaves({cave, otherCave}),
      LeavingPlaces({sump, hall}),
      LeavingTrip(trip),
      LeavingDocument(document),
    ]) {
      expect(await found(selection), isEmpty, reason: '$selection');
    }
    await markProtection(phone.db, cave, on: false);
    expect(await found(const LeavingEverything()), isEmpty);
  });

  test('a protected cave is in everything that shows it', () async {
    await linkDocument(cave);
    await markProtection(phone.db, cave);
    for (final selection in [
      const LeavingEverything(),
      LeavingCaves({cave, otherCave}),
      // A place made here, which no installation has seen.
      LeavingPlaces({hall}),
      LeavingTrip(trip),
      LeavingDocument(document),
    ]) {
      expect(await found(selection), ['Invented cave'], reason: '$selection');
    }
    expect(await found(LeavingCaves({otherCave})), isEmpty);
  });

  test('a protected area guards the cave as a whole and its own places, not '
      'the others', () async {
    await markProtection(phone.db, area);
    expect(await found(LeavingCaves({cave})), ['Invented cave']);
    expect(await found(LeavingPlaces({sump})), ['Invented cave']);
    expect(await found(LeavingPlaces({hall})), isEmpty);
  });

  test('a protected surface area guards the caves in it', () async {
    final db = phone.db;
    final massif = Uuid.v7();
    await db
        .into(db.surfaceAreas)
        .insert(SurfaceAreasCompanion.insert(uuid: massif, title: 'Massif'));
    await (db.update(db.caves)..where((t) => t.uuid.equalsValue(cave))).write(
      CavesCompanion(surfaceAreaUuid: Value(massif)),
    );
    await linkDocument(massif);
    await markProtection(db, massif);
    expect(await found(const LeavingEverything()), ['Invented cave']);
    expect(await found(LeavingPlaces({hall})), ['Invented cave']);
    expect(await found(LeavingDocument(document)), ['Invented cave']);
  });

  test('caves are named once each, in name order', () async {
    await markProtection(phone.db, cave);
    await markProtection(phone.db, sump);
    await markProtection(phone.db, cave, serverKey: 'second');
    await markProtection(phone.db, otherCave);
    expect(await found(const LeavingEverything()), [
      'Another cave',
      'Invented cave',
    ]);
  });

  test('a trip that passed through a protected place of another cave shows '
      'that cave', () async {
    await phone.places.addCavePlace(otherCave, 'Link');
    final link = await phone.placeUuid(otherCave, 'Link');
    await tripPoint(link);
    await markProtection(phone.db, link);
    expect(await found(LeavingTrip(trip)), ['Another cave']);
  });

  group('a document is about', () {
    test('the place it is linked to', () async {
      await linkDocument(sump);
      await markProtection(phone.db, hall);
      expect(await found(LeavingDocument(document)), isEmpty);
      await markProtection(phone.db, sump);
      expect(await found(LeavingDocument(document)), ['Invented cave']);
    });

    test('the cave of an area it is linked to', () async {
      // An area without places of its own: nothing but the cave leads to it.
      final empty = Uuid.v7();
      await phone.db
          .into(phone.db.caveAreas)
          .insert(
            CaveAreasCompanion.insert(
              uuid: empty,
              title: 'Upper series',
              caveUuid: cave,
            ),
          );
      await linkDocument(empty);
      expect(await found(LeavingDocument(document)), isEmpty);
      await markProtection(phone.db, empty);
      expect(await found(LeavingDocument(document)), ['Invented cave']);
      await markProtection(phone.db, empty, on: false);
      await markProtection(phone.db, cave);
      expect(await found(LeavingDocument(document)), ['Invented cave']);
    });

    test('nothing it is no longer linked to', () async {
      await linkDocument(cave, deletedAt: 5);
      await markProtection(phone.db, cave);
      expect(await found(LeavingDocument(document)), isEmpty);
    });

    test('the trip it was made on', () async {
      await phone.db
          .into(phone.db.documentationFilesToCaveTrips)
          .insert(
            DocumentationFilesToCaveTripsCompanion.insert(
              uuid: Uuid.v7(),
              documentationFileUuid: document,
              caveTripUuid: trip,
            ),
          );
      await markProtection(phone.db, cave);
      expect(await found(LeavingDocument(document)), ['Invented cave']);
    });

    test('the place of the trip point it was made at', () async {
      final point = await tripPoint(sump);
      await phone.db
          .into(phone.db.documentationFilesToCaveTripPoints)
          .insert(
            DocumentationFilesToCaveTripPointsCompanion.insert(
              uuid: Uuid.v7(),
              documentationFileUuid: document,
              caveTripPointUuid: point,
            ),
          );
      await markProtection(phone.db, sump);
      expect(await found(LeavingDocument(document)), ['Invented cave']);
    });

    test('the places whose stations it holds', () async {
      await phone.db
          .into(phone.db.cavePlaceModelStations)
          .insert(
            CavePlaceModelStationsCompanion.insert(
              uuid: Uuid.v7(),
              cavePlaceUuid: sump,
              caveUuid: cave,
              documentationFileUuid: document,
              station: '1',
            ),
          );
      await markProtection(phone.db, sump);
      expect(await found(LeavingDocument(document)), ['Invented cave']);
    });
  });
}
