import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement.dart';
import 'package:speleoloc/services/cave_geometry/entrance_placement_repository.dart';
import 'package:speleoloc/services/cave_geometry/placement_correction.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_model/place_station_mapping_repository.dart';
import 'package:speleoloc/services/silexgis/model/sync_survey_models.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_rekeyer.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_copies.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_repository.dart';
import 'package:speleoloc/services/sync/sync_merge_engine.dart';
import 'package:speleoloc/utils/clock.dart';

import '../../support/sync_assertions.dart';
import '../../support/sync_device.dart';

/// The caver's corrections: kept per entrance and model, on this phone
/// alone, and gone with whatever they hang on, by every way that can go.
/// Every row is invented.
void main() {
  late SyncTestDevice phone;
  late FakeClock clock;
  late Uuid cave;
  late Uuid model;

  final line = SurveyCentreline(
    stations: const [
      SurveyStation(name: '1', position: SurveyPoint(0, 0, 0)),
      SurveyStation(name: '2', position: SurveyPoint(50, 0, -5)),
    ],
    legs: const [],
  );
  const turned = PlacementCorrection(
    turnDegrees: 3.5,
    shiftEast: 1.25,
    shiftNorth: -2,
    shiftUp: 0.5,
  );

  PlaceStationMappingRepository mappingsOf(SyncTestDevice d) =>
      PlaceStationMappingRepository(
        d.db,
        d.currentUser,
        d.logger,
        clock: d.clock,
      );
  EntrancePlacementRepository repositoryOf(SyncTestDevice d) =>
      EntrancePlacementRepository(
        d.db,
        places: d.places,
        mappings: mappingsOf(d),
        clock: d.clock,
      );

  late String fileSha256;
  Future<EntrancePlacements> find([SyncTestDevice? on]) => repositoryOf(
    on ?? phone,
  ).find(caveUuid: cave, modelUuid: model, line: line, fileSha256: fileSha256);
  Future<bool> save(PlacementEntrance entrance, PlacementCorrection by) {
    clock.advance(const Duration(seconds: 1));
    return repositoryOf(phone).save(entrance, by);
  }

  Future<List<CaveModelPlacementData>> rows([SyncTestDevice? on]) {
    final db = (on ?? phone).db;
    return db.select(db.caveModelPlacement).get();
  }

  Future<Uuid> addEntrance(String title, {bool main = false}) =>
      phone.places.addCavePlaceFromCompanion(
        CavePlacesCompanion.insert(
          uuid: Uuid.v7(),
          title: title,
          caveUuid: cave,
          latitude: const Value(45),
          longitude: const Value(10),
          isEntrance: const Value(1),
          isMainEntrance: Value(main ? 1 : 0),
        ),
      );
  Future<Uuid> addModel(String title) =>
      phone.documents.insertDocumentationFile(
        companion: DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: title,
          fileName: '$title.lox',
          fileSize: 1,
          fileType: 'survey_model',
        ),
      );
  Future<void> map(Uuid place, {String station = '1', Uuid? to}) =>
      mappingsOf(phone).saveMapping(
        cavePlaceUuid: place,
        caveUuid: cave,
        documentationFileUuid: to ?? model,
        station: station,
      );

  late Uuid main;

  setUp(() async {
    fileSha256 = 'of the first file';
    clock = FakeClock(DateTime.now());
    phone = await SyncTestDevice.create(clock: clock);
    cave = await phone.caves.addCave('Invented Cave');
    model = await addModel('Invented model');
    main = await addEntrance('Main', main: true);
    await map(main);
  });
  tearDown(() => phone.dispose());

  test(
    'a correction is read back, and the entrance it is for with it',
    () async {
      final side = await addEntrance('Side');
      await map(side, station: '2');
      var found = await find();
      expect(found.chosen!.placeUuid, main);
      expect(found.chosen!.correction, PlacementCorrection.none);

      expect(await save(found.entrances.last, turned), isTrue);
      found = await find();
      expect(found.chosen!.placeUuid, side);
      expect(found.chosen!.correction, turned);
      expect(found.chosen!.needsCheck, isFalse);

      // Each entrance keeps its own; saving nothing chooses it all the same.
      await save(found.entrances.first, PlacementCorrection.none);
      found = await find();
      expect(found.chosen!.placeUuid, main);
      expect(found.entrances.last.correction, turned);

      await save(found.entrances.last, PlacementCorrection.none);
      expect((await find()).chosen!.correction, PlacementCorrection.none);
      expect(await rows(), hasLength(2));
    },
  );

  test('the entrance saved last is chosen also when the clock was set '
      'back since', () async {
    final side = await addEntrance('Side');
    await map(side, station: '2');
    await save((await find()).entrances.first, turned);
    clock.set(clock.now().subtract(const Duration(days: 400)));
    await save((await find()).entrances.last, turned);
    expect((await find()).chosen!.placeUuid, side);
    await save((await find()).entrances.first, turned);
    expect((await find()).chosen!.placeUuid, main);
  });

  test('a mapping that went meanwhile is not saved for', () async {
    final entrance = (await find()).chosen!;
    await mappingsOf(phone).deleteMapping(main, model);
    expect(await save(entrance, turned), isFalse);
    expect(await rows(), isEmpty);
  });

  group('a corrected entrance', () {
    setUp(() async => save((await find()).chosen!, turned));

    Future<bool> needsCheck() async {
      final chosen = (await find()).chosen!;
      expect(chosen.correction, turned, reason: 'the correction is kept');
      return chosen.needsCheck;
    }

    test('asks for a check once it has other coordinates', () async {
      await phone.places.updateCavePlace(
        main,
        const CavePlacesCompanion(latitude: Value(45.001)),
      );
      expect(await needsCheck(), isTrue);
      await save((await find()).chosen!, turned);
      expect(await needsCheck(), isFalse);
    });

    test('asks for a check once the model has another file', () async {
      fileSha256 = 'of the file that replaced it';
      expect(await needsCheck(), isTrue);
      expect((await find()).chosen!.correction, turned);
      await save((await find()).chosen!, turned);
      expect(await needsCheck(), isFalse);
    });

    test('asks for a check once it is mapped to another station', () async {
      await map(main, station: '2');
      expect(await needsCheck(), isTrue);
    });

    test('does not ask over a new title, or a sync that changed '
        'nothing', () async {
      clock.advance(const Duration(minutes: 1));
      await phone.places.updateCavePlace(
        main,
        const CavePlacesCompanion(title: Value('Renamed')),
      );
      final peer = await SyncTestDevice.create();
      addTearDown(peer.dispose);
      await phone.sendTo(peer, peer.assetsDir, 'there');
      await peer.sendTo(phone, peer.assetsDir, 'back');
      expect(await needsCheck(), isFalse);
    });

    test('that was corrected on old coordinates still asks', () async {
      final seen = (await find()).chosen!;
      await phone.places.updateCavePlace(
        main,
        const CavePlacesCompanion(longitude: Value(10.5)),
      );
      await save(seen, turned);
      expect(await needsCheck(), isTrue);
    });
  });

  group('the correction goes with', () {
    // Beside it, one for another model of the same cave and one for another
    // cave, which stay unless the way takes them too.
    late Uuid otherModel;
    setUp(() async {
      await save((await find()).chosen!, turned);
      otherModel = await addModel('Invented other model');
      await map(main, to: otherModel);
      final other = await repositoryOf(phone).find(
        caveUuid: cave,
        modelUuid: otherModel,
        line: line,
        fileSha256: fileSha256,
      );
      await save(other.chosen!, turned);
      expect(await rows(), hasLength(2));
    });

    Future<void> expectLeft(Set<Uuid> models) async {
      expect(
        (await rows()).map((r) => r.documentationFileUuid).toSet(),
        models,
      );
      await expectNoOrphans(phone.db);
    }

    test('the mapping', () async {
      await mappingsOf(phone).deleteMapping(main, model);
      await expectLeft({otherModel});
    });

    test('the entrance', () async {
      await phone.places.deleteCavePlace(main);
      await expectLeft({});
    });

    test('the cave', () async {
      await phone.caves.deleteCave(cave);
      await expectLeft({});
    });

    test('the model', () async {
      await phone.documents.deleteDocumentationFile(model);
      await expectLeft({otherModel});
    });

    group('what a peer deleted:', () {
      final ways = <String, Future<void> Function(SyncTestDevice)>{
        'the mapping': (d) => mappingsOf(d).deleteMapping(main, model),
        'the entrance': (d) => d.places.deleteCavePlace(main),
        'the cave': (d) => d.caves.deleteCave(cave),
        'the model': (d) => d.documents.deleteDocumentationFile(model),
      };
      for (final MapEntry(key: what, value: remove) in ways.entries) {
        test(what, () async {
          final peerClock = FakeClock(clock.now());
          final peer = await SyncTestDevice.create(clock: peerClock);
          addTearDown(peer.dispose);
          await phone.sendTo(peer, peer.assetsDir, 'there');
          peerClock.advance(const Duration(minutes: 1));
          await remove(peer);
          // Newer than the deletion. It is this phone's alone, so it must
          // not bring back what the peer deleted.
          clock.advance(const Duration(minutes: 5));
          await save((await find()).chosen!, turned);

          await peer.sendTo(phone, peer.assetsDir, 'back');

          await expectLeft(
            what == 'the mapping' || what == 'the model' ? {otherModel} : {},
          );
        });
      }
    });

    group('what a SilexGIS server took away:', () {
      const profile = 'p-1';
      late SilexgisSurveyModelCopies copies;
      late SilexgisSurveyModelRepository models;
      late SilexgisSurveyModelApplier applier;
      setUp(() {
        copies = SilexgisSurveyModelCopies(
          db: phone.db,
          logger: phone.logger,
          copies: SilexgisFileCopyRepository(phone.db),
          baseDir: () async => phone.assetsDir,
          clock: clock,
        );
        models = SilexgisSurveyModelRepository(phone.db);
        applier = SilexgisSurveyModelApplier(
          db: phone.db,
          logger: phone.logger,
          localState: SilexgisLocalStateRepository(phone.db, clock: clock),
          heldRows: SilexgisHeldRowRepository(phone.db, clock: clock),
          models: models,
          copies: copies,
          profileUuid: profile,
          clock: clock,
        );
      });
      Map<String, Object?> page({
        List<Object?> models = const [],
        List<Uuid> gone = const [],
        List<Uuid> mappingsGone = const [],
      }) => {
        'setRevision': 1,
        'models': models,
        'tombstones': [
          for (final id in gone)
            {'id': '$id', 'deleted': true, 'revision': '2026-12-01T00:00:00Z'},
        ],
        'placeStations': const <Object?>[],
        'placeStationTombstones': [
          for (final id in mappingsGone)
            {'id': '$id', 'deleted': true, 'revision': '2026-12-01T00:00:00Z'},
        ],
        'nextCursor': 'c',
        'hasMore': false,
      };
      Future<void> apply(Map<String, Object?> json) =>
          applier.applyPage(SyncSurveyModelsPage.fromJson(json));

      test('the mapping', () async {
        final mapping = (await mappingsOf(
          phone,
        ).mappingsForModel(model)).single;
        await apply(page(mappingsGone: [mapping.uuid]));
        await expectLeft({otherModel});
      });

      test('the model', () async {
        final fetched = Uuid.v7();
        final listed = Uuid.v7();
        await apply(
          page(
            models: [
              {
                'id': '$listed',
                'caveId': '$cave',
                'documentId': '$fetched',
                'versionId': 'v-1',
                'name': 'Invented',
                'format': 'lox',
                'isCurrent': true,
                'sizeBytes': 1,
                'sha256': '0' * 64,
                'revision': '2026-12-01T00:00:00Z',
              },
            ],
          ),
        );
        await copies.store(
          documentUuid: fetched,
          caveUuid: cave,
          title: 'Invented fetched',
          relativePath: 'invented_fetched.lox',
          sizeBytes: 1,
          sha256: '0' * 64,
        );
        await map(main, to: fetched);
        final found = await repositoryOf(phone).find(
          caveUuid: cave,
          modelUuid: fetched,
          line: line,
          fileSha256: fileSha256,
        );
        await save(found.chosen!, turned);
        await expectLeft({model, otherModel, fetched});

        await apply(page(gone: [listed]));

        await expectLeft({model, otherModel});
      });
    });
  });

  group('the correction follows', () {
    setUp(() async => save((await find()).chosen!, turned));

    test('a cave sent again to a server under new identifiers', () async {
      final renamed = await SilexgisFeatureRekeyer(
        db: phone.db,
        logger: phone.logger,
        localState: SilexgisLocalStateRepository(phone.db, clock: clock),
        heldRows: SilexgisHeldRowRepository(phone.db, clock: clock),
        serverLinks: SilexgisServerLinkRepository(phone.db, clock: clock),
        clock: clock,
      ).rekey('p-1', 'caves', cave);
      cave = renamed[cave]!;

      final chosen = (await find()).chosen!;
      expect(chosen.placeUuid, renamed[main]);
      expect(chosen.correction, turned);
      expect(chosen.needsCheck, isFalse);
      await expectNoOrphans(phone.db);
    });

    test('a model merged into another that has one of its own', () async {
      final side = await addEntrance('Side');
      final other = await addModel('Invented other model');
      await map(side, to: other);
      const own = PlacementCorrection(turnDegrees: -1);
      await save(
        (await repositoryOf(phone).find(
          caveUuid: cave,
          modelUuid: other,
          line: line,
          fileSha256: fileSha256,
        )).chosen!,
        own,
      );

      final engine = SyncMergeEngine(phone.db, phone.logger);
      await phone.db.transaction(() async {
        await phone.db.customStatement('PRAGMA defer_foreign_keys = ON');
        expect(
          await engine.mergeLocalRecord('documentation_files', model, other),
          isTrue,
        );
      });

      model = other;
      final found = await find();
      expect(found.entrances.map((e) => e.correction), [turned, own]);
      await expectNoOrphans(phone.db);
    });
  });

  test('a sync archive neither carries it nor writes over the '
      'peer\'s', () async {
    await save((await find()).chosen!, turned);
    final peer = await SyncTestDevice.create();
    addTearDown(peer.dispose);

    final zip = await phone.export(peer.assetsDir, 'there');
    final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
    expect(archive.files.map((f) => f.name), contains('manifest.json'));
    for (final file in archive.files) {
      expect(file.name, isNot(contains('placement')));
      expect(
        latin1.decode(file.content as List<int>),
        isNot(contains('cave_model_placement')),
        reason: file.name,
      );
    }
    await peer.sync.importFromZip(File(zip.path).path);
    expect(await rows(peer), isEmpty);
    expect((await find(peer)).chosen!.correction, PlacementCorrection.none);

    // The peer's own stays when the archive comes again.
    const theirs = PlacementCorrection(turnDegrees: -8);
    await repositoryOf(peer).save((await find(peer)).chosen!, theirs);
    await peer.sync.importFromZip(zip.path);
    expect((await find(peer)).chosen!.correction, theirs);
  });
}
