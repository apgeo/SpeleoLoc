import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/service_locator.dart';

/// The documentation files of many places at once, in one query, each under
/// the place it hangs on.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late IDocumentationRepository repo;
  late Uuid caveUuid;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    caveUuid = await container.read(caveRepositoryProvider).addCave('Cave');
    repo = container.read(documentationRepositoryProvider);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<Uuid> aPlace(String title) => container
      .read(cavePlaceRepositoryProvider)
      .addCavePlaceFromCompanion(
        CavePlacesCompanion.insert(
          uuid: Uuid.v7(),
          title: title,
          caveUuid: caveUuid,
        ),
      );

  Future<Uuid> aFile(String title, {Uuid? placeUuid}) async =>
      repo.insertDocumentationFile(
        companion: DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: title,
          fileName: 'documentation_files/$title.jpg',
          fileSize: 10,
          fileType: 'photo',
        ),
        parentLink: placeUuid == null
            ? await repo.getDocumentationParentLink(caveUuid: caveUuid)
            : await repo.getDocumentationParentLink(cavePlaceUuid: placeUuid),
      );

  test('each place gets its own files and no other', () async {
    final hall = await aPlace('Hall');
    final shaft = await aPlace('Shaft');
    final bare = await aPlace('Bare');
    final a = await aFile('a', placeUuid: hall);
    final b = await aFile('b', placeUuid: hall);
    final c = await aFile('c', placeUuid: shaft);
    await aFile('on-the-cave');

    final byPlace = await repo.documentationFilesByGeofeature(
      GeofeatureType.cavePlace,
      <Uuid>[hall, shaft, bare],
    );

    expect(byPlace.keys.toSet(), <Uuid>{hall, shaft});
    expect(byPlace[hall]!.map((f) => f.uuid), <Uuid>[a, b]);
    expect(byPlace[shaft]!.map((f) => f.uuid), <Uuid>[c]);
  });

  test('matches what one place at a time reads', () async {
    final hall = await aPlace('Hall');
    await aFile('a', placeUuid: hall);
    await aFile('b', placeUuid: hall);

    final batched = await repo.documentationFilesByGeofeature(
      GeofeatureType.cavePlace,
      <Uuid>[hall],
    );
    final single = await repo.getDocumentationFiles(
      parentLink: await repo.getDocumentationParentLink(cavePlaceUuid: hall),
    );
    expect(
      batched[hall]!.map((f) => f.uuid).toSet(),
      single.map((f) => f.uuid).toSet(),
    );
  });

  test('a place that is gone reads as one with no files', () async {
    // One place at a time, a missing place is an error.
    final byPlace = await repo.documentationFilesByGeofeature(
      GeofeatureType.cavePlace,
      <Uuid>[Uuid.v7()],
    );
    expect(byPlace, isEmpty);
  });

  test('no places is no query', () async {
    expect(
      await repo.documentationFilesByGeofeature(
        GeofeatureType.cavePlace,
        const <Uuid>[],
      ),
      isEmpty,
    );
  });
}
