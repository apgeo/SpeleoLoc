import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_capabilities.dart';
import 'package:speleoloc/services/silexgis/model/sync_stream.dart';
import 'package:speleoloc/services/silexgis/model/sync_survey_models.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_file_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_http.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_copies.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_models_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/clock.dart';

import 'contract_fixtures.dart';
import 'scripted_client.dart';
import 'token_source.dart';

/// Survey models down: listed into local-only state, their files fetched
/// into copies under the document's identifier and checked against what was
/// listed, removed with their mappings when the server says so or a full
/// read no longer lists them — and places at stations written once their
/// survey's file is here.
void main() {
  const profile = 'p-1';
  const setId = 'set-1';
  const capabilities = SilexgisCapabilities(
    contractVersion: 1,
    pageSizeMax: 500,
    uploadRowsMax: 500,
    features: <String>['download', 'surveyModels'],
  );
  final baseUri = Uri.parse('https://club.example.org');
  final clock = FakeClock(DateTime.utc(2026, 11, 1, 8));
  const revision = '2026-11-01T12:00:00Z';

  // Invented bytes of the sizes recording 31 lists; never a real survey.
  final loxBytes = List<int>.generate(29, (i) => i);
  final survexBytes = List<int>.generate(32, (i) => 200 - i);

  late Directory base;
  late AppDatabase db;
  late ChangeLogger logger;
  late SilexgisLocalStateRepository localState;
  late SilexgisHeldRowRepository heldRows;
  late SilexgisSurveyModelRepository models;
  late SilexgisFileCopyRepository fileCopies;
  late SilexgisSurveyModelCopies copies;
  late SilexgisSurveyModelApplier applier;

  final caveId = Uuid.v7();
  final placeId = Uuid.v7();
  final loxModel = Uuid.v7();
  final loxDocument = Uuid.v7();
  final survexModel = Uuid.v7();
  final survexDocument = Uuid.v7();
  final withheldModel = Uuid.v7();
  final mappingId = Uuid.v7();

  setUp(() async {
    base = await Directory.systemTemp.createTemp('silexgis_models_down_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger loggerRef;
    final currentUser = CurrentUserService(
      db,
      UserRepository(db, () => loggerRef),
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    logger = loggerRef = ChangeLogger(db, currentUser, clock: clock);
    localState = SilexgisLocalStateRepository(db, clock: clock);
    heldRows = SilexgisHeldRowRepository(db, clock: clock);
    models = SilexgisSurveyModelRepository(db);
    fileCopies = SilexgisFileCopyRepository(db, clock: clock);
    copies = SilexgisSurveyModelCopies(
      db: db,
      logger: logger,
      copies: fileCopies,
      baseDir: () async => base,
      clock: clock,
    );
    applier = SilexgisSurveyModelApplier(
      db: db,
      logger: logger,
      localState: localState,
      heldRows: heldRows,
      models: models,
      copies: copies,
      profileUuid: profile,
      clock: clock,
    );
    await db.into(db.caves).insert(Cave(uuid: caveId, title: 'Invented'));
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlace(
            uuid: placeId,
            title: 'Sump',
            caveUuid: caveId,
            isEntrance: 0,
            isMainEntrance: 0,
          ),
        );
  });
  tearDown(() async {
    await db.close();
    await base.delete(recursive: true);
  });

  /// Recording 31, its placeholders filled with identifiers this device can
  /// hold and fingerprints of the invented bytes.
  Map<String, Object?> recorded31({String cursor = 'models-c1'}) =>
      fillPlaceholders(
            ContractExchange('31-survey-models-first-page').responseBody,
            <String, String>{
              '<lox-model>': loxModel.toString(),
              '<lox-document>': loxDocument.toString(),
              '<lox-version>': 'v-lox-1',
              '<lox-sha256>': sha256.convert(loxBytes).toString(),
              '<survex-model>': survexModel.toString(),
              '<survex-document>': survexDocument.toString(),
              '<survex-version>': 'v-3d-1',
              '<survex-sha256>': sha256.convert(survexBytes).toString(),
              '<withheld-model>': withheldModel.toString(),
              '<cave>': caveId.toString(),
              '<place>': placeId.toString(),
              '<place-station>': mappingId.toString(),
              '<timestamp>': revision,
              '<cursor>': cursor,
            },
          )!
          as Map<String, Object?>;

  SyncSurveyModelsPage page31() => SyncSurveyModelsPage.fromJson(recorded31());

  SyncSurveyModelsPage pageOf({
    List<Map<String, Object?>> models = const <Map<String, Object?>>[],
    List<String> tombstones = const <String>[],
    List<Map<String, Object?>> placeStations = const <Map<String, Object?>>[],
    List<String> placeStationTombstones = const <String>[],
  }) => SyncSurveyModelsPage.fromJson(<String, Object?>{
    'setRevision': 1,
    'models': models,
    'tombstones': <Object?>[
      for (final id in tombstones)
        <String, Object?>{'id': id, 'deleted': true, 'revision': revision},
    ],
    'placeStations': placeStations,
    'placeStationTombstones': <Object?>[
      for (final id in placeStationTombstones)
        <String, Object?>{'id': id, 'deleted': true, 'revision': revision},
    ],
    'nextCursor': 'c',
    'hasMore': false,
  });

  Future<DocumentationFile?> doc(Uuid id) => (db.select(
    db.documentationFiles,
  )..where((t) => t.uuid.equalsValue(id))).getSingleOrNull();

  Future<List<CavePlaceModelStation>> mappings() =>
      db.select(db.cavePlaceModelStations).get();

  /// Holds [document] as a fetched copy, without going over the wire.
  Future<void> holdCopy(Uuid document, Uuid model) async {
    final file = File('${base.path}/documentation_files/m_$document.lox');
    await file.create(recursive: true);
    await file.writeAsBytes(loxBytes);
    await copies.store(
      documentUuid: document,
      caveUuid: caveId,
      title: 'Sistemul.lox',
      relativePath: 'documentation_files/m_$document.lox',
      sizeBytes: loxBytes.length,
      sha256: sha256.convert(loxBytes).toString(),
      versionId: 'v-lox-1',
    );
    await models.recordFetched(profile, model, 'v-lox-1');
  }

  group('the stream', () {
    test('lists the models, drops the withheld one, and leaves a mapping '
        'whose survey is not here yet', () async {
      final applied = await applier.applyPage(page31());

      expect(applied.models, 2);
      expect(applied.withoutPlaceOrSurvey, 1);
      final recorded = await models.readAll(profile);
      expect(recorded.keys, unorderedEquals(<Uuid>[loxModel, survexModel]));
      expect(recorded[loxModel]!.documentId, loxDocument);
      expect(recorded[loxModel]!.isCurrent, isTrue);
      expect(recorded[loxModel]!.fetchedVersionId, isNull);
      expect(await mappings(), isEmpty);
    });

    test(
      'a mapping arrives once its survey is here, with its revision',
      () async {
        await applier.applyPage(page31());
        await holdCopy(loxDocument, loxModel);

        final applied = await applier.applyPage(page31());

        expect(applied.mappingsInserted, 1);
        final mapping = (await mappings()).single;
        expect(mapping.uuid, mappingId);
        expect(mapping.cavePlaceUuid, placeId);
        expect(mapping.caveUuid, caveId);
        expect(mapping.documentationFileUuid, loxDocument);
        expect(mapping.station, '1.12');
        expect(mapping.needsReview, 0);
        final stored = (await localState.readRevisions(profile))[mappingId]!;
        expect(stored.revision, revision);
        expect(stored.entityTable, SilexgisSurveyTables.placeStations);
        // Written as the server's, not as the caver's edit.
        expect(
          await db.select(db.changeLog).get(),
          isEmpty,
          reason: 'server-driven writes are not logged',
        );
      },
    );

    test('a splay end is written as needing review', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      await applier.applyPage(
        pageOf(
          placeStations: <Map<String, Object?>>[
            <String, Object?>{
              'id': mappingId.toString(),
              'placeId': placeId.toString(),
              'surveyModelId': loxModel.toString(),
              'station': 'A.3',
              'splay': <Object?>[1.5, -2, 0.25],
              'revision': revision,
            },
          ],
        ),
      );
      final mapping = (await mappings()).single;
      expect(mapping.needsReview, 1);
      expect(
        <double?>[mapping.splayEast, mapping.splayNorth, mapping.splayUp],
        <double>[1.5, -2, 0.25],
      );
    });

    test('a mapping the caver edited since is left as they have it', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      await applier.applyPage(page31());
      await (db.update(
        db.cavePlaceModelStations,
      )..where((t) => t.uuid.equalsValue(mappingId))).write(
        const CavePlaceModelStationsCompanion(
          station: Value('1.13'),
          updatedAt: Value(1),
        ),
      );

      final applied = await applier.applyPage(page31());

      expect(applied.heldBack, 1);
      expect((await mappings()).single.station, '1.13');
    });

    test(
      'a mapping waiting for a reviewer is left as the caver has it',
      () async {
        await applier.applyPage(page31());
        await holdCopy(loxDocument, loxModel);
        await applier.applyPage(page31());
        await heldRows.recordHeld(profile, <SilexgisHeldEntry>[
          SilexgisHeldEntry(
            section: SyncUploadSection.placeStations,
            entityUuid: mappingId,
            entityTable: SilexgisSurveyTables.placeStations,
            reviewId: 'rv-1',
          ),
        ]);
        final applied = await applier.applyPage(
          pageOf(placeStationTombstones: <String>[mappingId.toString()]),
        );
        expect(applied.heldBack, 1);
        expect(await mappings(), hasLength(1));
      },
    );

    test('another local mapping of the place in that survey is kept', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      final mine = Uuid.v7();
      await db
          .into(db.cavePlaceModelStations)
          .insert(
            CavePlaceModelStationsCompanion.insert(
              uuid: mine,
              cavePlaceUuid: placeId,
              caveUuid: caveId,
              documentationFileUuid: loxDocument,
              station: '1.2',
            ),
          );

      final applied = await applier.applyPage(page31());

      expect(applied.collisions, <Uuid>[mappingId]);
      expect((await mappings()).single.uuid, mine);
    });

    test('a removed mapping goes, and its revision with it', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      await applier.applyPage(page31());

      final applied = await applier.applyPage(
        pageOf(placeStationTombstones: <String>[mappingId.toString()]),
      );

      expect(applied.mappingsRemoved, 1);
      expect(await mappings(), isEmpty);
      expect((await localState.readRevisions(profile))[mappingId], isNull);
    });

    test('a removed model takes its copy, its mappings and the cave\'s '
        'choice of it', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      await applier.applyPage(page31());
      await db
          .into(db.caveDefaultSurveyModels)
          .insert(
            CaveDefaultSurveyModelsCompanion.insert(
              uuid: Uuid.v7(),
              caveUuid: caveId,
              documentationFileUuid: loxDocument,
            ),
          );
      final path = (await doc(loxDocument))!.fileName;

      final applied = await applier.applyPage(
        pageOf(tombstones: <String>[loxModel.toString()]),
      );

      expect(applied.modelsRemoved, 1);
      expect(await doc(loxDocument), isNull);
      expect(await File('${base.path}/$path').exists(), isFalse);
      expect(await mappings(), isEmpty);
      expect(await db.select(db.caveDefaultSurveyModels).get(), isEmpty);
      expect(await fileCopies.read(loxDocument), isNull);
      expect((await localState.readRevisions(profile))[mappingId], isNull);
      expect((await models.readAll(profile)).keys, <Uuid>[survexModel]);
    });

    test('a removed model takes the held entries of its mappings, and '
        'counts those the server had not taken', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      await applier.applyPage(page31());
      final otherPlace = Uuid.v7();
      await db
          .into(db.cavePlaces)
          .insert(
            CavePlace(
              uuid: otherPlace,
              title: 'Dome',
              caveUuid: caveId,
              isEntrance: 0,
              isMainEntrance: 0,
            ),
          );
      // Made here and not sent yet.
      await db
          .into(db.cavePlaceModelStations)
          .insert(
            CavePlaceModelStationsCompanion.insert(
              uuid: Uuid.v7(),
              cavePlaceUuid: otherPlace,
              caveUuid: caveId,
              documentationFileUuid: loxDocument,
              station: '1.4',
            ),
          );
      // The server's own, now waiting for a reviewer.
      await heldRows.recordHeld(profile, <SilexgisHeldEntry>[
        SilexgisHeldEntry(
          section: SyncUploadSection.placeStations,
          entityUuid: mappingId,
          entityTable: SilexgisSurveyTables.placeStations,
          reviewId: 'rv-1',
        ),
      ]);

      final applied = await applier.applyPage(
        pageOf(tombstones: <String>[loxModel.toString()]),
      );

      expect(applied.modelsRemoved, 1);
      expect(applied.unsentMappingsDropped, 2);
      expect(await mappings(), isEmpty);
      expect(
        await heldRows.readSection(profile, SyncUploadSection.placeStations),
        isEmpty,
      );
    });

    test('a removed model whose mappings agree with the server counts none '
        'dropped', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      await applier.applyPage(page31());

      final applied = await applier.applyPage(
        pageOf(tombstones: <String>[loxModel.toString()]),
      );

      expect(applied.modelsRemoved, 1);
      expect(applied.unsentMappingsDropped, 0);
    });

    test('the caver\'s own file stays when its model goes', () async {
      final own = File('${base.path}/documentation_files/own.lox');
      await own.create(recursive: true);
      await own.writeAsBytes(loxBytes);
      await db
          .into(db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: loxDocument,
              title: 'mine.lox',
              fileName: 'documentation_files/own.lox',
              fileSize: loxBytes.length,
              fileType: 'survey_model',
            ),
          );
      await applier.applyPage(page31());

      await applier.applyPage(
        pageOf(tombstones: <String>[loxModel.toString()]),
      );

      expect(await doc(loxDocument), isNotNull);
      expect(await own.exists(), isTrue);
    });
  });

  group('how a model is placed', () {
    Map<String, Object?> loxRow({
      String versionId = 'v-lox-1',
      String? sha256Hex,
      Map<String, Object?>? changes,
      bool isPlaced = true,
    }) {
      final row =
          (recorded31()['models']! as List).first as Map<String, Object?>;
      final placement = row['placement']! as Map<String, Object?>;
      return <String, Object?>{
        ...row,
        'versionId': versionId,
        'sha256': ?sha256Hex,
        'placement': isPlaced ? {...placement, ...?changes} : null,
      };
    }

    final loxSha = sha256.convert(loxBytes).toString();
    Future<CavePlacement?> placement([String? fileSha256]) async =>
        (await models.surveyedPlacements(
          loxDocument,
          fileSha256: fileSha256 ?? loxSha,
        )).singleOrNull?.placement;

    test('is kept with it, and is no edit of the caver\'s', () async {
      await applier.applyPage(page31());

      final placed = (await placement())!;
      expect(placed.basis, CavePlacementBasis.surveyed);
      expect(placed.filePoint, const SurveyPoint(350000, 400000, 0));
      expect((placed.longitude, placed.latitude), (23, 45));
      expect(placed.altitudeM, 800);
      expect(placed.horizontalScale, 1.0003);
      expect(
        await models.surveyedPlacements(
          survexDocument,
          fileSha256: sha256.convert(survexBytes).toString(),
        ),
        isEmpty,
        reason: 'the .3d of the same survey has none of its own',
      );
      expect(await db.select(db.changeLog).get(), isEmpty);
      expect(await localState.readRevisions(profile), isEmpty);
    });

    test('changes when the server says so', () async {
      await applier.applyPage(page31());
      await applier.applyPage(
        pageOf(
          models: [
            loxRow(changes: {'longitude': 23.5, 'turnDeg': -1}),
          ],
        ),
      );
      final placed = (await placement())!;
      expect(placed.longitude, 23.5);
      expect(placed.turnDegrees, 1);
    });

    test('may lack the height, also after having had one', () async {
      await applier.applyPage(page31());
      await applier.applyPage(
        pageOf(
          models: [
            loxRow(changes: {'altitudeM': null}),
          ],
        ),
      );
      final placed = (await placement())!;
      expect(placed.altitudeM, isNull);
      expect(placed.longitude, 23);
    });

    test('is dropped when the model comes again without one', () async {
      await applier.applyPage(page31());
      expect(await placement(), isNotNull);
      await applier.applyPage(pageOf(models: [loxRow(isPlaced: false)]));
      expect(await placement(), isNull);
      final row = (await models.readAll(profile))[loxModel]!;
      expect(row.placementLongitude, isNull);
      expect(row.placementAltitudeM, isNull);
      expect(row.sha256, loxSha, reason: 'the model itself stays');
    });

    test('goes with a withdrawn model', () async {
      await applier.applyPage(page31());
      await applier.applyPage(
        pageOf(tombstones: <String>[loxModel.toString()]),
      );
      expect(await placement(), isNull);
      expect((await models.readAll(profile)).keys, <Uuid>[survexModel]);
    });

    test('goes when the profile is forgotten', () async {
      await applier.applyPage(page31());
      await localState.forgetProfile(profile);
      expect(await placement(), isNull);
    });

    test('is never used with another file than the one listed', () async {
      await applier.applyPage(page31());
      await holdCopy(loxDocument, loxModel);
      final newer = sha256.convert(survexBytes).toString();
      await applier.applyPage(
        pageOf(
          models: [
            loxRow(
              versionId: 'v-lox-2',
              sha256Hex: newer,
              changes: {'originX': 1000},
            ),
          ],
        ),
      );

      // The phone still has the first file; the numbers are the second's.
      expect((await doc(loxDocument))!.fileHash, loxSha);
      expect(await placement(), isNull);
      expect((await placement(newer.toUpperCase()))!.filePoint.x, 1000);
    });

    test('is found under whichever sign-in lists it', () async {
      await applier.applyPage(page31());
      await models.record(
        'p-0',
        loxModel,
        caveId,
        loxDocument,
        SyncSurveyModel.fromJson(loxRow(isPlaced: false)),
      );
      expect(await placement(), isNotNull);
    });
  });

  group('the files', () {
    late _Files files;
    late ScriptedClient scripted;

    SilexgisSyncApi syncApi(List<ScriptedResponse> script) {
      scripted = ScriptedClient(script);
      return SilexgisSyncApi(
        SilexgisHttp(
          baseUri: baseUri,
          tokens: FixedTokenSource(),
          client: scripted,
        ),
      );
    }

    SilexgisSurveyModelFetcher fetcher(
      SilexgisSyncApi api, {
      SilexgisSurveyModelCopies? storingWith,
    }) {
      files = _Files();
      return SilexgisSurveyModelFetcher(
        db: db,
        api: api,
        fetcher: SilexgisFileFetcher(baseUri: baseUri, client: files),
        store: SilexgisDocumentFileStore(baseDir: () async => base),
        models: models,
        copies: storingWith ?? copies,
        profileUuid: profile,
      );
    }

    ScriptedResponse address(Uuid document) => ScriptedResponse.json(
      path: SilexgisContract.fileLinksPath,
      json: <String, Object?>{
        'links': <Object?>[
          <String, Object?>{
            'documentId': document.toString(),
            'rendition': 'original',
            'url': '/api/v1/files/f-$document/content?token=t1',
            'expiresAt': '2026-11-01T13:00:00Z',
          },
        ],
        'refused': const <Object?>[],
      },
    );

    ScriptedResponse stream({String cursor = 'models-c1'}) =>
        ScriptedResponse.json(
          path: SilexgisContract.surveyModelsPath(setId),
          json: recorded31(cursor: cursor),
        );

    /// The files under the storage folder, relative to it.
    Future<List<String>> stored() async {
      final folder = Directory(
        '${base.path}/${SilexgisDocumentFileStore.storageSubDir}',
      );
      if (!await folder.exists()) return const <String>[];
      return <String>[
        for (final entity in await folder.list().toList())
          if (entity is File) entity.uri.pathSegments.last,
      ];
    }

    test(
      'a format this build cannot open is not fetched, and counted',
      () async {
        final json = recorded31();
        final lox = ((json['models']! as List).first as Map<String, Object?>)
          ..['format'] = 'plt';
        await applier.applyPage(pageOf(models: <Map<String, Object?>>[lox]));
        final pending = fetcher(syncApi(<ScriptedResponse>[]));

        final report = await pending.fetchPending(only: <Uuid>{loxModel});

        expect(report.unreadable, 1);
        expect(report.fetched, isEmpty);
        expect(report.failed, 0);
        expect(scripted.sent, isEmpty);
        expect(await doc(loxDocument), isNull);
        expect(await stored(), isEmpty);
      },
    );

    test('a file that cannot be recorded is removed, and fails its model '
        'alone', () async {
      await applier.applyPage(page31());
      final api = syncApi(<ScriptedResponse>[
        address(loxDocument),
        address(survexDocument),
      ]);
      final pending = fetcher(
        api,
        storingWith: _CopiesFailingOn(
          loxDocument,
          db: db,
          logger: logger,
          copies: fileCopies,
          baseDir: () async => base,
          clock: clock,
        ),
      );
      files
        ..serve('/api/v1/files/f-$loxDocument/content', loxBytes)
        ..serve('/api/v1/files/f-$survexDocument/content', survexBytes);

      final report = await pending.fetchPending();

      expect(report.failed, 1);
      expect(report.fetched, <Uuid>[survexModel]);
      expect(await doc(loxDocument), isNull);
      final survex = (await doc(survexDocument))!;
      // Only the file a record names is left.
      expect(await stored(), <String>[survex.fileName.split('/').last]);
      expect(
        (await models.readAll(profile))[loxModel]!.fetchedVersionId,
        isNull,
      );
    });

    test('a run reads the stream, fetches both files, and reads it again to '
        'bring the mappings', () async {
      final api = syncApi(<ScriptedResponse>[
        stream(),
        address(loxDocument),
        address(survexDocument),
        stream(cursor: 'models-c2'),
      ]);
      final pending = fetcher(api);
      files
        ..serve('/api/v1/files/f-$loxDocument/content', loxBytes)
        ..serve('/api/v1/files/f-$survexDocument/content', survexBytes);

      final report = await SilexgisSurveyModelsRunner(
        api: api,
        localState: localState,
        applier: applier,
        models: models,
        fetcher: pending,
        profileUuid: profile,
      ).run(setId, capabilities: capabilities);

      expect(scripted.isExhausted, isTrue);
      expect(report.pages, 2);
      expect(report.files.fetched, hasLength(2));
      final lox = (await doc(loxDocument))!;
      expect(lox.fileType, 'survey_model');
      expect(lox.title, 'Sistemul.lox');
      expect(lox.fileName, endsWith('Sistemul.lox'));
      expect(
        await File('${base.path}/${lox.fileName}').readAsBytes(),
        loxBytes,
      );
      expect(lox.fileHash, sha256.convert(loxBytes).toString());
      expect((await doc(survexDocument))!.title, 'Sistemul-3d.3d');
      final link = (await db.select(db.documentationFilesToGeofeatures).get())
          .firstWhere((l) => l.documentationFileUuid == loxDocument);
      expect(link.geofeatureUuid, caveId);
      expect(
        (await fileCopies.read(loxDocument))!.origin,
        SilexgisCopyOrigin.server,
      );
      expect((await mappings()).single.station, '1.12');
      expect(
        (await localState.readStreamCursor(
          profile,
          setId,
          SyncStream.surveyModels,
        )).cursor,
        'models-c2',
      );
    });

    test('bytes other than the ones listed are not stored', () async {
      await applier.applyPage(page31());
      final api = syncApi(<ScriptedResponse>[address(loxDocument)]);
      final pending = fetcher(api);
      files.serve('/api/v1/files/f-$loxDocument/content', survexBytes);

      final report = await pending.fetchPending(only: <Uuid>{loxModel});

      expect(report.failed, 1);
      expect(report.fetched, isEmpty);
      expect(await doc(loxDocument), isNull);
      expect(
        (await models.readAll(profile))[loxModel]!.fetchedVersionId,
        isNull,
      );
    });

    test(
      'no connection for the address counts as failed, not thrown',
      () async {
        await applier.applyPage(page31());
        final api = SilexgisSyncApi(
          SilexgisHttp(
            baseUri: baseUri,
            tokens: FixedTokenSource(),
            client: _OfflineClient(),
          ),
        );
        final pending = fetcher(api);

        final report = await pending.fetchPending();

        // Both models were tried; neither ended the run for the other.
        expect(report.failed, 2);
        expect(report.fetched, isEmpty);
        expect(await doc(loxDocument), isNull);
      },
    );

    test(
      'a new version replaces the copy\'s bytes, and its mappings stay',
      () async {
        await applier.applyPage(page31());
        await holdCopy(loxDocument, loxModel);
        await applier.applyPage(page31());
        final before = (await doc(loxDocument))!.fileName;
        final changed = List<int>.generate(29, (i) => 7);
        final json = recorded31();
        final lox = ((json['models']! as List).first as Map<String, Object?>)
          ..['versionId'] = 'v-lox-2'
          ..['sha256'] = sha256.convert(changed).toString();
        await applier.applyPage(pageOf(models: <Map<String, Object?>>[lox]));
        final api = syncApi(<ScriptedResponse>[address(loxDocument)]);
        final pending = fetcher(api);
        files.serve('/api/v1/files/f-$loxDocument/content', changed);

        final report = await pending.fetchPending(only: <Uuid>{loxModel});

        expect(report.fetched, <Uuid>[loxModel]);
        final after = (await doc(loxDocument))!;
        expect(after.fileName, isNot(before));
        expect(await File('${base.path}/$before').exists(), isFalse);
        expect(
          await File('${base.path}/${after.fileName}').readAsBytes(),
          changed,
        );
        expect(await mappings(), hasLength(1));
      },
    );

    test('the caver\'s own file is never fetched over', () async {
      await db
          .into(db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: loxDocument,
              title: 'mine.lox',
              fileName: 'documentation_files/own.lox',
              fileSize: loxBytes.length,
              fileType: 'survey_model',
            ).copyWith(fileHash: Value(sha256.convert(loxBytes).toString())),
          );
      await applier.applyPage(page31());
      final pending = fetcher(syncApi(<ScriptedResponse>[]));

      final report = await pending.fetchPending(only: <Uuid>{loxModel});

      // Same bytes: counted as here, and nothing went over the wire.
      expect(report.fetched, <Uuid>[loxModel]);
      expect(scripted.sent, isEmpty);
      expect((await doc(loxDocument))!.title, 'mine.lox');
    });

    test(
      'a read from the beginning drops the models it no longer lists',
      () async {
        await applier.applyPage(page31());
        await holdCopy(loxDocument, loxModel);
        final json = recorded31()
          ..['models'] = <Object?>[(recorded31()['models']! as List).last];
        final api = syncApi(<ScriptedResponse>[
          ScriptedResponse.json(
            path: SilexgisContract.surveyModelsPath(setId),
            json: json,
          ),
        ]);

        final report = await SilexgisSurveyModelsRunner(
          api: api,
          localState: localState,
          applier: applier,
          models: models,
          profileUuid: profile,
        ).run(setId, capabilities: capabilities, fromBeginning: true);

        expect(report.applied.modelsRemoved, 1);
        expect(await doc(loxDocument), isNull);
        expect((await models.readAll(profile)).keys, <Uuid>[survexModel]);
      },
    );

    group('a read from the beginning cut short', () {
      /// The lox model alone, at [cursor], with [hasMore].
      ScriptedResponse loxOnly({required String cursor, bool hasMore = false}) {
        final json = recorded31(cursor: cursor)
          ..['models'] = <Object?>[(recorded31()['models']! as List).first]
          ..['placeStations'] = const <Object?>[]
          ..['hasMore'] = hasMore;
        return ScriptedResponse.json(
          path: SilexgisContract.surveyModelsPath(setId),
          json: json,
        );
      }

      Future<SilexgisSurveyModelsReport> run(
        SilexgisSyncApi api, {
        bool fromBeginning = false,
      }) => SilexgisSurveyModelsRunner(
        api: api,
        localState: localState,
        applier: applier,
        models: models,
        profileUuid: profile,
      ).run(setId, capabilities: capabilities, fromBeginning: fromBeginning);

      /// Both models listed earlier; then a read from the beginning that
      /// lists the lox model on its first page and breaks on its second.
      Future<void> cutShort() async {
        await applier.applyPage(page31());
        final api = syncApi(<ScriptedResponse>[
          loxOnly(cursor: 'models-p1', hasMore: true),
          ScriptedResponse.problem(
            path: SilexgisContract.surveyModelsPath(setId),
            status: 400,
            code: 'sync.invalid_request',
          ),
        ]);
        await expectLater(run(api, fromBeginning: true), throwsException);
        expect(
          (await models.readAll(profile)).keys,
          unorderedEquals(<Uuid>[loxModel, survexModel]),
        );
      }

      test('is read again from the beginning, and then drops what it no '
          'longer lists', () async {
        await cutShort();

        final api = syncApi(<ScriptedResponse>[loxOnly(cursor: 'models-p2')]);
        final report = await run(api);

        expect(scripted.sent.single.url.queryParameters['cursor'], isNull);
        expect(report.applied.modelsRemoved, 1);
        expect((await models.readAll(profile)).keys, <Uuid>[loxModel]);
      });

      test('once finished, the next read goes on from its position', () async {
        await cutShort();
        await run(syncApi(<ScriptedResponse>[loxOnly(cursor: 'models-p2')]));

        final api = syncApi(<ScriptedResponse>[loxOnly(cursor: 'models-p3')]);
        final report = await run(api);

        expect(scripted.sent.single.url.queryParameters['cursor'], 'models-p2');
        expect(report.applied.modelsRemoved, 0);
      });
    });

    group('a server that begins to say how models are placed', () {
      const placing = SilexgisCapabilities(
        contractVersion: 1,
        pageSizeMax: 500,
        uploadRowsMax: 500,
        features: <String>['download', 'surveyModels', 'surveyModelPlacement'],
      );

      /// Recording 31 without mappings; as an older server sends it when not
      /// [placed].
      ScriptedResponse page({
        required String cursor,
        bool placed = true,
        bool hasMore = false,
        bool empty = false,
      }) {
        final json = recorded31(cursor: cursor)
          ..['placeStations'] = const <Object?>[]
          ..['hasMore'] = hasMore;
        if (empty) json['models'] = const <Object?>[];
        if (!placed) {
          ((json['models']! as List).first as Map).remove('placement');
        }
        return ScriptedResponse.json(
          path: SilexgisContract.surveyModelsPath(setId),
          json: json,
        );
      }

      /// Runs once, and says from where each page was asked for.
      Future<List<String?>> run(
        List<ScriptedResponse> script, {
        SilexgisCapabilities of = placing,
        bool breaks = false,
      }) async {
        final going = SilexgisSurveyModelsRunner(
          api: syncApi(script),
          localState: localState,
          applier: applier,
          models: models,
          profileUuid: profile,
        ).run(setId, capabilities: of);
        breaks ? await expectLater(going, throwsException) : await going;
        return [
          for (final sent in scripted.sent) sent.url.queryParameters['cursor'],
        ];
      }

      Future<CavePlacement?> placement() async =>
          (await models.surveyedPlacements(
            loxDocument,
            fileSha256: sha256.convert(loxBytes).toString(),
          )).singleOrNull?.placement;

      final broken = ScriptedResponse.problem(
        path: SilexgisContract.surveyModelsPath(setId),
        status: 400,
        code: 'sync.invalid_request',
      );

      test('is read from the beginning once, and only once', () async {
        await run([page(cursor: 'c1', placed: false)], of: capabilities);
        expect(await run([page(cursor: 'c2', empty: true)], of: capabilities), [
          'c1',
        ]);
        expect(await placement(), isNull);

        expect(await run([page(cursor: 'c3')]), [null]);
        expect(await placement(), isNotNull);

        expect(await run([page(cursor: 'c4', empty: true)]), ['c3']);
        expect(await run([page(cursor: 'c5', empty: true)]), ['c4']);
        expect(await placement(), isNotNull);
        expect((await models.readAll(profile)), hasLength(2));
      });

      test('is read again from the beginning when that was cut short, on its '
          'first page or later', () async {
        await run([page(cursor: 'c1', placed: false)], of: capabilities);

        expect(await run([broken], breaks: true), [null]);
        expect(
          await run([
            page(cursor: 'c2', placed: false, hasMore: true),
            broken,
          ], breaks: true),
          [null, 'c2'],
        );
        expect(await localState.modelPlacementsRead(profile, setId), isFalse);
        expect(await run([page(cursor: 'c3')]), [null]);
        expect(await placement(), isNotNull);
        expect(await run([page(cursor: 'c4', empty: true)]), ['c3']);
      });

      test('needs no second read when the first ever was whole', () async {
        expect(await run([page(cursor: 'c1')]), [null]);
        expect(await run([page(cursor: 'c2', empty: true)]), ['c1']);
      });
    });

    test('without fetching, the models wait to be asked for', () async {
      final api = syncApi(<ScriptedResponse>[stream()]);
      await SilexgisSurveyModelsRunner(
        api: api,
        localState: localState,
        applier: applier,
        models: models,
        profileUuid: profile,
      ).run(setId, capabilities: capabilities);

      final waiting = await models.notHeld(caveId);
      expect(
        waiting.map((m) => m.documentId),
        unorderedEquals(<Uuid>[loxDocument, survexDocument]),
      );
      expect(await models.currentModelDocuments(caveId), <Uuid>{loxDocument});
    });
  });
}

