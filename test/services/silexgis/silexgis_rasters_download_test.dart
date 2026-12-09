import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/raster_map_picture_files.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_capabilities.dart';
import 'package:speleoloc/services/silexgis/model/sync_documents.dart';
import 'package:speleoloc/services/silexgis/model/sync_rasters.dart';
import 'package:speleoloc/services/silexgis/model/sync_stream.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_http.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_picture_frame.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_picture_fetcher.dart';
import 'package:speleoloc/services/silexgis/silexgis_raster_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_rasters_runner.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/clock.dart';

import 'contract_fixtures.dart';
import 'scripted_client.dart';
import 'token_source.dart';

/// Raster maps down: read under the installation's identifiers, held back
/// where the caver has an edit not yet sent, pins of places this device does
/// not hold skipped, collisions kept local and reported — and each map's
/// picture fetched afterwards, named by its type, and never mistaken for the
/// caver's own.
void main() {
  const profile = 'p-1';
  const setId = 'set-1';
  const capabilities = SilexgisCapabilities(
    contractVersion: 1,
    pageSizeMax: 500,
    uploadRowsMax: 500,
    features: <String>['download', 'documents', 'rasters'],
  );
  final baseUri = Uri.parse('https://club.example.org');
  final clock = FakeClock(DateTime.utc(2026, 10, 28, 8));

  late Directory base;
  late AppDatabase db;
  late ChangeLogger logger;
  late SilexgisLocalStateRepository localState;
  late SilexgisHeldRowRepository heldRows;
  late SilexgisRasterStateRepository rasters;
  late SilexgisDocumentCatalogueRepository catalogue;
  late SilexgisFileCopyRepository copies;
  late SilexgisRasterApplier applier;

  final caveId = Uuid.v7();
  final placeId = Uuid.v7();
  final hiddenPlace = Uuid.v7();
  const revision = '2026-10-27T12:00:00Z';

  setUp(() async {
    base = await Directory.systemTemp.createTemp('silexgis_rasters_down_');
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
    rasters = SilexgisRasterStateRepository(db);
    catalogue = SilexgisDocumentCatalogueRepository(db);
    copies = SilexgisFileCopyRepository(db, clock: clock);
    applier = SilexgisRasterApplier(
      db: db,
      logger: logger,
      localState: localState,
      heldRows: heldRows,
      rasters: rasters,
      catalogue: catalogue,
      profileUuid: profile,
      pictures: RasterMapPictureFiles(db, baseDir: () async => base),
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

  /// Recording 25, its placeholders filled with identifiers this device can
  /// hold.
  SyncRastersPage recorded25({
    required Uuid map,
    required Uuid pin,
    required Uuid document,
  }) => SyncRastersPage.fromJson(
    fillPlaceholders(
          ContractExchange('25-rasters-first-page').responseBody,
          <String, String>{
            '<map>': map.toString(),
            '<cave>': caveId.toString(),
            '<place>': placeId.toString(),
            '<pin>': pin.toString(),
            '<uuid-1>': document.toString(),
            '<timestamp>': revision,
            '<cursor>': 'rasters-c1',
          },
        )!
        as Map<String, Object?>,
  );

  SyncRastersPage page(
    List<Map<String, Object?>> maps, {
    List<Map<String, Object?>> tombstones = const <Map<String, Object?>>[],
    List<Map<String, Object?>>? pinTombstones,
  }) => SyncRastersPage.fromJson(<String, Object?>{
    'setRevision': 1,
    'settings': const <String, Object?>{},
    'maps': maps,
    'tombstones': tombstones,
    // Left out unless given: a server that does not name removed pins.
    'pinTombstones': ?pinTombstones,
    'nextCursor': 'rasters-c2',
    'hasMore': false,
  });

  Map<String, Object?> mapJson(
    Uuid id, {
    String title = 'Plan',
    String mapType = 'planView',
    Uuid? document,
    String? area,
    bool? mirrored,
    int? turn,
    List<Map<String, Object?>> pins = const <Map<String, Object?>>[],
  }) => <String, Object?>{
    'id': id.toString(),
    'caveId': caveId.toString(),
    'caveAreaId': area,
    'title': title,
    'mapType': mapType,
    'sortOrder': 1,
    'documentId': (document ?? Uuid.v7()).toString(),
    'revision': revision,
    'pictureMirrored': ?mirrored,
    'pictureTurn': ?turn,
    'pins': pins,
  };

  Map<String, Object?> pinJson(
    Uuid id, {
    Uuid? place,
    int x = 10,
    int y = 20,
  }) => <String, Object?>{
    'id': id.toString(),
    'placeId': (place ?? placeId).toString(),
    'x': x,
    'y': y,
    'revision': revision,
  };

  /// [document] in the catalogue as the map's picture on the cave.
  Future<void> catalogued(
    Uuid document, {
    String mimeType = 'image/png',
    String reach = 'original',
    String? sha,
    int? size,
    String version = 'version-1',
  }) => catalogue.applyPage(
    profile,
    SyncDocumentsPage.fromJson(<String, Object?>{
      'setRevision': 1,
      'links': <Object?>[
        <String, Object?>{
          'id': 'link-$document-$version',
          'documentId': document.toString(),
          'target': <String, Object?>{
            'kind': 'feature',
            'id': caveId.toString(),
          },
          'role': 'map2d',
          'caption': 'Plan',
          'sortOrder': 0,
          'isPrimary': false,
          'inDefaultSet': false,
          'revision': revision,
          'document': <String, Object?>{
            'id': document.toString(),
            'title': 'plan',
            'description': null,
            'fileKind': 'photo',
            'mimeType': mimeType,
            'sizeBytes': size,
            'sha256': sha,
            'versionId': version,
            'reach': reach,
            'renditions': const <int>[2400, 1200],
            'capturedAt': null,
            'createdAt': revision,
            'updatedAt': revision,
          },
        },
      ],
      'tombstones': const <Object?>[],
      'nextCursor': 'd1',
      'hasMore': false,
    }),
  );

  /// The start of [bytes]' hash, as a fetched picture's name carries it.
  String bytesTag(List<int> bytes) => sha256
      .convert(bytes)
      .toString()
      .substring(0, SilexgisRasterPictureFetcher.bytesTagLength);

  Future<RasterMap?> mapRow(Uuid id) => (db.select(
    db.rasterMaps,
  )..where((t) => t.uuid.equalsValue(id))).getSingleOrNull();

  Future<List<CavePlaceToRasterMapDefinition>> pinsOf(Uuid map) => (db.select(
    db.cavePlaceToRasterMapDefinitions,
  )..where((t) => t.rasterMapUuid.equalsValue(map))).get();

  group('25-rasters-first-page', () {
    test('the map lands under the server\'s ids, with its one pin', () async {
      final map = Uuid.v7();
      final pin = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document);

      final applied = await applier.applyPage(
        recorded25(map: map, pin: pin, document: document),
      );

      expect(applied.mapsInserted, 1);
      expect(applied.pinsInserted, 1);
      final row = (await mapRow(map))!;
      expect(row.caveUuid, caveId);
      expect(row.title, 'Plan');
      expect(row.mapType, 'plane view');
      expect(row.orderIndex, 0);
      expect(row.caveAreaUuid, isNull);
      // Where the picture will be, named by its document and its type.
      expect(row.fileName, 'cave_$caveId/raster_$document.png');
      expect(row.fileHash, isNull);
      final pins = await pinsOf(map);
      expect(pins.single.uuid, pin);
      expect(pins.single.cavePlaceUuid, placeId);
      expect(pins.single.xCoordinate, 120);
      expect(pins.single.yCoordinate, 80);

      final revisions = await localState.readRevisions(profile);
      expect(revisions[map]!.revision, revision);
      expect(revisions[map]!.entityTable, 'raster_maps');
      expect(
        revisions[pin]!.entityTable,
        'cave_place_to_raster_map_definitions',
      );
      final states = await rasters.readAll(profile);
      expect(states[map]!.received, isTrue);
      expect(states[map]!.documentId, document);
      expect(states[map]!.pictureSha256, isNull);
      // The frame the pins are in, and how the renditions are drawn from it.
      expect(
        states[map]!.pictureFrame,
        const SilexgisPictureFrame(
          width: 64,
          height: 48,
          mirrored: false,
          turn: 0,
        ),
      );
      expect(states[pin]!.mapUuid, map);
      expect(states[pin]!.pictureFrame, const SilexgisPictureFrame());
      // An import, not a caver's edit: nothing to carry to other devices.
      expect(await db.select(db.changeLog).get(), isEmpty);
      // The picture's catalogue entry is no documentation file.
      expect(await db.select(db.documentationFiles).get(), isEmpty);
    });

    test('a map read again keeps what the server now says of its '
        'picture', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await applier.applyPage(
        recorded25(map: map, pin: Uuid.v7(), document: document),
      );
      await applier.applyPage(
        page(<Map<String, Object?>>[
          <String, Object?>{
            ...mapJson(map, document: document),
            'pictureWidth': 300,
            'pictureHeight': 200,
            'pictureMirrored': true,
            'pictureTurn': 90,
          },
        ]),
      );
      expect(
        (await rasters.readAll(profile))[map]!.pictureFrame,
        const SilexgisPictureFrame(
          width: 300,
          height: 200,
          mirrored: true,
          turn: 90,
        ),
      );
    });

    test('a picture the catalogue does not describe is named jpg', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await applier.applyPage(
        recorded25(map: map, pin: Uuid.v7(), document: document),
      );
      expect(
        (await mapRow(map))!.fileName,
        'cave_$caveId/raster_$document.jpg',
      );
    });
  });

  test('a kind this build cannot name is stored as other, and the server\'s '
      'spelling kept beside it', () async {
    final map = Uuid.v7();
    final document = Uuid.v7();
    await applier.applyPage(
      page(<Map<String, Object?>>[
        mapJson(map, mapType: 'isometric', document: document),
      ]),
    );
    expect((await mapRow(map))!.mapType, 'other');
    expect(
      (await localState.readRevisions(profile))[map]!.wireKind,
      'isometric',
    );

    // Named again in a kind this build knows, nothing is kept aside.
    await applier.applyPage(
      page(<Map<String, Object?>>[
        mapJson(map, mapType: 'planView', document: document),
      ]),
    );
    expect((await mapRow(map))!.mapType, 'plane view');
    expect((await localState.readRevisions(profile))[map]!.wireKind, isNull);
  });

  test('a map of a cave this device does not hold is skipped', () async {
    final applied = await applier.applyPage(
      page(<Map<String, Object?>>[
        <String, Object?>{
          ...mapJson(Uuid.v7()),
          'caveId': Uuid.v7().toString(),
        },
      ]),
    );
    expect(applied.withoutCave, 1);
    expect(await db.select(db.rasterMaps).get(), isEmpty);
  });

  test('an area this device does not hold is kept aside', () async {
    final map = Uuid.v7();
    final area = Uuid.v7().toString();
    await applier.applyPage(
      page(<Map<String, Object?>>[mapJson(map, area: area)]),
    );
    expect((await mapRow(map))!.caveAreaUuid, isNull);
    expect((await rasters.readAll(profile))[map]!.areaId.toString(), area);
  });

  test('a pin of a place this device does not hold is skipped', () async {
    final map = Uuid.v7();
    final applied = await applier.applyPage(
      page(<Map<String, Object?>>[
        mapJson(
          map,
          pins: <Map<String, Object?>>[pinJson(Uuid.v7(), place: hiddenPlace)],
        ),
      ]),
    );
    expect(applied.pinsWithoutPlace, 1);
    expect(await pinsOf(map), isEmpty);
  });

  group('held back', () {
    test('a map with an edit not yet sent stays as the caver has it', () async {
      final map = Uuid.v7();
      await applier.applyPage(page(<Map<String, Object?>>[mapJson(map)]));
      await (db.update(
        db.rasterMaps,
      )..where((t) => t.uuid.equalsValue(map))).write(
        RasterMapsCompanion(
          title: const Value('Mine'),
          updatedAt: Value(clock.nowMs() + 1000),
        ),
      );

      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, title: 'Theirs')]),
      );
      expect(applied.heldBack, 1);
      expect((await mapRow(map))!.title, 'Mine');
    });

    test('a pin waiting for a reviewer stays as the caver has it', () async {
      final map = Uuid.v7();
      final pin = Uuid.v7();
      await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(map, pins: <Map<String, Object?>>[pinJson(pin)]),
        ]),
      );
      await heldRows.recordHeld(profile, <SilexgisHeldEntry>[
        SilexgisHeldEntry(
          section: SyncUploadSection.rasterPins,
          entityUuid: pin,
          entityTable: 'cave_place_to_raster_map_definitions',
          reviewId: 'review-1',
          sentLocalUpdatedAt: (await pinsOf(map)).single.updatedAt,
        ),
      ]);
      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(map, pins: <Map<String, Object?>>[pinJson(pin, x: 99)]),
        ]),
      );
      expect(applied.heldBack, 1);
      expect((await pinsOf(map)).single.xCoordinate, 10);
    });
  });

  group('a pin missing from a server that names no removed pins', () {
    Future<(Uuid, Uuid)> mapWithPin() async {
      final map = Uuid.v7();
      final pin = Uuid.v7();
      await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(map, pins: <Map<String, Object?>>[pinJson(pin)]),
        ]),
      );
      return (map, pin);
    }

    test('is removed when it came from the installation alone', () async {
      final (map, pin) = await mapWithPin();
      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map)]),
      );
      expect(applied.pinsRemoved, 1);
      expect(await pinsOf(map), isEmpty);
      expect((await localState.readRevisions(profile))[pin], isNull);
      expect((await rasters.readAll(profile))[pin], isNull);
    });

    test('is kept once this device has sent it — it may be withheld', () async {
      final (map, pin) = await mapWithPin();
      await rasters.recordSent(profile, <SilexgisRasterState>[
        SilexgisRasterState(entityUuid: pin, mapUuid: map, isPin: true),
      ]);
      await applier.applyPage(page(<Map<String, Object?>>[mapJson(map)]));
      expect((await pinsOf(map)).single.uuid, pin);
    });

    test('is kept when it is the caver\'s own and never sent', () async {
      final (map, _) = await mapWithPin();
      final mine = Uuid.v7();
      final other = Uuid.v7();
      await db
          .into(db.cavePlaces)
          .insert(
            CavePlace(
              uuid: other,
              title: 'Chamber',
              caveUuid: caveId,
              isEntrance: 0,
              isMainEntrance: 0,
            ),
          );
      await db
          .into(db.cavePlaceToRasterMapDefinitions)
          .insert(
            CavePlaceToRasterMapDefinitionsCompanion.insert(
              uuid: mine,
              cavePlaceUuid: other,
              rasterMapUuid: map,
            ),
          );
      await applier.applyPage(page(<Map<String, Object?>>[mapJson(map)]));
      expect((await pinsOf(map)).map((p) => p.uuid), <Uuid>[mine]);
    });
  });

  group('with the pin tombstones named', () {
    Future<(Uuid, Uuid)> mapWithPin() async {
      final map = Uuid.v7();
      final pin = Uuid.v7();
      await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(map, pins: <Map<String, Object?>>[pinJson(pin)]),
        ]),
      );
      return (map, pin);
    }

    Map<String, Object?> pinTombstone(Uuid map, Uuid pin) => <String, Object?>{
      'id': pin.toString(),
      'mapId': map.toString(),
      'deletedAt': revision,
    };

    test('a tombstone removes the pin and what is kept of it', () async {
      final (map, pin) = await mapWithPin();
      final applied = await applier.applyPage(
        page(
          <Map<String, Object?>>[mapJson(map)],
          pinTombstones: <Map<String, Object?>>[pinTombstone(map, pin)],
        ),
      );
      expect(applied.pinsRemoved, 1);
      expect(await pinsOf(map), isEmpty);
      expect((await mapRow(map)), isNotNull);
      expect((await localState.readRevisions(profile))[pin], isNull);
      expect((await rasters.readAll(profile))[pin], isNull);
      expect(await db.select(db.changeLog).get(), isEmpty);
    });

    test('a tombstone removes a pin this device sent as well', () async {
      final (map, pin) = await mapWithPin();
      await rasters.recordSent(profile, <SilexgisRasterState>[
        SilexgisRasterState(entityUuid: pin, mapUuid: map, isPin: true),
      ]);
      final applied = await applier.applyPage(
        page(
          const <Map<String, Object?>>[],
          pinTombstones: <Map<String, Object?>>[pinTombstone(map, pin)],
        ),
      );
      expect(applied.pinsRemoved, 1);
      expect(await pinsOf(map), isEmpty);
    });

    test(
      'a tombstone of a pin this device never held changes nothing',
      () async {
        final (map, pin) = await mapWithPin();
        final applied = await applier.applyPage(
          page(
            <Map<String, Object?>>[
              mapJson(map, pins: <Map<String, Object?>>[pinJson(pin)]),
            ],
            pinTombstones: <Map<String, Object?>>[pinTombstone(map, Uuid.v7())],
          ),
        );
        expect(applied.pinsRemoved, 0);
        expect((await pinsOf(map)).single.uuid, pin);
      },
    );

    test('a tombstone leaves a pin with an unsent edit to the caver', () async {
      final (map, pin) = await mapWithPin();
      await (db.update(
        db.cavePlaceToRasterMapDefinitions,
      )..where((t) => t.uuid.equalsValue(pin))).write(
        CavePlaceToRasterMapDefinitionsCompanion(
          xCoordinate: const Value(77),
          updatedAt: Value(clock.nowMs() + 1000),
        ),
      );
      final applied = await applier.applyPage(
        page(
          const <Map<String, Object?>>[],
          pinTombstones: <Map<String, Object?>>[pinTombstone(map, pin)],
        ),
      );
      expect(applied.pinsRemoved, 0);
      expect(applied.heldBack, 1);
      expect((await pinsOf(map)).single.xCoordinate, 77);
    });

    test('a pin merely missing is kept, whatever its history', () async {
      final (map, pin) = await mapWithPin();
      // Received here and never sent: the interim rule would remove it.
      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map)], pinTombstones: const []),
      );
      expect(applied.pinsRemoved, 0);
      expect((await pinsOf(map)).single.uuid, pin);
      expect((await localState.readRevisions(profile))[pin], isNotNull);
    });

    test('a pin missing is kept beside a tombstone naming another', () async {
      final (map, pin) = await mapWithPin();
      final applied = await applier.applyPage(
        page(
          <Map<String, Object?>>[mapJson(map)],
          pinTombstones: <Map<String, Object?>>[pinTombstone(map, Uuid.v7())],
        ),
      );
      expect(applied.pinsRemoved, 0);
      expect((await pinsOf(map)).single.uuid, pin);
    });
  });

  group('collisions', () {
    Future<Uuid> localPlan({String title = 'Plan', String? fileName}) async {
      final local = Uuid.v7();
      await db
          .into(db.rasterMaps)
          .insert(
            RasterMapsCompanion.insert(
              uuid: local,
              title: title,
              mapType: 'plane view',
              fileName: fileName ?? 'cave_$caveId/raster_$local.jpg',
              caveUuid: caveId,
            ),
          );
      return local;
    }

    test('a map of a name a map here holds comes in under a numbered name, '
        'with its pins', () async {
      final local = await localPlan();
      final theirs = Uuid.v7();
      final pin = Uuid.v7();
      final next = Uuid.v7();
      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(theirs, pins: <Map<String, Object?>>[pinJson(pin)]),
          mapJson(next, title: 'Profile', mapType: 'extendedProfile'),
        ]),
      );
      expect(applied.collisions, isEmpty);
      expect(applied.mapsInserted, 2);
      expect(applied.pinsInserted, 1);
      expect((await mapRow(theirs))!.title, 'Plan (2)');
      expect((await pinsOf(theirs)).map((p) => p.uuid), <Uuid>[pin]);
      expect((await mapRow(next))!.mapType, 'extended profile');
      expect((await mapRow(local))!.title, 'Plan');
      expect(await db.select(db.changeLog).get(), isEmpty);
    });

    test('read again, it keeps its number; a third takes the next', () async {
      await localPlan();
      final theirs = Uuid.v7();
      final third = Uuid.v7();
      await applier.applyPage(page(<Map<String, Object?>>[mapJson(theirs)]));

      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(theirs), mapJson(third)]),
      );

      expect(applied.collisions, isEmpty);
      expect(applied.mapsUpdated, 1);
      expect((await mapRow(theirs))!.title, 'Plan (2)');
      expect((await mapRow(third))!.title, 'Plan (3)');
    });

    test('a map renamed on the server to a name a map here holds takes a '
        'number', () async {
      final theirs = Uuid.v7();
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(theirs, title: 'Old plan')]),
      );
      await localPlan();

      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(theirs)]),
      );

      expect(applied.collisions, isEmpty);
      expect((await mapRow(theirs))!.title, 'Plan (2)');
    });

    test('a map whose picture file a map here holds keeps the local one and '
        'the page goes on', () async {
      final document = Uuid.v7();
      final local = await localPlan(
        title: 'Mine',
        fileName: SilexgisRasterApplier.picturePath(caveId, document, 'jpg'),
      );
      final theirs = Uuid.v7();
      final next = Uuid.v7();
      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(theirs, document: document),
          mapJson(next, title: 'Profile', mapType: 'extendedProfile'),
        ]),
      );
      expect(applied.collisions, <Uuid>[theirs]);
      expect(applied.mapsInserted, 1);
      expect(await mapRow(theirs), isNull);
      expect((await mapRow(local))!.title, 'Mine');
    });

    test('a pin of a place another pin marks keeps the local one', () async {
      final map = Uuid.v7();
      await applier.applyPage(page(<Map<String, Object?>>[mapJson(map)]));
      final mine = Uuid.v7();
      await db
          .into(db.cavePlaceToRasterMapDefinitions)
          .insert(
            CavePlaceToRasterMapDefinitionsCompanion.insert(
              uuid: mine,
              cavePlaceUuid: placeId,
              rasterMapUuid: map,
            ),
          );
      final theirs = Uuid.v7();
      final applied = await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(map, pins: <Map<String, Object?>>[pinJson(theirs)]),
        ]),
      );
      expect(applied.collisions, <Uuid>[theirs]);
      expect((await pinsOf(map)).map((p) => p.uuid), <Uuid>[mine]);
    });
  });

  test('a tombstone takes the map and its pins', () async {
    final map = Uuid.v7();
    final pin = Uuid.v7();
    await applier.applyPage(
      page(<Map<String, Object?>>[
        mapJson(map, pins: <Map<String, Object?>>[pinJson(pin)]),
      ]),
    );
    final applied = await applier.applyPage(
      page(
        const <Map<String, Object?>>[],
        tombstones: <Map<String, Object?>>[
          <String, Object?>{'id': map.toString(), 'deletedAt': revision},
        ],
      ),
    );
    expect(applied.mapsRemoved, 1);
    expect(await mapRow(map), isNull);
    expect(await pinsOf(map), isEmpty);
    final revisions = await localState.readRevisions(profile);
    expect(revisions[map], isNull);
    expect(revisions[pin], isNull);
  });

  test('a tombstone removes the map\'s picture once the page is stored, '
      'unless another map shows it', () async {
    final map = Uuid.v7();
    final other = Uuid.v7();
    await applier.applyPage(
      page(<Map<String, Object?>>[mapJson(map), mapJson(other)]),
    );
    final ownName = (await mapRow(map))!.fileName;
    final sharedName = (await mapRow(other))!.fileName;
    // A map of another type showing the second map's picture.
    await db
        .into(db.rasterMaps)
        .insert(
          RasterMapsCompanion.insert(
            uuid: Uuid.v7(),
            title: 'Profile',
            mapType: 'extended profile',
            fileName: sharedName,
            caveUuid: caveId,
          ),
        );
    for (final name in <String>[ownName, sharedName]) {
      final file = File('${base.path}/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(const <int>[1, 2, 3]);
    }

    await applier.applyPage(
      page(
        const <Map<String, Object?>>[],
        tombstones: <Map<String, Object?>>[
          <String, Object?>{'id': map.toString(), 'deletedAt': revision},
          <String, Object?>{'id': other.toString(), 'deletedAt': revision},
        ],
      ),
    );

    expect(File('${base.path}/$ownName').existsSync(), isFalse);
    expect(File('${base.path}/$sharedName').existsSync(), isTrue);
  });

  test('a page that fails leaves the removed map\'s picture', () async {
    final map = Uuid.v7();
    await applier.applyPage(page(<Map<String, Object?>>[mapJson(map)]));
    final name = (await mapRow(map))!.fileName;
    final file = File('${base.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(const <int>[1, 2, 3]);

    await expectLater(
      applier.applyPage(
        page(
          const <Map<String, Object?>>[],
          tombstones: <Map<String, Object?>>[
            <String, Object?>{'id': map.toString(), 'deletedAt': revision},
          ],
        ),
        afterwards: () async => throw const FileSystemException('invented'),
      ),
      throwsA(isA<FileSystemException>()),
    );

    expect(await mapRow(map), isNotNull);
    expect(file.existsSync(), isTrue);
  });

  group('the picture', () {
    late _Files files;
    late ScriptedClient api;

    SilexgisRasterPictureFetcher fetcher(
      List<ScriptedResponse> script, {
      SilexgisRasterStateRepository? state,
      int maxResumes = 5,
    }) {
      files = _Files();
      api = ScriptedClient(script);
      return SilexgisRasterPictureFetcher(
        db: db,
        logger: logger,
        api: SilexgisSyncApi(
          SilexgisHttp(
            baseUri: baseUri,
            tokens: FixedTokenSource(),
            client: api,
          ),
        ),
        fetcher: SilexgisFileFetcher(
          baseUri: baseUri,
          client: files,
          maxResumes: maxResumes,
        ),
        localState: localState,
        catalogue: catalogue,
        copies: copies,
        rasters: state ?? rasters,
        baseDir: () async => base,
        pictures: RasterMapPictureFiles(db, baseDir: () async => base),
        profileUuid: profile,
      );
    }

    ScriptedResponse address(Uuid document, {Object rendition = 'original'}) =>
        ScriptedResponse.json(
          path: SilexgisContract.fileLinksPath,
          json: <String, Object?>{
            'links': <Object?>[
              <String, Object?>{
                'documentId': document.toString(),
                'rendition': rendition,
                'url': '/api/v1/files/f-$document/content?token=t1',
                'expiresAt': '2026-10-28T13:00:00Z',
                'sizeBytes': null,
                'sha256': null,
              },
            ],
            'refused': const <Object?>[],
          },
        );

    /// Invented bytes; never a real picture.
    final picture = <int>[
      0x52,
      0x49,
      0x46,
      0x46,
      1,
      2,
      3,
      4,
      ...'WEBP'.codeUnits,
      9,
      9,
    ];

    test('arrives without location, named by its type, and stands for the '
        'installation\'s', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document, mimeType: 'image/webp', reach: 'locationFree');
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, document: document)]),
      );
      final before = (await mapRow(map))!;
      final pictures = fetcher(<ScriptedResponse>[address(document)]);
      files.serve('/api/v1/files/f-$document/content', picture, 'image/webp');

      final report = await pictures.fetchPending();

      expect(report.fetched, 1);
      final row = (await mapRow(map))!;
      expect(
        row.fileName,
        'cave_$caveId/raster_$document.${bytesTag(picture)}.webp',
      );
      expect(await File('${base.path}/${row.fileName}').readAsBytes(), picture);
      expect(row.fileHash, sha256.convert(picture).toString());
      expect(row.fileSize, picture.length);
      // Still agreed with the installation: nothing to send.
      expect(row.updatedAt, before.updatedAt);
      expect(
        (await localState.readRevisions(
          profile,
        ))[map]!.agreesWith(row.updatedAt),
        isTrue,
      );
      final copy = (await copies.read(document))!;
      expect(copy.heldAs, SilexgisHeldAs.locationFree);
      expect(copy.origin, SilexgisCopyOrigin.server);
      expect(copy.versionId, 'version-1');
      final state = (await rasters.readAll(profile))[map]!;
      expect(state.pictureSha256, sha256.convert(picture).toString());
      expect(state.pictureVersion, 'version-1');
      // Never a documentation file, and nothing to carry to other devices.
      expect(await db.select(db.documentationFiles).get(), isEmpty);
      expect(await db.select(db.changeLog).get(), isEmpty);

      // Fetched once: the next run has nothing to do.
      final again = fetcher(const <ScriptedResponse>[]);
      expect((await again.fetchPending()).fetched, 0);
    });

    test(
      'with no catalogue entry, its extension comes from what arrived',
      () async {
        final map = Uuid.v7();
        final document = Uuid.v7();
        await applier.applyPage(
          page(<Map<String, Object?>>[mapJson(map, document: document)]),
        );
        final pictures = fetcher(<ScriptedResponse>[address(document)]);
        files.serve('/api/v1/files/f-$document/content', picture, 'image/png');

        await pictures.fetchPending();

        final row = (await mapRow(map))!;
        expect(
          row.fileName,
          'cave_$caveId/raster_$document.${bytesTag(picture)}.png',
        );
        // The name given before the picture said what it is is gone.
        expect(
          await File('${base.path}/cave_$caveId/raster_$document.jpg').exists(),
          isFalse,
        );
        expect(await File('${base.path}/${row.fileName}').exists(), isTrue);
      },
    );

    test(
      'one this device sent takes the catalogue\'s revision unfetched',
      () async {
        final map = Uuid.v7();
        final document = Uuid.v7();
        await applier.applyPage(
          page(<Map<String, Object?>>[mapJson(map, document: document)]),
        );
        await rasters.recordSent(profile, <SilexgisRasterState>[
          SilexgisRasterState(
            entityUuid: map,
            mapUuid: map,
            pictureSha256: 'ab12',
          ),
        ]);
        await catalogued(document, version: 'version-7');

        final report = await fetcher(const <ScriptedResponse>[]).fetchPending();

        expect(report.fetched, 0);
        expect(api.sent, isEmpty);
        expect(
          (await rasters.readAll(profile))[map]!.pictureVersion,
          'version-7',
        );
      },
    );

    test('a picture whose record is cut short leaves the map as it was, '
        'to be fetched again', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document, mimeType: 'image/webp');
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, document: document)]),
      );
      final before = (await mapRow(map))!;
      final cutShort = fetcher(<ScriptedResponse>[
        address(document),
      ], state: _CutShort(db));
      files.serve('/api/v1/files/f-$document/content', picture, 'image/webp');

      await expectLater(cutShort.fetchPending(), throwsA(isA<_Interrupted>()));

      final row = (await mapRow(map))!;
      expect(row.fileName, before.fileName);
      expect(row.fileHash, isNull);
      expect(await copies.read(document), isNull);
      expect((await rasters.readAll(profile))[map]!.pictureSha256, isNull);

      final again = fetcher(<ScriptedResponse>[address(document)]);
      files.serve('/api/v1/files/f-$document/content', picture, 'image/webp');
      expect((await again.fetchPending()).fetched, 1);
      expect((await mapRow(map))!.fileHash, sha256.convert(picture).toString());
    });

    /// Invented bytes of a later revision, as long as [picture].
    final newer = <int>[
      ...'RIFF'.codeUnits,
      7,
      7,
      7,
      7,
      ...'WEBP'.codeUnits,
      8,
      8,
    ];

    test('a newer revision is stored under a name of its own, and the '
        'earlier file goes', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document, mimeType: 'image/webp');
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, document: document)]),
      );
      final first = fetcher(<ScriptedResponse>[address(document)]);
      files.serve('/api/v1/files/f-$document/content', picture, 'image/webp');
      expect((await first.fetchPending()).fetched, 1);
      final earlier = (await mapRow(map))!.fileName;

      await catalogued(document, mimeType: 'image/webp', version: 'version-2');
      final second = fetcher(<ScriptedResponse>[address(document)]);
      files.serve('/api/v1/files/f-$document/content', newer, 'image/webp');
      expect((await second.fetchPending()).fetched, 1);

      // A picture already decoded under the earlier name is never taken for
      // this one.
      final row = (await mapRow(map))!;
      expect(row.fileName, isNot(earlier));
      expect(row.fileName, startsWith('cave_$caveId/raster_$document.'));
      expect(row.fileName, endsWith('.webp'));
      expect(await File('${base.path}/$earlier').exists(), isFalse);
      expect(await File('${base.path}/${row.fileName}').readAsBytes(), newer);
      expect(row.fileHash, sha256.convert(newer).toString());
      final state = (await rasters.readAll(profile))[map]!;
      expect(state.pictureVersion, 'version-2');
      expect(state.pictureSha256, row.fileHash);
      expect((await copies.read(document))!.versionId, 'version-2');
      expect(
        (await localState.readRevisions(
          profile,
        ))[map]!.agreesWith(row.updatedAt),
        isTrue,
      );
    });

    test('the earlier file of a newer revision stays while a documentation '
        'file names it', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document, mimeType: 'image/webp');
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, document: document)]),
      );
      final first = fetcher(<ScriptedResponse>[address(document)]);
      files.serve('/api/v1/files/f-$document/content', picture, 'image/webp');
      expect((await first.fetchPending()).fetched, 1);
      final earlier = (await mapRow(map))!.fileName;
      await db
          .into(db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: Uuid.v7(),
              title: 'Invented scan',
              fileName: earlier,
              fileSize: picture.length,
              fileHash: const Value('invented'),
              fileType: 'photo',
            ),
          );

      await catalogued(document, mimeType: 'image/webp', version: 'version-2');
      final second = fetcher(<ScriptedResponse>[address(document)]);
      files.serve('/api/v1/files/f-$document/content', newer, 'image/webp');
      expect((await second.fetchPending()).fetched, 1);

      expect((await mapRow(map))!.fileName, isNot(earlier));
      expect(await File('${base.path}/$earlier').readAsBytes(), picture);
    });

    group('cut off on the way', () {
      Future<Uuid> cutOff(Uuid map, Uuid document) async {
        await applier.applyPage(
          page(<Map<String, Object?>>[mapJson(map, document: document)]),
        );
        final pictures = fetcher(<ScriptedResponse>[
          address(document),
        ], maxResumes: 0);
        files.serve(
          '/api/v1/files/f-$document/content',
          picture,
          'image/webp',
          cutAfter: 6,
        );
        expect((await pictures.fetchPending()).notFetched, 1);
        return map;
      }

      Future<List<String>> partials() async => <String>[
        for (final entry in Directory('${base.path}/cave_$caveId').listSync())
          if (entry.path.endsWith('.part')) entry.path,
      ];

      test('is resumed while its revision stands', () async {
        final document = Uuid.v7();
        await catalogued(document, mimeType: 'image/webp');
        final map = await cutOff(Uuid.v7(), document);

        final pictures = fetcher(<ScriptedResponse>[address(document)]);
        files.serve('/api/v1/files/f-$document/content', picture, 'image/webp');
        expect((await pictures.fetchPending()).fetched, 1);

        expect(files.ranges, <String?>['bytes=6-']);
        final row = (await mapRow(map))!;
        expect(
          await File('${base.path}/${row.fileName}').readAsBytes(),
          picture,
        );
      });

      test(
        'is fetched whole once the catalogue names a newer revision',
        () async {
          final document = Uuid.v7();
          await catalogued(document, mimeType: 'image/webp');
          final map = await cutOff(Uuid.v7(), document);
          await catalogued(
            document,
            mimeType: 'image/webp',
            version: 'version-2',
          );

          final pictures = fetcher(<ScriptedResponse>[address(document)]);
          files.serve('/api/v1/files/f-$document/content', newer, 'image/webp');
          expect((await pictures.fetchPending()).fetched, 1);

          expect(files.ranges, <String?>[null]);
          final row = (await mapRow(map))!;
          expect(
            await File('${base.path}/${row.fileName}').readAsBytes(),
            newer,
          );
          expect(row.fileHash, sha256.convert(newer).toString());
          expect(await partials(), isEmpty);
        },
      );

      test('is fetched whole when no revision is known to resume', () async {
        final document = Uuid.v7();
        final map = await cutOff(Uuid.v7(), document);

        final pictures = fetcher(<ScriptedResponse>[address(document)]);
        files.serve('/api/v1/files/f-$document/content', newer, 'image/webp');
        expect((await pictures.fetchPending()).fetched, 1);

        expect(files.ranges, <String?>[null]);
        final row = (await mapRow(map))!;
        expect(await File('${base.path}/${row.fileName}').readAsBytes(), newer);
        expect(await partials(), isEmpty);
      });
    });

    test('a server error on one picture is that picture\'s alone', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document);
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, document: document)]),
      );
      final pictures = fetcher(<ScriptedResponse>[
        ScriptedResponse.problem(
          path: SilexgisContract.fileLinksPath,
          status: 503,
          title: 'Unavailable',
        ),
      ]);

      final report = await pictures.fetchPending();

      expect(report.notFetched, 1);
      expect(await mapRow(map), isNotNull);
    });

    test('a refused picture is counted and asked for again next run', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document);
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, document: document)]),
      );
      final pictures = fetcher(<ScriptedResponse>[
        ScriptedResponse.json(
          path: SilexgisContract.fileLinksPath,
          json: <String, Object?>{
            'links': const <Object?>[],
            'refused': <Object?>[
              <String, Object?>{
                'documentId': document.toString(),
                'rendition': 'original',
                'code': 'sync.document_unavailable',
              },
            ],
          },
        ),
      ]);

      final report = await pictures.fetchPending();

      expect(report.notFetched, 1);
      expect((await rasters.readAll(profile))[map]!.pictureSha256, isNull);
    });
  });

  group('a picture turned in the browser', () {
    final first = <int>[
      ...'RIFF'.codeUnits,
      1,
      2,
      3,
      4,
      ...'WEBP'.codeUnits,
      1,
    ];
    final turned = <int>[
      ...'RIFF'.codeUnits,
      5,
      6,
      7,
      8,
      ...'WEBP'.codeUnits,
      2,
    ];

    late _Files files;
    late ScriptedClient api;

    SilexgisRasterPictureFetcher fetcher(List<ScriptedResponse> script) {
      files = _Files();
      api = ScriptedClient(script);
      return SilexgisRasterPictureFetcher(
        db: db,
        logger: logger,
        api: SilexgisSyncApi(
          SilexgisHttp(
            baseUri: baseUri,
            tokens: FixedTokenSource(),
            client: api,
          ),
        ),
        fetcher: SilexgisFileFetcher(baseUri: baseUri, client: files),
        localState: localState,
        catalogue: catalogue,
        copies: copies,
        rasters: rasters,
        baseDir: () async => base,
        pictures: RasterMapPictureFiles(db, baseDir: () async => base),
        profileUuid: profile,
      );
    }

    ScriptedResponse address(Uuid document, Object rendition) =>
        ScriptedResponse.json(
          path: SilexgisContract.fileLinksPath,
          json: <String, Object?>{
            'links': <Object?>[
              <String, Object?>{
                'documentId': document.toString(),
                'rendition': rendition,
                'url': '/api/v1/files/f-$document/content?token=t1',
                'expiresAt': '2026-10-28T13:00:00Z',
                'sizeBytes': null,
                'sha256': null,
              },
            ],
            'refused': const <Object?>[],
          },
        );

    /// A map whose picture was fetched while it came with [turn], held as
    /// what [reach] hands over.
    Future<(Uuid, Uuid)> heldUnder(
      int? turn, {
      String reach = 'renditions',
    }) async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document, mimeType: 'image/webp', reach: reach);
      await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(
            map,
            document: document,
            mirrored: turn == null ? null : false,
            turn: turn,
          ),
        ]),
      );
      final pictures = fetcher(<ScriptedResponse>[
        address(document, reach == 'renditions' ? 2400 : 'original'),
      ]);
      files.serve('/api/v1/files/f-$document/content', first, 'image/webp');
      expect((await pictures.fetchPending()).fetched, 1);
      return (map, document);
    }

    /// The server now states [turn] for the map, its document unchanged.
    Future<void> turnedTo(Uuid map, Uuid document, int turn) =>
        applier.applyPage(
          page(<Map<String, Object?>>[
            mapJson(map, document: document, mirrored: false, turn: turn),
          ]),
        );

    Future<int> fetchAgain(Uuid map, Uuid document) async {
      final pictures = fetcher(<ScriptedResponse>[address(document, 2400)]);
      files.serve('/api/v1/files/f-$document/content', turned, 'image/webp');
      return (await pictures.fetchPending()).fetched;
    }

    Future<List<int>> held(Uuid map) async =>
        File('${base.path}/${(await mapRow(map))!.fileName}').readAsBytes();

    test('records the flip and turn the picture was fetched under', () async {
      final (map, _) = await heldUnder(90);

      final state = (await rasters.readAll(profile))[map]!;
      expect(state.fetchedMirrored, isFalse);
      expect(state.fetchedTurn, 90);
    });

    test('a rendition is fetched again under the new turn', () async {
      final (map, document) = await heldUnder(0);
      await turnedTo(map, document, 90);

      final before = (await mapRow(map))!.fileName;
      expect(await fetchAgain(map, document), 1);

      expect(await held(map), turned);
      final row = (await mapRow(map))!;
      expect(row.fileName, isNot(before));
      expect(await File('${base.path}/$before').exists(), isFalse);
      expect(row.fileHash, sha256.convert(turned).toString());
      final state = (await rasters.readAll(profile))[map]!;
      expect(state.pictureSha256, row.fileHash);
      expect(state.fetchedTurn, 90);
      expect((await copies.read(document))!.heldAs, SilexgisHeldAs.rendition);
      // Drawn that way now: the next run has nothing to do.
      expect(await fetchAgain(map, document), 0);
    });

    test('a rendition under the same turn is left alone', () async {
      final (map, document) = await heldUnder(90);
      await turnedTo(map, document, 90);

      expect(await fetchAgain(map, document), 0);
      expect(api.sent, isEmpty);
      expect(await held(map), first);
    });

    test(
      'a picture fetched before the server stated turns is left alone',
      () async {
        final (map, document) = await heldUnder(null);
        await turnedTo(map, document, 90);

        expect(await fetchAgain(map, document), 0);
        expect(await held(map), first);
      },
    );

    test('a turn the server stops stating is no reason to fetch', () async {
      final (map, document) = await heldUnder(90);
      await applier.applyPage(
        page(<Map<String, Object?>>[mapJson(map, document: document)]),
      );

      expect(await fetchAgain(map, document), 0);
    });

    test('the file itself is not drawn from the turn', () async {
      final (map, document) = await heldUnder(0, reach: 'original');
      await turnedTo(map, document, 90);

      expect(await fetchAgain(map, document), 0);
      expect(await held(map), first);
    });

    test('a copy without location data is not drawn from the turn', () async {
      final (map, document) = await heldUnder(0, reach: 'locationFree');
      await turnedTo(map, document, 90);

      expect(await fetchAgain(map, document), 0);
    });

    test('a picture the caver changed is not replaced', () async {
      final (map, document) = await heldUnder(0);
      await turnedTo(map, document, 90);
      await (db.update(db.rasterMaps)..where((t) => t.uuid.equalsValue(map)))
          .write(const RasterMapsCompanion(fileHash: Value('ab12')));

      expect(await fetchAgain(map, document), 0);
      expect(await held(map), first);
    });

    test('a picture this device sent is not replaced', () async {
      final map = Uuid.v7();
      final document = Uuid.v7();
      await catalogued(document, reach: 'renditions');
      await applier.applyPage(
        page(<Map<String, Object?>>[
          mapJson(map, document: document, mirrored: false, turn: 0),
        ]),
      );
      await rasters.recordSent(profile, <SilexgisRasterState>[
        SilexgisRasterState(
          entityUuid: map,
          mapUuid: map,
          pictureSha256: 'ab12',
        ),
      ]);
      await turnedTo(map, document, 90);

      expect(await fetchAgain(map, document), 0);
    });
  });

  test('the stream reads on its own cursor, then fetches pictures', () async {
    final map = Uuid.v7();
    final document = Uuid.v7();
    final api = ScriptedClient(<ScriptedResponse>[
      ScriptedResponse.json(
        path: SilexgisContract.rastersPath(setId),
        json: <String, Object?>{
          'setRevision': 3,
          'settings': const <String, Object?>{},
          'maps': <Object?>[mapJson(map, document: document)],
          'tombstones': const <Object?>[],
          'nextCursor': 'rasters-c3',
          'hasMore': false,
        },
      ),
    ]);
    final syncApi = SilexgisSyncApi(
      SilexgisHttp(baseUri: baseUri, tokens: FixedTokenSource(), client: api),
    );
    final report = await SilexgisRastersRunner(
      api: syncApi,
      localState: localState,
      applier: applier,
      profileUuid: profile,
    ).run(setId, capabilities: capabilities);

    expect(report.pages, 1);
    expect(report.applied.mapsInserted, 1);
    expect(
      (await localState.readStreamCursor(
        profile,
        setId,
        SyncStream.rasters,
      )).cursor,
      'rasters-c3',
    );
    // The features' own position is untouched.
    expect((await localState.readSetState(profile, setId)).cursor, isNull);
  });
}

