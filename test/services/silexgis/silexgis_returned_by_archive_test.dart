import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/model/sync_documents.dart';
import 'package:speleoloc/services/silexgis/model/sync_stream.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_decision.dart';
import 'package:speleoloc/services/silexgis/silexgis_decisions_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_linker.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_upload_planner.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_link_removal_follower.dart';
import 'package:speleoloc/services/silexgis/silexgis_place_stations_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_pins_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_upload_answers.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_staged_upload_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_paged_stream_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_points_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_recordings_upload_part.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_upload_answers.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_part.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/clock.dart';

import '../../support/fake_silexgis_server.dart';
import '../../support/silexgis_test_device.dart';
import '../../support/sync_device.dart';
import 'decisions_fixture.dart';

/// What the club deleted on its server is not put back there by a phone that
/// had not heard of it.
///
/// Phone A syncs with the club server and swaps archives with phone B, which
/// never talks to the server. Whole runs against a server that remembers, and
/// real archives between two databases. Every row is invented.
void main() {
  const profile = 'p-1';

  late FakeSilexgisServer server;
  late SilexgisTestDevice a;
  late SyncTestDevice b;
  late SyncArchiveService aArchives;
  late SilexgisDecisionsService decisions;
  late Directory dir;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('returned_');
    server = FakeSilexgisServer(clock: const SystemClock());
    a = await SilexgisTestDevice.create(server, clock: const SystemClock());
    b = await SyncTestDevice.create();
    aArchives = SyncArchiveService(
      a.db,
      a.logger,
      assetsBaseDirResolver: () async => a.documentsDir,
    );
    final currentUser = CurrentUserService(
      a.db,
      UserRepository(a.db, () => a.logger),
      ConfigurationRepository(a.db),
    );
    await currentUser.initialize();
    decisions = buildDecisionsService(
      db: a.db,
      logger: a.logger,
      currentUser: currentUser,
      localState: a.localState,
      heldRows: a.heldRows,
    );
  });
  tearDown(() async {
    expect(server.faults, isEmpty);
    await a.dispose();
    await b.dispose();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> syncOk({bool fromBeginning = false}) async {
    await tick();
    await a.sync(fromBeginning: fromBeginning);
    expect(
      a.controller.progress.phase,
      SilexgisSyncPhase.completed,
      reason: a.controller.progress.message,
    );
    await tick();
  }

  var archives = 0;
  Future<void> aToB() async {
    final file = await aArchives.exportToZip(
      dir.path,
      filenameHint: 'a_${archives++}',
      includeDocumentationFiles: false,
      includeRasterMaps: false,
    );
    await b.sync.importFromZip(file.path);
    await tick();
  }

  Future<void> bToA() async {
    final file = await b.export(dir, 'b_${archives++}');
    await aArchives.importFromZip(file.path);
    await tick();
  }

  Future<Set<Uuid>> onA(String table) async => <Uuid>{
    for (final row in await a.db.customSelect('SELECT uuid FROM $table').get())
      Uuid.fromBytes(row.read('uuid')),
  };

  /// The identifiers of every feature row A sent after [seen] requests.
  List<String> rowsSentSince(int seen) => <String>[
    for (final request in server.requests.skip(seen))
      if (request.path == SilexgisContract.uploadPath(server.setId))
        for (final row
            in (request.jsonBody[SyncUploadSection.rows.wireName] as List? ??
                const <Object?>[]))
          (row as Map)['id'] as String,
  ];

  Future<List<PendingUploadRow>> pending({String to = profile}) =>
      SilexgisUploadBuilder(
        db: a.db,
        localState: a.localState,
        heldRows: a.heldRows,
        profileUuid: to,
        uploadsNewRoots: true,
      ).build();

  late Uuid surface;
  late Uuid cave;
  late Uuid area;
  late Uuid place;
  late Uuid areaPlace;

  /// A surveys an invented cave with an area and two places, sends it to the
  /// club and hands it to B.
  Future<void> shared() async {
    surface = await a.caves.addSurfaceArea(
      title: 'Masivul Inventat',
      generalAreaIdentifier: 'MI',
    );
    cave = await a.caves.addCave('Peștera Inventată', surfaceAreaUuid: surface);
    area = await a.caves.addCaveArea(cave, 'Galeria Nouă');
    place = await a.places.addCavePlaceFromCompanion(
      CavePlacesCompanion.insert(
        uuid: Uuid.v7(),
        title: 'Sala Mare',
        caveUuid: cave,
      ),
    );
    areaPlace = await a.places.addCavePlaceFromCompanion(
      CavePlacesCompanion.insert(
        uuid: Uuid.v7(),
        title: 'Sifonul',
        caveUuid: cave,
        caveAreaUuid: Value(area),
      ),
    );
    await syncOk();
    expect(server.liveFeatures, hasLength(5));
    await aToB();
    expect(await b.uuidsOf('cave_places'), <Uuid>{place, areaPlace});
  }

  /// The club deletes [id]; A hears of it, and then B's archive brings back
  /// what A no longer has.
  Future<void> deletedThereAndReturned(Uuid id) async {
    server.removeFeature(id.toString());
    await syncOk();
    await bToA();
  }

  group('a row the club deleted and an archive brought back', () {
    test('is on the phone again and is not sent, run after run', () async {
      await shared();
      server.removeFeature(place.toString());
      await syncOk();
      expect(await onA('cave_places'), <Uuid>{areaPlace});

      await bToA();
      expect(await onA('cave_places'), <Uuid>{place, areaPlace});
      final seen = server.requests.length;
      await syncOk();
      await syncOk();

      expect(rowsSentSince(seen), isEmpty);
      expect(server.isDeleted(place.toString()), isTrue);
      expect(a.controller.progress.refusals, isEmpty);
    });

    test('is listed as kept here only, and asks nothing', () async {
      await shared();
      await deletedThereAndReturned(place);
      await syncOk();

      final decision = (await decisions.decisions(profile)).single;
      expect(decision.title, 'Sala Mare');
      expect(decision.isReturned, isTrue);
      expect(decision.isKept, isTrue);
      expect(decision.isDeletedOnServer, isTrue);
      expect(decision.canUseServerVersion, isFalse);
      expect(decision.canDelete, isTrue);
      expect(decision.canSendAgainAsNew, isTrue);
      final reviews = a.controller.progress.reviews;
      expect(reviews.toDecide, 0);
      expect(reviews.waiting, 0);
      expect(reviews.keptAfterRemoval, 1);
    });

    test('says nothing while it is gone from here as well', () async {
      await shared();
      server.removeFeature(cave.toString());
      await syncOk();

      expect(await decisions.decisions(profile), isEmpty);
      expect(a.controller.progress.reviews.isEmpty, isTrue);
    });

    test('a cave stays off the server with everything in it, also what the '
        'other phone added, and is listed once', () async {
      await shared();
      await b.places.addCavePlace(cave, 'Găsit de B');
      await deletedThereAndReturned(cave);
      expect(await onA('caves'), <Uuid>{cave});
      expect(await onA('cave_places'), hasLength(3));

      final seen = server.requests.length;
      await syncOk();

      expect(rowsSentSince(seen), isEmpty);
      final decision = (await decisions.decisions(profile)).single;
      expect(decision.held.entityUuid, cave);
      expect(a.controller.progress.reviews.keptAfterRemoval, 1);
    });

    test('a surface area stays off with its cave', () async {
      await shared();
      await deletedThereAndReturned(surface);
      expect(await onA('caves'), <Uuid>{cave});

      expect(await pending(), isEmpty);
      expect(
        (await decisions.decisions(profile)).single.held.entityUuid,
        surface,
      );
    });

    test('is known also when this phone never had it', () async {
      await shared();
      await b.places.addCavePlace(cave, 'Altă sală');
      final other = await b.placeUuid(cave, 'Altă sală');
      // Put there by somebody and deleted before A synced again.
      server.putFeature(<String, Object?>{
        ...server.feature(place.toString())!,
        'id': other.toString(),
      });
      await deletedThereAndReturned(other);
      expect(await onA('cave_places'), contains(other));

      expect(await pending(), isEmpty);
      expect(
        (await decisions.decisions(profile)).single.held.entityTable,
        'cave_places',
      );
    });

    test('edited here or by the other phone, it is still not sent', () async {
      await shared();
      server.removeFeature(place.toString());
      await syncOk();
      await b.places.updateCavePlace(
        place,
        const CavePlacesCompanion(title: Value('Numită de B')),
      );
      await bToA();
      final seen = server.requests.length;
      await syncOk();
      await a.places.updateCavePlace(
        place,
        const CavePlacesCompanion(title: Value('Numită de A')),
      );
      await syncOk();

      expect(rowsSentSince(seen), isEmpty);
      expect(await onA('cave_places'), contains(place));
    });

    test('is not removed again by a full read, nor does it hold back the '
        'removal of the cave it is in', () async {
      await shared();
      await deletedThereAndReturned(place);

      await syncOk(fromBeginning: true);
      expect(await onA('cave_places'), <Uuid>{place, areaPlace});
      expect(await pending(), isEmpty);

      server.removeFeature(cave.toString());
      await syncOk();
      expect(await onA('caves'), isEmpty);
      expect(await decisions.decisions(profile), isEmpty);
    });

    test('goes up when the caver sends it again as new, and its old self '
        'stays off for good', () async {
      await shared();
      await deletedThereAndReturned(cave);

      await decisions.sendAgainAsNew(
        profile,
        (await decisions.decisions(profile)).single,
      );
      await syncOk();

      final names = server.liveFeatures.map((row) => row['name']).toList();
      expect(
        names,
        unorderedEquals(<String>[
          'Masivul Inventat',
          'Peștera Inventată',
          'Galeria Nouă',
          'Sala Mare',
          'Sifonul',
        ]),
      );
      expect(server.isDeleted(cave.toString()), isTrue);
      expect(await decisions.decisions(profile), isEmpty);
      // Whatever B still hands over under the old identifiers.
      await bToA();
      expect(await pending(), isEmpty);
    });

    test('deleted here, it goes on the other phone too, and is still known if '
        'it comes back once more', () async {
      await shared();
      await deletedThereAndReturned(area);
      expect(await onA('cave_places'), <Uuid>{place, areaPlace});

      final item = (await decisions.decisions(profile)).single;
      expect(item.held.entityUuid, area);
      await decisions.delete(a.profile, item);

      // With what is inside it, as the caver is told.
      expect(await onA('cave_areas'), isEmpty);
      expect(await onA('cave_places'), <Uuid>{place});
      await tick();
      // An edit made on B after the deletion outlives it.
      await b.db.customStatement(
        'UPDATE cave_areas SET updated_at = ? WHERE uuid = ?',
        <Object?>[
          DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch,
          area.bytes,
        ],
      );
      await bToA();
      expect(await onA('cave_areas'), <Uuid>{area});
      expect(await pending(), isEmpty);
    });

    test('is free to go to another server', () async {
      await shared();
      await deletedThereAndReturned(cave);

      expect(await pending(), isEmpty);
      expect(
        (await pending(to: 'p-2')).map((row) => row.entityUuid),
        containsAll(<Uuid>[surface, cave, area, place, areaPlace]),
      );
    });

    test('takes its trips, maps, photos and 3D stations with it', () async {
      await shared();
      final trip = Uuid.v7();
      final map = Uuid.v7();
      final photo = Uuid.v7();
      final now = DateTime.now().millisecondsSinceEpoch;
      await b.db
          .into(b.db.caveTrips)
          .insert(
            CaveTripsCompanion.insert(
              uuid: trip,
              caveUuid: cave,
              title: 'Tură inventată',
              tripStartedAt: now,
              updatedAt: Value(now),
            ),
          );
      await b.db
          .into(b.db.caveTripPoints)
          .insert(
            CaveTripPointsCompanion.insert(
              uuid: Uuid.v7(),
              caveTripUuid: trip,
              cavePlaceUuid: Value(place),
              scannedAt: now,
              updatedAt: Value(now),
            ),
          );
      await b.db
          .into(b.db.rasterMaps)
          .insert(
            RasterMapsCompanion.insert(
              uuid: map,
              title: 'Plan inventat',
              mapType: 'plane view',
              fileName: 'raster_maps/plan.png',
              caveUuid: cave,
              updatedAt: Value(now),
            ),
          );
      await b.db
          .into(b.db.cavePlaceToRasterMapDefinitions)
          .insert(
            CavePlaceToRasterMapDefinitionsCompanion.insert(
              uuid: Uuid.v7(),
              cavePlaceUuid: place,
              rasterMapUuid: map,
              xCoordinate: const Value(10),
              yCoordinate: const Value(20),
              updatedAt: Value(now),
            ),
          );
      await b.db
          .into(b.db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: photo,
              title: 'intrare.jpg',
              fileName: 'documentation_files/intrare.jpg',
              fileSize: 10,
              fileType: 'photo',
              updatedAt: Value(now),
            ),
          );
      await b.db
          .into(b.db.documentationFilesToGeofeatures)
          .insert(
            DocumentationFilesToGeofeaturesCompanion.insert(
              uuid: Uuid.v7(),
              geofeatureType: GeofeatureType.cave.dbValue,
              documentationFileUuid: photo,
              geofeatureUuid: Value(cave),
              createdAt: Value(now),
            ),
          );
      await b.db
          .into(b.db.cavePlaceModelStations)
          .insert(
            CavePlaceModelStationsCompanion.insert(
              uuid: Uuid.v7(),
              cavePlaceUuid: place,
              caveUuid: cave,
              documentationFileUuid: photo,
              station: 'inventat.1',
              updatedAt: Value(now),
            ),
          );
      await deletedThereAndReturned(cave);
      // All of it is here.
      for (final table in <String>[
        'cave_trips',
        'cave_trip_points',
        'raster_maps',
        'cave_place_to_raster_map_definitions',
        'documentation_files_to_geofeatures',
        'cave_place_model_stations',
      ]) {
        expect(await onA(table), hasLength(1), reason: table);
      }

      Future<Map<String, int>> sent() async {
        final trips = SilexgisTripStateRepository(a.db);
        final rasters = SilexgisRasterStateRepository(a.db);
        final staged = SilexgisStagedUploadRepository(a.db);
        final tripAnswers = SilexgisTripUploadAnswers(
          localState: a.localState,
          heldRows: a.heldRows,
          trips: trips,
          profileUuid: profile,
        );
        SilexgisStreamCursorStore cursor(SyncStream stream) =>
            SilexgisStreamCursorStore(
              localState: a.localState,
              profileUuid: profile,
              setId: server.setId,
              stream: stream,
            );
        final context = SilexgisUploadContext(
          rowsSent: <Uuid>{
            for (final row in await pending())
              if (!row.isDelete) row.entityUuid,
          },
        );
        final recordings = await SilexgisTripRecordingsUploadPart(
          db: a.db,
          localState: a.localState,
          heldRows: a.heldRows,
          answers: tripAnswers,
          profileUuid: profile,
        ).build(context);
        final scans = await SilexgisTripPointsUploadPart(
          db: a.db,
          localState: a.localState,
          heldRows: a.heldRows,
          trips: trips,
          answers: tripAnswers,
          profileUuid: profile,
        ).build(context);
        // The map part needs a server to stage a picture on; what it goes by
        // is the cave, as the recording does.
        if (context.rowsSent.contains(cave)) context.rasterMapsSent.add(map);
        final pins = await SilexgisRasterPinsUploadPart(
          db: a.db,
          localState: a.localState,
          heldRows: a.heldRows,
          rasters: rasters,
          answers: SilexgisRasterUploadAnswers(
            localState: a.localState,
            heldRows: a.heldRows,
            rasters: rasters,
            staged: staged,
            rastersCursor: cursor(SyncStream.rasters),
            profileUuid: profile,
          ),
          profileUuid: profile,
        ).build(context);
        final plan = await SilexgisDocumentUploadPlanner(
          db: a.db,
          localState: a.localState,
          heldRows: a.heldRows,
          copies: SilexgisFileCopyRepository(a.db),
          staged: staged,
          catalogue: SilexgisDocumentCatalogueRepository(a.db),
          serverLinks: SilexgisServerLinkRepository(a.db),
          profileUuid: profile,
        ).plan(context);
        // The photo stands in for a survey file the server holds.
        await a.localState.writeRevision(
          profile,
          photo,
          entityTable: 'documentation_files',
          revision: 'r-1',
          localUpdatedAt: now,
        );
        final stations = await SilexgisPlaceStationsUploadPart(
          db: a.db,
          localState: a.localState,
          heldRows: a.heldRows,
          models: SilexgisSurveyModelRepository(a.db),
          surveyModelsCursor: cursor(SyncStream.surveyModels),
          profileUuid: profile,
        ).build(context);
        await a.localState.forgetRevisions(profile, <Uuid>[photo]);
        return <String, int>{
          'recordings': recordings.length,
          'scans': scans.length,
          'pins': pins.length,
          'documents': plan.documents.length,
          'links': plan.links.length,
          'stations': stations.length,
        };
      }

      expect((await sent()).values.toSet(), <int>{0});

      // Sent again as new, the cave takes all of them along.
      await decisions.sendAgainAsNew(
        profile,
        (await decisions.decisions(profile)).single,
      );
      cave = (await onA('caves')).single;
      expect((await sent()).values.toSet(), <int>{1});
    });
  });

  group('a row the club put back', () {
    /// Puts [id] back as it was, as undoing an import does there.
    void putBack(Uuid id, Map<String, Object?> json) =>
        server.putFeature(<String, Object?>{...json, 'id': id.toString()});

    test('syncs again like any other, gone from here or returned', () async {
      await shared();
      final json = server.feature(place.toString())!;
      server.removeFeature(place.toString());
      await syncOk();
      putBack(place, json);
      await syncOk();
      expect(await onA('cave_places'), contains(place));

      await deletedThereAndReturned(place);
      expect(await decisions.decisions(profile), hasLength(1));
      putBack(place, json);
      await syncOk();

      expect(await decisions.decisions(profile), isEmpty);
      await a.places.updateCavePlace(
        place,
        const CavePlacesCompanion(title: Value('Sala Mare de Jos')),
      );
      await syncOk();
      expect(server.feature(place.toString())?['name'], 'Sala Mare de Jos');
      expect(a.controller.progress.refusals, isEmpty);
    });

    test('is put to the caver when it was changed here meanwhile', () async {
      await shared();
      final json = server.feature(place.toString())!;
      await deletedThereAndReturned(place);
      await a.places.updateCavePlace(
        place,
        const CavePlacesCompanion(title: Value('Numită de A')),
      );
      putBack(place, json);
      await syncOk();

      SilexgisDecision decision = (await decisions.decisions(profile)).single;
      expect(decision.isConflict, isTrue);
      expect(decision.isDeletedOnServer, isFalse);
      expect(decision.isNew, isFalse);
      expect(decision.title, 'Numită de A');
      expect(server.feature(place.toString())?['name'], 'Sala Mare');

      await decisions.sendMineAnyway(profile, decision);
      await syncOk();
      expect(server.feature(place.toString())?['name'], 'Numită de A');
    });
  });

  group('a photo the club took off a cave and an archive brought back', () {
    late Uuid photo;
    late SilexgisServerLinkRepository serverLinks;
    late SilexgisDocumentCatalogueRepository catalogue;

    Future<void> hang(AppDatabase db, {DateTime? at}) => db
        .into(db.documentationFilesToGeofeatures)
        .insert(
          DocumentationFilesToGeofeaturesCompanion.insert(
            uuid: Uuid.v7(),
            geofeatureType: GeofeatureType.cave.dbValue,
            documentationFileUuid: photo,
            geofeatureUuid: Value(cave),
            createdAt: Value((at ?? DateTime.now()).millisecondsSinceEpoch),
            updatedAt: Value((at ?? DateTime.now()).millisecondsSinceEpoch),
          ),
        );

    SyncDocumentsPage listing({
      List<String> links = const <String>[],
      List<String> gone = const <String>[],
    }) => SyncDocumentsPage.fromJson(<String, Object?>{
      'setRevision': 1,
      'links': <Object?>[
        for (final id in links)
          <String, Object?>{
            'id': id,
            'documentId': photo.toString(),
            'target': <String, Object?>{
              'kind': SyncDocumentLink.targetFeature,
              'id': cave.toString(),
            },
            'role': 'photoOther',
            'caption': null,
            'sortOrder': 0,
            'isPrimary': false,
            'inDefaultSet': false,
            'revision': 'l-1',
            'document': <String, Object?>{
              'id': photo.toString(),
              'versionId': 'v-1',
              'title': 'intrare.jpg',
              'description': null,
              'fileKind': 'photo',
              'mimeType': 'image/jpeg',
              'sizeBytes': 10,
              'sha256': null,
              'reach': 'original',
              'renditions': const <Object?>[],
              'capturedAt': null,
              'updatedAt': '2026-11-20T10:00:00Z',
              'createdByDeviceUserId': null,
            },
          },
      ],
      'tombstones': <Object?>[
        for (final id in gone)
          <String, Object?>{'id': id, 'deletedAt': '2026-11-21T10:00:00Z'},
      ],
      'nextCursor': 'd-1',
      'hasMore': false,
    });

    /// One read of the documents stream, as the runner applies a page.
    Future<void> read(SyncDocumentsPage page) async {
      final follower = SilexgisLinkRemovalFollower(
        db: a.db,
        logger: a.logger,
        catalogue: catalogue,
        copies: SilexgisFileCopyRepository(a.db),
        serverLinks: serverLinks,
        heldRows: a.heldRows,
        profileUuid: profile,
      );
      final applied = await catalogue.applyPage(profile, page);
      await follower.follow(applied.tombstonedLinkIds, applied.removedLinks);
      await follower.settle();
      await tick();
    }

    Future<SilexgisDocumentPlan> plan() async => SilexgisDocumentUploadPlanner(
      db: a.db,
      localState: a.localState,
      heldRows: a.heldRows,
      copies: SilexgisFileCopyRepository(a.db),
      staged: SilexgisStagedUploadRepository(a.db),
      catalogue: catalogue,
      serverLinks: serverLinks,
      profileUuid: profile,
    ).plan(SilexgisUploadContext());

    final linkId = Uuid.v7().toString();

    /// A photo fetched from the server hangs on the cave on both phones; the
    /// club takes it off, and A follows.
    Future<void> takenOff() async {
      serverLinks = SilexgisServerLinkRepository(a.db);
      catalogue = SilexgisDocumentCatalogueRepository(a.db);
      await shared();
      photo = Uuid.v7();
      final now = DateTime.now().millisecondsSinceEpoch;
      await a.db
          .into(a.db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: photo,
              title: 'intrare.jpg',
              fileName: 'documentation_files/intrare.jpg',
              fileSize: 10,
              fileType: 'photo',
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      await SilexgisFileCopyRepository(a.db).register(
        SilexgisFileCopyEntry(
          documentUuid: photo,
          heldAs: SilexgisHeldAs.original,
          origin: SilexgisCopyOrigin.server,
          versionId: 'v-1',
        ),
      );
      await a.localState.writeRevision(
        profile,
        photo,
        entityTable: 'documentation_files',
        revision: 'r-1',
        localUpdatedAt: now,
      );
      await hang(a.db);
      await read(listing(links: <String>[linkId]));
      await serverLinks.record(
        profile,
        SilexgisServerLinkEntry(
          documentUuid: photo,
          targetKind: SyncDocumentLink.targetFeature,
          targetId: cave,
          linkId: linkId,
        ),
      );
      await aToB();
      expect(
        await b.uuidsOf('documentation_files_to_geofeatures'),
        hasLength(1),
      );
      await read(listing(gone: <String>[linkId]));
      expect(await onA('documentation_files_to_geofeatures'), isEmpty);
    }

    test('hangs here again and is not hung there', () async {
      await takenOff();
      await bToA();

      expect(await onA('documentation_files_to_geofeatures'), hasLength(1));
      expect((await plan()).links, isEmpty);
      final decision = (await decisions.decisions(profile)).single;
      expect(decision.section, SyncUploadSection.documentLinks);
      expect(decision.title, 'intrare.jpg');
      expect(decision.isKept, isTrue);
    });

    test('is known also under an identifier of the other phone\'s own, and '
        'brings no document up', () async {
      await takenOff();
      final made = DateTime.now().subtract(const Duration(days: 1));
      await b.db.delete(b.db.documentationFilesToGeofeatures).go();
      await hang(b.db, at: made);
      await a.db.delete(a.db.documentationFiles).go();
      await a.localState.forgetRevisions(profile, <Uuid>[photo]);
      await SilexgisFileCopyRepository(a.db).forget(photo);
      await bToA();
      expect(await onA('documentation_files_to_geofeatures'), hasLength(1));

      final going = await plan();
      expect(going.links, isEmpty);
      expect(going.documents, isEmpty);
    });

    test('goes there again when the caver sends it', () async {
      await takenOff();
      await bToA();
      final decision = (await decisions.decisions(profile)).single;
      await decisions.sendAgainAsNew(profile, decision);
      expect((await plan()).links.single.targetId, cave);
      expect(await decisions.decisions(profile), isEmpty);
    });

    test('hung anew by the caver, it goes there', () async {
      await takenOff();
      await hang(a.db);

      expect((await plan()).links.single.targetId, cave);
      expect(await decisions.decisions(profile), isEmpty);
    });

    test('deleted here, it goes on the other phone too', () async {
      await takenOff();
      await bToA();
      await decisions.delete(
        a.profile,
        (await decisions.decisions(profile)).single,
      );
      await tick();
      await aToB();

      expect(await onA('documentation_files_to_geofeatures'), isEmpty);
      expect(await b.uuidsOf('documentation_files_to_geofeatures'), isEmpty);
      expect(await b.uuidsOf('documentation_files'), <Uuid>{photo});
    });

    test('put back there, it is hung here under its old identifier, so the '
        'other phone\'s copy is neither a double nor a question', () async {
      await takenOff();
      await read(listing(links: <String>[Uuid.v7().toString()]));
      final linked = await SilexgisDocumentLinker(
        db: a.db,
        logger: a.logger,
        catalogue: catalogue,
        copies: SilexgisFileCopyRepository(a.db),
        serverLinks: serverLinks,
        heldRows: a.heldRows,
        profileUuid: profile,
      ).linkFetched();
      expect(linked, 1);
      expect((await plan()).links, isEmpty);
      await tick();
      final had = await b.uuidsOf('documentation_files_to_geofeatures');
      await aToB();
      await bToA();

      expect(await onA('documentation_files_to_geofeatures'), had);
      expect(await b.uuidsOf('documentation_files_to_geofeatures'), had);
      for (final db in <AppDatabase>[a.db, b.db]) {
        expect(await db.select(db.archiveHeldRow).get(), isEmpty);
      }
      expect(await decisions.decisions(profile), isEmpty);
    });

    test('listed there again, it is not taken for removed', () async {
      await takenOff();
      await bToA();
      await read(listing(links: <String>[Uuid.v7().toString()]));

      expect(await decisions.decisions(profile), isEmpty);
      expect((await plan()).links, isEmpty);
      expect(await serverLinks.readAll(profile), hasLength(1));
    });
  });

  test('a phone that recorded the server\'s removals as the caver\'s own does '
      'not take the row back at all', () async {
    await shared();
    server.removeFeature(place.toString());
    await syncOk();
    // As an earlier version of the app logged it.
    await a.logger.logDelete(
      'cave_places',
      place,
      oldValues: const <String, Object?>{},
    );
    await tick();
    await bToA();

    expect(await onA('cave_places'), <Uuid>{areaPlace});
    await aToB();
    expect(await b.uuidsOf('cave_places'), <Uuid>{areaPlace});
    expect(
      await a.db.select(a.db.changeLog).get(),
      contains(
        predicate<ChangeLogData>(
          (e) => e.entityUuid == place && e.changeType == ChangeType.delete,
        ),
      ),
    );
  });
}