/// Serves invented file bytes at fixed paths.
class _Files extends http.BaseClient {
  final Map<String, List<int>> _served = <String, List<int>>{};

  void serve(String path, List<int> bytes) => _served[path] = bytes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = _served[request.url.path];
    if (bytes == null) {
      return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
    }
    return http.StreamedResponse(
      Stream<List<int>>.value(bytes),
      200,
      contentLength: bytes.length,
      headers: const <String, String>{
        'content-type': 'application/octet-stream',
      },
      request: request,
    );
  }
}

/// Copies whose record of one document cannot be written — a full disk, say.
class _CopiesFailingOn extends SilexgisSurveyModelCopies {
  _CopiesFailingOn(
    this._failing, {
    required super.db,
    required super.logger,
    required super.copies,
    required super.baseDir,
    super.clock,
  });

  final Uuid _failing;

  @override
  Future<void> store({
    required Uuid documentUuid,
    required Uuid caveUuid,
    required String title,
    required String relativePath,
    required int sizeBytes,
    required String sha256,
    String? versionId,
  }) async {
    if (documentUuid == _failing) {
      throw const FileSystemException('no space left on device');
    }
    return super.store(
      documentUuid: documentUuid,
      caveUuid: caveUuid,
      title: title,
      relativePath: relativePath,
      sizeBytes: sizeBytes,
      sha256: sha256,
      versionId: versionId,
    );
  }
}

/// A phone with no signal: every request breaks before an answer.
class _OfflineClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw http.ClientException('no route to host');
}
