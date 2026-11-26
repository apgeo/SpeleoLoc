import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/silexgis/model/sync_documents.dart';
import 'package:speleoloc/services/silexgis/model/sync_download_page.dart';
import 'package:speleoloc/services/silexgis/silexgis_document_catalogue_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_download_applier.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_link_removal_follower.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';

import '../../support/sync_device.dart';

/// What the club removes on its server reaches the phones this one shares
/// archives with, and never goes back to the server from here.
///
/// Phone A syncs with the club server; phone B only swaps archives with A and
/// has not heard of the removal. Every row is invented.
void main() {
  const profile = 'profile-a';
  const setId = 'set-1';

  late SyncTestDevice a;
  late SyncTestDevice b;
  late Directory dir;
  late SilexgisLocalStateRepository localState;
  late SilexgisHeldRowRepository heldRows;
  late SilexgisDownloadApplier applier;

  final caveId = Uuid.v7();
  final areaId = Uuid.v7();
  final placeId = Uuid.v7();
  final areaPlaceId = Uuid.v7();

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    a = await SyncTestDevice.create();
    b = await SyncTestDevice.create();
    dir = await Directory.systemTemp.createTemp('server_removal_');
    localState = SilexgisLocalStateRepository(a.db);
    heldRows = SilexgisHeldRowRepository(a.db);
    applier = SilexgisDownloadApplier(
      db: a.db,
      logger: a.logger,
      localState: localState,
      heldRows: heldRows,
      caves: a.caves,
      places: a.places,
      profileUuid: profile,
    );
  });
  tearDown(() async {
    await a.dispose();
    await b.dispose();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Map<String, Object?> feature({
    required Uuid id,
    required String kind,
    String? featureTypeCode,
    required String name,
    Uuid? parent,
    List<double>? point,
    Map<String, Object?> properties = const <String, Object?>{},
  }) => <String, Object?>{
    'id': id.toString(),
    'kind': kind,
    'featureTypeCode': featureTypeCode,
    'name': name,
    'description': null,
    'properties': properties,
    'createdAt': '2026-08-01T00:00:00.000Z',
    'updatedAt': '2026-08-20T09:00:00.000Z',
    'geometry': point == null
        ? null
        : <String, Object?>{'type': 'Point', 'coordinates': point},
    'parents': parent == null
        ? const <Object?>[]
        : <Object?>[
            <String, Object?>{'parentId': parent.toString(), 'isPrimary': true},
          ],
  };

  SyncDownloadPage page({
    List<Map<String, Object?>> features = const <Map<String, Object?>>[],
    List<Uuid> removed = const <Uuid>[],
  }) => SyncDownloadPage.fromJson(<String, Object?>{
    'setRevision': 1,
    'settings': const <String, Object?>{},
    'features': features,
    'tombstones': <Map<String, Object?>>[
      for (final id in removed)
        <String, Object?>{
          'id': id.toString(),
          'deletedAt': '2026-08-30T09:00:00.000Z',
        },
    ],
    'nextCursor': 'cursor-1',
    'hasMore': false,
  });

  /// A downloads an invented cave with an area and two places, and hands it
  /// to B in an archive.
  Future<void> downloadAndShare() async {
    await applier.applyPage(
      page(
        features: <Map<String, Object?>>[
          feature(
            id: caveId,
            kind: 'cave',
            name: 'Peștera Inventată',
            properties: const <String, Object?>{
              'speleolocCaveLocalIndex': 'C7',
            },
          ),
          feature(
            id: areaId,
            kind: 'generic',
            featureTypeCode: 'cave_area',
            name: 'Galeria Nouă',
            parent: caveId,
          ),
          feature(
            id: placeId,
            kind: 'generic',
            featureTypeCode: 'cave_place',
            name: 'Sala Mare',
            parent: caveId,
            point: <double>[25.441, 45.531, 1240],
          ),
          feature(
            id: areaPlaceId,
            kind: 'generic',
            featureTypeCode: 'cave_place',
            name: 'Sifonul',
            parent: areaId,
            point: <double>[25.442, 45.532, 1210],
          ),
        ],
      ),
      setId: setId,
    );
    await a.sendTo(b, dir, 'a_first');
    expect(await b.uuidsOf('cave_places'), <Uuid>{placeId, areaPlaceId});
  }

  Future<Set<(String, Uuid)>> deletionsLogged(SyncTestDevice device) async =>
      <(String, Uuid)>{
        for (final row in await (device.db.select(
          device.db.changeLog,
        )..where((t) => t.changeType.equals(ChangeType.delete))).get())
          (row.entityTable, row.entityUuid),
      };

  SilexgisUploadBuilder builder() => SilexgisUploadBuilder(
    db: a.db,
    localState: localState,
    heldRows: heldRows,
    profileUuid: profile,
    uploadsNewRoots: true,
  );

  group('a feature the server removed', () {
    test('is logged here as a deletion, and the partner deletes it', () async {
      await downloadAndShare();

      await applier.applyPage(page(removed: <Uuid>[placeId]), setId: setId);

      expect(await deletionsLogged(a), contains(('cave_places', placeId)));
      await a.sendTo(b, dir, 'a_after');
      expect(await b.uuidsOf('cave_places'), <Uuid>{areaPlaceId});
    });

    test('is not sent to the server as a removal of this phone', () async {
      await downloadAndShare();

      await applier.applyPage(page(removed: <Uuid>[placeId]), setId: setId);

      expect(await builder().build(), isEmpty);
    });

    test('is not brought back by the archive of a partner that has not heard '
        'of it, so it is not sent to the server as new', () async {
      await downloadAndShare();
      final staleFromB = await b.export(dir, 'b_before');

      await applier.applyPage(page(removed: <Uuid>[placeId]), setId: setId);
      await a.sync.importFromZip(staleFromB.path);

      expect(await a.uuidsOf('cave_places'), <Uuid>{areaPlaceId});
      expect(await builder().build(), isEmpty);
    });

    test('a cave goes on the partner with its area and places', () async {
      await downloadAndShare();
      final staleFromB = await b.export(dir, 'b_before');

      // Children first, as the server sends a removed subtree.
      await applier.applyPage(
        page(removed: <Uuid>[areaPlaceId, placeId, areaId, caveId]),
        setId: setId,
      );

      expect(
        await deletionsLogged(a),
        containsAll(<(String, Uuid)>[
          ('caves', caveId),
          ('cave_areas', areaId),
          ('cave_places', placeId),
          ('cave_places', areaPlaceId),
        ]),
      );
      await a.sync.importFromZip(staleFromB.path);
      expect(await a.uuidsOf('caves'), isEmpty);
      expect(await builder().build(), isEmpty);
      await a.sendTo(b, dir, 'a_after');
      expect(await b.uuidsOf('caves'), isEmpty);
      expect(await b.uuidsOf('cave_areas'), isEmpty);
      expect(await b.uuidsOf('cave_places'), isEmpty);
    });

    test('an area goes on the partner, its places with it', () async {
      await downloadAndShare();

      await applier.applyPage(
        page(removed: <Uuid>[areaPlaceId, areaId]),
        setId: setId,
      );

      await a.sendTo(b, dir, 'a_after');
      expect(await b.uuidsOf('cave_areas'), isEmpty);
      expect(await b.uuidsOf('cave_places'), <Uuid>{placeId});
    });

    test('one kept here for the caver to decide is not logged', () async {
      await downloadAndShare();
      // An edit made here and never sent: the server never had it.
      await (a.db.update(
        a.db.cavePlaces,
      )..where((t) => t.uuid.equalsValue(placeId))).write(
        CavePlacesCompanion(
          title: const Value('Renamed here'),
          updatedAt: Value(DateTime.now().millisecondsSinceEpoch),
        ),
      );

      await applier.applyPage(page(removed: <Uuid>[placeId]), setId: setId);

      expect(await a.uuidsOf('cave_places'), contains(placeId));
      expect(await deletionsLogged(a), isEmpty);
      final held = await heldRows.readAll(profile);
      expect(held.single.isDeletedOnServer, isTrue);
    });

    test('the logger is armed again for the caver\'s next edit', () async {
      await downloadAndShare();
      await applier.applyPage(page(removed: <Uuid>[placeId]), setId: setId);
      expect(a.logger.isSuspended, isFalse);
    });
  });

  group('a document link the server took down', () {
    final documentId = Uuid.v7();
    late SilexgisFileCopyRepository copies;
    late SilexgisServerLinkRepository serverLinks;
    late SilexgisLinkRemovalFollower follower;

    setUp(() {
      copies = SilexgisFileCopyRepository(a.db);
      serverLinks = SilexgisServerLinkRepository(a.db);
      follower = SilexgisLinkRemovalFollower(
        db: a.db,
        logger: a.logger,
        catalogue: SilexgisDocumentCatalogueRepository(a.db),
        copies: copies,
        serverLinks: serverLinks,
        heldRows: heldRows,
        profileUuid: profile,
      );
    });

    /// A holds a photo fetched from the server, hung on the cave, and hands
    /// both to B.
    Future<Uuid> hungAndShared() async {
      await downloadAndShare();
      await a.db
          .into(a.db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: documentId,
              title: 'entrance.jpg',
              fileName: 'documentation_files/entrance.jpg',
              fileSize: 1024,
              fileType: 'photo',
              createdAt: Value(DateTime.now().millisecondsSinceEpoch),
            ),
          );
      await copies.register(
        SilexgisFileCopyEntry(
          documentUuid: documentId,
          heldAs: SilexgisHeldAs.original,
          origin: SilexgisCopyOrigin.server,
          versionId: 'version-1',
        ),
      );
      final linkUuid = Uuid.v7();
      final now = DateTime.now().millisecondsSinceEpoch;
      await a.db
          .into(a.db.documentationFilesToGeofeatures)
          .insert(
            DocumentationFilesToGeofeaturesCompanion.insert(
              uuid: linkUuid,
              geofeatureType: GeofeatureType.cave.dbValue,
              documentationFileUuid: documentId,
              geofeatureUuid: Value(caveId),
              createdAt: Value(now),
              updatedAt: Value(now),
            ),
          );
      await serverLinks.record(
        profile,
        SilexgisServerLinkEntry(
          documentUuid: documentId,
          targetKind: SyncDocumentLink.targetFeature,
          targetId: caveId,
          linkId: 'link-1',
        ),
      );
      await tick();
      await a.sendTo(b, dir, 'a_linked');
      expect(await b.uuidsOf('documentation_files_to_geofeatures'), <Uuid>{
        linkUuid,
      });
      await tick();
      return linkUuid;
    }

    Future<int> takenDown() => follower.follow(
      <String>['link-1'],
      <String, SilexgisDocumentLinkData>{
        'link-1': SilexgisDocumentLinkData(
          profileUuid: profile,
          linkId: 'link-1',
          documentId: documentId,
          targetKind: SyncDocumentLink.targetFeature,
          targetId: caveId,
          role: 'photoEntrance',
          sortOrder: 0,
          isPrimary: true,
          inDefaultSet: true,
        ),
      },
    );

    test(
      'is logged here as a deletion, and the partner takes it down',
      () async {
        final linkUuid = await hungAndShared();

        expect(await takenDown(), 1);

        expect(
          await deletionsLogged(a),
          contains(('documentation_files_to_geofeatures', linkUuid)),
        );
        await a.sendTo(b, dir, 'a_after');
        expect(await b.uuidsOf('documentation_files_to_geofeatures'), isEmpty);
        // The document itself was not removed, only its link.
        expect(await b.uuidsOf('documentation_files'), <Uuid>{documentId});
      },
    );

    test('is not brought back by the archive of a partner that has not heard '
        'of it', () async {
      await hungAndShared();
      final staleFromB = await b.export(dir, 'b_before');

      await takenDown();
      await a.sync.importFromZip(staleFromB.path);

      expect(await a.uuidsOf('documentation_files_to_geofeatures'), isEmpty);
      // Nothing is left that would read as a link to send or a removal to send.
      expect(await serverLinks.readAll(profile), isEmpty);
    });
  });
}
