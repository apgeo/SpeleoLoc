import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geo_service.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/definition_repository.dart';
import 'package:speleoloc/services/map/map_point_undo.dart';

import '../../support/sync_device.dart';

const _pins = 'cave_place_to_raster_map_definitions';

/// Taking back an edit of a point on a survey image or on the surface map.
/// Every cave, place and position here is invented.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SyncTestDevice phone;
  late DefinitionRepository definitions;
  late MapPointEdits edits;
  late Uuid cave;
  late Uuid place;
  late Uuid map;

  setUp(() async {
    phone = await SyncTestDevice.create();
    definitions = DefinitionRepository(
      phone.db,
      phone.currentUser,
      phone.logger,
    );
    edits = MapPointEdits(
      phone.db,
      definitions,
      phone.places,
      CaveGeoService(phone.caves, phone.places),
    );
    cave = await phone.caves.addCave('Invented cave');
    place = await phone.places.addCavePlaceFromCompanion(
      CavePlacesCompanion.insert(
        uuid: Uuid.v7(),
        title: 'Invented hall',
        caveUuid: cave,
        latitude: const Value(45.5),
        longitude: const Value(22.5),
        altitude: const Value(700),
      ),
    );
    map = Uuid.v7();
    await phone.db
        .into(phone.db.rasterMaps)
        .insert(
          RasterMapsCompanion.insert(
            uuid: map,
            title: 'Invented plan',
            mapType: 'plane view',
            fileName: 'invented.png',
            caveUuid: cave,
          ),
        );
  });

  tearDown(() => phone.dispose());

  Future<(int?, int?)?> pin() async {
    final d = await definitions.findDefinition(place, map);
    return d == null ? null : (d.xCoordinate, d.yCoordinate);
  }

  Future<List<int>> loggedFor(String table) async => [
    for (final row
        in await (phone.db.select(phone.db.changeLog)
              ..where((c) => c.entityTable.equals(table))
              ..orderBy([(c) => OrderingTerm(expression: c.uuid)]))
            .get())
      row.changeType,
  ];

  Future<SurveyPointUndo> save(double x, double y) async =>
      (await edits.saveSurveyPoint(place, map, x, y)).undo!;

  group('a point on a survey image', () {
    test('a first point is taken off again', () async {
      final undo = await save(10, 20);
      expect(undo.hadPoint, isFalse);

      expect(await undo.run(), MapPointUndoResult.undone);

      expect(await pin(), isNull);
      expect(await loggedFor(_pins), [ChangeType.insert, ChangeType.delete]);
    });

    test('a moved point goes back, as an edit of its own', () async {
      await save(10, 20);
      final undo = await save(90, 80);
      expect(undo.hadPoint, isTrue);

      expect(await undo.run(), MapPointUndoResult.undone);

      expect(await pin(), (10, 20));
      expect(await loggedFor(_pins), [
        ChangeType.insert,
        ChangeType.update,
        ChangeType.update,
      ]);
    });

    test('a removed point returns as the record it was', () async {
      await save(10, 20);
      final before = (await definitions.findDefinition(place, map))!;
      final undo = (await edits.removeSurveyPoint(place, map))!;
      expect(await pin(), isNull);

      expect(await undo.run(), MapPointUndoResult.undone);

      final after = (await definitions.findDefinition(place, map))!;
      expect(
        after.copyWith(
          updatedAt: Value(before.updatedAt),
          lastModifiedByUserUuid: Value(before.lastModifiedByUserUuid),
        ),
        before,
      );
      expect(await loggedFor(_pins), [
        ChangeType.insert,
        ChangeType.delete,
        ChangeType.insert,
      ]);
    });

    test('saving on the same pixel leaves nothing to undo', () async {
      await save(10, 20);
      expect((await edits.saveSurveyPoint(place, map, 10.4, 20.9)).undo, null);
    });

    test('removing where there is no point leaves nothing to undo', () async {
      expect(await edits.removeSurveyPoint(place, map), isNull);
      expect(await loggedFor(_pins), isEmpty);
    });

    test('a newer position is not overwritten', () async {
      await save(10, 20);
      final undo = await save(90, 80);
      await save(50, 50);

      expect(await undo.run(), MapPointUndoResult.changedSince);
      expect(await pin(), (50, 50));
    });

    test('a point removed since stays removed', () async {
      await save(10, 20);
      final undo = await save(90, 80);
      await edits.removeSurveyPoint(place, map);

      expect(await undo.run(), MapPointUndoResult.changedSince);
      expect(await pin(), isNull);
    });

    test('a point placed after a removal is kept', () async {
      await save(10, 20);
      final undo = (await edits.removeSurveyPoint(place, map))!;
      await save(50, 50);

      expect(await undo.run(), MapPointUndoResult.changedSince);
      expect(await pin(), (50, 50));
    });

    test('two edits are taken back one after the other', () async {
      final first = await save(10, 20);
      final second = await save(90, 80);

      expect(await second.run(), MapPointUndoResult.undone);
      expect(await first.run(), MapPointUndoResult.undone);
      expect(await pin(), isNull);
    });

    test('nothing comes back on a deleted place', () async {
      await save(10, 20);
      final moved = await save(90, 80);
      final removed = (await edits.removeSurveyPoint(place, map))!;
      await phone.places.deleteCavePlace(place);

      expect(await moved.run(), MapPointUndoResult.gone);
      expect(await removed.run(), MapPointUndoResult.gone);
      expect(await pin(), isNull);
    });

    test('nothing comes back on a deleted map', () async {
      await save(10, 20);
      final undo = (await edits.removeSurveyPoint(place, map))!;
      await (phone.db.delete(
        phone.db.rasterMaps,
      )..where((m) => m.uuid.equalsValue(map))).go();

      expect(await undo.run(), MapPointUndoResult.gone);
      expect(await pin(), isNull);
    });

    test('a peer that heard of the removal gets the point back', () async {
      final peer = await SyncTestDevice.create();
      final dir = await Directory.systemTemp.createTemp('point_undo_sync_');
      addTearDown(() async {
        await peer.dispose();
        await dir.delete(recursive: true);
      });
      final onPeer = DefinitionRepository(
        peer.db,
        peer.currentUser,
        peer.logger,
      );

      await save(10, 20);
      await phone.sendTo(peer, dir, 'placed');
      final undo = (await edits.removeSurveyPoint(place, map))!;
      await phone.sendTo(peer, dir, 'removed');
      expect(await onPeer.findDefinition(place, map), isNull);

      // A deletion and an edit in the same millisecond count for the
      // deletion.
      await tick();
      expect(await undo.run(), MapPointUndoResult.undone);
      await phone.sendTo(peer, dir, 'undone');

      final back = await onPeer.findDefinition(place, map);
      expect((back?.xCoordinate, back?.yCoordinate), (10, 20));
    });
  });

  group('a move on the surface map', () {
    Future<PlaceMoveUndo> move(double lat, double lon) async =>
        (await edits.movePlace(place, latitude: lat, longitude: lon))!;

    Future<(double?, double?, double?)> spot() async {
      final p = (await phone.places.findById(place))!;
      return (p.latitude, p.longitude, p.altitude);
    }

    test(
      'goes back to the earlier coordinates, as an edit of its own',
      () async {
        final undo = await move(46, 23);
        expect(await spot(), (46, 23, 700));

        expect(await undo.run(), MapPointUndoResult.undone);

        expect(await spot(), (45.5, 22.5, 700));
        expect(await loggedFor('cave_places'), [
          ChangeType.insert,
          ChangeType.update,
          ChangeType.update,
        ]);
      },
    );

    test('a place that had no coordinates loses them again', () async {
      await phone.places.updateCavePlace(
        place,
        const CavePlacesCompanion(
          latitude: Value(null),
          longitude: Value(null),
        ),
      );
      final undo = await move(46, 23);

      expect(await undo.run(), MapPointUndoResult.undone);
      expect(await spot(), (null, null, 700));
    });

    test('an altitude and a title entered since are kept', () async {
      final undo = await move(46, 23);
      await phone.places.updateCavePlace(
        place,
        const CavePlacesCompanion(
          altitude: Value(812),
          title: Value('Invented gallery'),
        ),
      );

      expect(await undo.run(), MapPointUndoResult.undone);
      expect(await spot(), (45.5, 22.5, 812));
      expect((await phone.places.findById(place))!.title, 'Invented gallery');
    });

    test('a newer position is not overwritten', () async {
      final undo = await move(46, 23);
      await move(47, 24);

      expect(await undo.run(), MapPointUndoResult.changedSince);
      expect(await spot(), (47, 24, 700));
    });

    test('a deleted place stays deleted', () async {
      final undo = await move(46, 23);
      await phone.places.deleteCavePlace(place);

      expect(await undo.run(), MapPointUndoResult.gone);
      expect(await phone.places.findById(place), isNull);
    });

    test('confirming without moving leaves nothing to undo', () async {
      expect(
        await edits.movePlace(place, latitude: 45.5, longitude: 22.5),
        isNull,
      );
    });
  });
}
