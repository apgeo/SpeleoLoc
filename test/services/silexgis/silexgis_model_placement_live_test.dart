@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_placement.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry.dart';
import 'package:speleoloc/services/cave_geometry/survey_geometry_reader.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/model/sync_set.dart';
import 'package:speleoloc/services/silexgis/model/sync_survey_models.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_batch.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_mapper.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_http.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_controller.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/services/user_repository.dart';

import '../cave_geometry/lox_file.dart';
import 'live_server.dart';

/// Where survey models stand in the world, against a real installation.
///
/// Off by default, like every live test. To run it:
///
/// 1. From a SilexGIS checkout: `node deploy/speleoloc-dev.mjs up`.
/// 2. `SPELEO_LOC_SILEXGIS_LIVE=1 flutter test test/services/silexgis/silexgis_model_placement_live_test.dart`
///
/// The installation puts every station of a model it has read on the map and
/// says where. The app reads the same file itself and places it by the few
/// numbers the stream carries, so the two answers are worked out apart and
/// must agree. The seeded models are in local metres, which turns and
/// stretches nothing; so the member adds a cave of its own with an invented
/// survey on a national grid, and one whose heights count from nowhere.
void main() {
  final env = Platform.environment;
  final skip = liveSkipReason(env);
  if (skip != null) {
    // Registered as skipped rather than left out, so a run reports it.
    test('SilexGIS model placement live test', () {}, skip: skip);
    return;
  }

  final baseUri = liveBaseUri(env);
  const email = 'member@dev.local';
  const password = 'dev-member-pass-1';
  const profileUuid = 'placement-live';

  late SilexgisAuthService auth;
  late SilexgisSyncApi api;
  late SyncSet set;

  late Directory base;
  late AppDatabase db;
  late SilexgisSyncController controller;
  late SilexgisSurveyModelRepository models;

  final areaId = Uuid.v7();
  final caveId = Uuid.v7();
  final tag = caveId.toString().substring(0, 8);
  final gridName = 'grid-$tag';
  final relativeName = 'relative-$tag';

  /// The declarations are the ones a person gives in the browser.
  Future<void> attach(
    String name,
    Uint8List lox,
    Map<String, String> declared,
  ) async {
    final request =
        http.MultipartRequest(
            'POST',
            baseUri.replace(path: '/api/v1/caves/$caveId/survey-models'),
          )
          ..headers['Authorization'] = 'Bearer ${await auth.accessToken()}'
          ..fields.addAll(declared)
          ..files.add(
            http.MultipartFile.fromBytes('file', lox, filename: '$name.lox'),
          );
    final answer = await http.Response.fromStream(await request.send());
    expect(answer.statusCode, 201, reason: answer.body);
  }

  /// Every model the stream hands now, by its name.
  Future<Map<String?, SyncSurveyModel>> streamed() async {
    final found = <String?, SyncSurveyModel>{};
    String? cursor;
    var more = true;
    while (more) {
      final page = await api.surveyModels(set.id, cursor: cursor);
      for (final model in page.models) {
        found[model.name] = model;
      }
      cursor = page.nextCursor;
      more = page.hasMore;
    }
    return found;
  }

  setUpAll(() async {
    final tokens = InMemoryRefreshTokenStore();
    auth = SilexgisAuthService(
      baseUri: baseUri,
      profileUuid: profileUuid,
      store: tokens,
    );
    await auth.signIn(email: email, password: password);
    api = SilexgisSyncApi(SilexgisHttp(baseUri: baseUri, tokens: auth));

    final token = await auth.accessToken();
    final roots = await demoCaveFeatureIds(
      baseUri,
      token,
      names: const <String>{'Peștera Demo Mare'},
    );
    expect(
      roots,
      hasLength(1),
      reason:
          'the demonstration dataset is not seeded — run '
          '`node deploy/speleoloc-dev.mjs reset` then `up`',
    );
    set = await api.createSet(
      SyncSetWrite(
        name: 'placement live ${DateTime.now().millisecondsSinceEpoch}',
        cavingGroupId: await demoCavingGroupId(baseUri, token),
        uploadVisibility: SyncVisibility.cavingGroup,
        rootFeatureIds: roots,
        settings: const <String, Object?>{'pciStrategy': 'ro-default'},
      ),
    );

    const mapper = SilexgisFeatureMapper();
    final uploaded = await api.upload(
      set.id,
      SyncUploadBatch(
        batchId: Uuid.v7().toString(),
        rows: <SyncUploadRow>[
          mapper.surfaceAreaRow(
            SurfaceArea(uuid: areaId, title: 'Massif $tag'),
            baseRevision: null,
          ),
          mapper.caveRow(
            Cave(
              uuid: caveId,
              title: 'Peștera Așezată $tag',
              surfaceAreaUuid: areaId,
            ),
            baseRevision: null,
            parentSurfaceAreaId: areaId.toString(),
          ),
        ],
      ),
    );
    expect(uploaded.written, 2);
    await attach(gridName, _gridSurvey(), const {'sourceEpsg': '3844'});
    await attach(relativeName, _localSurvey(), const {
      'originLongitude': '25.6',
      'originLatitude': '45.6',
    });
    set = await api.replaceSet(
      set.id,
      set.toWrite().copyWith(
        rootFeatureIds: <String>[...roots, areaId.toString()],
      ),
    );

    // The installation reads the files one after another in the background.
    final deadline = DateTime.now().add(const Duration(minutes: 2));
    while (true) {
      final now = await streamed();
      if ([gridName, relativeName].every((n) => now[n]?.placement != null)) {
        break;
      }
      expect(
        DateTime.now().isBefore(deadline),
        isTrue,
        reason: 'the installation has not placed the new models: ${now.keys}',
      );
      await Future<void>.delayed(const Duration(seconds: 1));
    }

    base = await Directory.systemTemp.createTemp('silexgis_placement_live_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger loggerRef;
    final currentUser = CurrentUserService(
      db,
      UserRepository(db, () => loggerRef),
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    final logger = loggerRef = ChangeLogger(db, currentUser);
    final localState = SilexgisLocalStateRepository(db);
    models = SilexgisSurveyModelRepository(db);
    final profiles = SilexgisProfileRepository(
      ConfigurationRepository(db),
      tokens,
      localState,
    );
    await profiles.save(
      SilexgisProfile(
        profileUuid: profileUuid,
        displayName: 'Development server',
        baseUrl: baseUri.toString(),
        accountEmail: email,
        syncSetId: set.id,
        // No network to ask about here; the rule has its own tests.
        filesOnlyOverWifi: false,
      ),
    );
    controller = SilexgisSyncController(
      db: db,
      profiles: profiles,
      localState: localState,
      heldRows: SilexgisHeldRowRepository(db),
      people: SilexgisPeopleRepository(db),
      catalogue: SilexgisDocumentCatalogueRepository(db),
      logger: logger,
      caves: CaveRepository(db, currentUser, logger),
      places: CavePlaceRepository(db, currentUser, logger),
      tokens: tokens,
      surveyModels: models,
      documentsDir: () async => base,
    );
    await controller.syncDefault();
    expect(
      controller.progress.phase,
      SilexgisSyncPhase.completed,
      reason: controller.progress.message,
    );
  });

  tearDownAll(() async {
    await api.deleteSet(set.id);
    auth.close();
    await db.close();
    await base.delete(recursive: true);
  });

  /// Where the installation has each station of a model, by the name the 3D
  /// viewer gives it. The app never asks for this list.
  Future<Map<String, WorldPoint>> stationsOnServer(Uuid modelId) async {
    final answer = await http.get(
      baseUri.replace(
        path: '/api/v1/survey-models/$modelId/stations',
        queryParameters: {'pageSize': '200'},
      ),
      headers: {'Authorization': 'Bearer ${await auth.accessToken()}'},
    );
    expect(answer.statusCode, 200, reason: answer.body);
    final body = jsonDecode(utf8.decode(answer.bodyBytes)) as Map;
    final items = (body['items'] as List).cast<Map<String, Object?>>();
    expect(items, hasLength(body['totalItems'] as int));
    double of(Map<String, Object?> item, String name) =>
        (item[name]! as num).toDouble();
    return {
      for (final item in items)
        item['viewerName']! as String: WorldPoint(
          longitude: of(item, 'longitude'),
          latitude: of(item, 'latitude'),
          altitudeM: of(item, 'altitudeM'),
        ),
    };
  }

  /// The file of [model] on this device, and where the app puts it.
  Future<(SurveyCentreline, CavePlacement)> placed(
    SilexgisSurveyModelData model,
  ) async {
    final file = await (db.select(
      db.documentationFiles,
    )..where((t) => t.uuid.equalsValue(model.documentId))).getSingle();
    final bytes = await File('${base.path}/${file.fileName}').readAsBytes();
    final found = await models.surveyedPlacements(
      model.documentId,
      fileSha256: sha256.convert(bytes).toString(),
    );
    expect(found, hasLength(1), reason: 'placements of ${model.name}');
    expect(found.single.source, profileUuid);
    final line = readSurveyGeometry(bytes, switch (model.format) {
      'lox' => SurveyModelFormat.lox,
      _ => SurveyModelFormat.survex3d,
    }).centreline;
    return (line, found.single.placement);
  }

  Future<SilexgisSurveyModelData> modelNamed(String name) async =>
      (await models.readAll(
        profileUuid,
      )).values.singleWhere((m) => m.name == name);

  test('the installation says that it places models', () async {
    expect((await api.capabilities()).servesSurveyModelPlacement, isTrue);
  });

  test(
    'every station of every model is where the installation has it',
    () async {
      final listed = (await models.readAll(profileUuid)).values.toList();
      expect(
        listed.map((m) => m.name),
        containsAll(<String>['demo-sync-survey', gridName, relativeName]),
      );
      for (final model in listed) {
        final (line, placement) = await placed(model);
        final there = await stationsOnServer(model.modelId);
        final named = line.stations.where((s) => !s.isAnonymous).toList();
        expect(named, isNotEmpty, reason: model.name);
        expect(
          named.map((s) => s.name).toSet(),
          there.keys.toSet(),
          reason: 'stations of ${model.name}',
        );
        for (final station in named) {
          final here = placement.toWorld(station.position);
          final server = there[station.name]!;
          expect(
            groundDistanceM(here, server),
            lessThan(0.01),
            reason: '${model.name} ${station.name}: $here, not $server',
          );
          if (here.altitudeM case final altitude?) {
            expect(
              altitude,
              closeTo(server.altitudeM!, 0.01),
              reason: '${model.name} ${station.name}',
            );
          }
        }
      }
    },
  );

  test('a survey on a national grid is turned and stretched', () async {
    final (_, placement) = await placed(await modelNamed(gridName));
    // West of the middle of the grid its north points west of true north, by
    // the 1.79 degrees of longitude in between times the sine of 46 degrees.
    expect(placement.turnDegrees, closeTo(-1.29, 0.02));
    expect(placement.horizontalScale, isNot(1));
    expect(placement.horizontalScale, closeTo(1, 0.001));
    expect(placement.basis, CavePlacementBasis.surveyed);
    // The heights of such a file count from the sea.
    expect(
      placement.toWorld(_gridStation).altitudeM,
      closeTo(_gridStation.z, 0.01),
    );
  });

  test('heights that count from nowhere give no altitude', () async {
    final (line, placement) = await placed(await modelNamed(relativeName));
    expect(placement.altitudeM, isNull);
    expect(placement.toWorld(line.origin).altitudeM, isNull);
    expect(placement.longitude, closeTo(25.6, 1e-9));
    expect(placement.latitude, closeTo(45.6, 1e-9));
  });

  test('the numbers are of that file and of no other', () async {
    final model = await modelNamed(gridName);
    expect(
      await models.surveyedPlacements(
        model.documentId,
        fileSha256: sha256.convert(const [1, 2, 3]).toString(),
      ),
      isEmpty,
    );
  });
}

/// A point of the Romanian national grid (EPSG:3844) picked for being far
/// from its middle. The survey round it is invented.
const _gridStation = SurveyPoint(360000, 450000, 812.5);

Uint8List _gridSurvey() => _survey(_gridStation);

Uint8List _localSurvey() => _survey(const SurveyPoint(0, 0, 0));

/// Four stations over some four hundred metres, from [at].
Uint8List _survey(SurveyPoint at) {
  const steps = [
    (0.0, 0.0, 0.0),
    (180, 40, -12),
    (90, 260, -55),
    (-150, 310, -91),
  ];
  final file = LoxFile()
    ..chunk(1, [LoxRecord.survey(0, 'inventata', parent: 0)])
    ..chunk(2, [
      for (final (i, (east, north, up)) in steps.indexed)
        LoxRecord.station(
          i,
          '${i + 1}',
          x: at.x + east,
          y: at.y + north,
          z: at.z + up,
        ),
    ])
    ..chunk(3, [
      for (var i = 1; i < steps.length; i++) LoxRecord.shot(i - 1, i),
    ]);
  return file.bytes;
}