/// Serves invented file bytes at fixed paths, from where a `Range` asks.
class _Files extends http.BaseClient {
  final Map<String, (List<int>, String, int?)> _served =
      <String, (List<int>, String, int?)>{};

  /// The `Range` each request asked for, null for none.
  final List<String?> ranges = <String?>[];

  /// [cutAfter] drops the connection after that many bytes of each answer.
  void serve(
    String path,
    List<int> bytes,
    String contentType, {
    int? cutAfter,
  }) => _served[path] = (bytes, contentType, cutAfter);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final range = request.headers['Range'];
    ranges.add(range);
    final served = _served[request.url.path];
    if (served == null) {
      return http.StreamedResponse(const Stream<List<int>>.empty(), 404);
    }
    final (bytes, type, cutAfter) = served;
    final from = RegExp(r'^bytes=(\d+)-$').firstMatch(range ?? '')?.group(1);
    final start = from == null ? 0 : int.parse(from);
    final body = bytes.sublist(start);
    return http.StreamedResponse(
      cutAfter == null ? Stream<List<int>>.value(body) : _cut(body, cutAfter),
      start == 0 ? 200 : 206,
      contentLength: body.length,
      headers: <String, String>{
        'content-type': type,
        if (start > 0)
          'content-range':
              'bytes $start-${bytes.length - 1}/'
              '${bytes.length}',
      },
      request: request,
    );
  }

  static Stream<List<int>> _cut(List<int> body, int after) async* {
    yield body.sublist(0, after);
    throw const SocketException('the connection dropped');
  }
}

/// Stands for the app dying after the picture's file and map were written and
/// before what it stands for was recorded.
class _CutShort extends SilexgisRasterStateRepository {
  _CutShort(super.db);

  @override
  Future<void> recordPicture(
    String profileUuid,
    Uuid mapUuid, {
    required String sha256,
    String? version,
    SilexgisPictureFrame? fetchedUnder,
  }) => Future<void>.error(const _Interrupted());
}

class _Interrupted implements Exception {
  const _Interrupted();
}
