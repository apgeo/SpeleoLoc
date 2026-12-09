import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/definition_repository.dart';
import 'package:speleoloc/services/raster_map_picture_files.dart';
import 'package:speleoloc/services/raster_map_repository.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/app_exceptions.dart';

import '../support/sync_device.dart';

/// A raster map's picture goes with the last record that names it, and only
/// once the change that let go of it is stored: deleted maps, swapped
/// pictures and deletions arriving in a sync archive leave no scan behind,
/// while a picture another map type still shows, or a change that failed,
/// keeps it. Every file and row here is invented.
void main() {
  group('the repository', () {
    late Directory docs;
    late AppDatabase db;
    late CurrentUserService currentUser;
    late ChangeLogger logger;
    late RasterMapRepository maps;
    late Uuid cave;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('raster_pictures_');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      late ChangeLogger loggerRef;
      currentUser = CurrentUserService(
        db,
        UserRepository(db, () => loggerRef),
        ConfigurationRepository(db),
      );
      await currentUser.initialize();
      logger = loggerRef = ChangeLogger(db, currentUser);
      maps = RasterMapRepository(
        db,
        currentUser,
        logger,
        pictures: RasterMapPictureFiles(db, baseDir: () async => docs),
      );
      cave = await CaveRepository(db, currentUser, logger).addCave('Invented');
    });
    tearDown(() async {
      await db.close();
      await docs.delete(recursive: true);
    });

    File picture(String name) => File(p.join(docs.path, name));

    Future<String> storedPicture(String name) async {
      final file = picture(name);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(const <int>[1, 2, 3]);
      return name;
    }

    Future<Uuid> addMap(
      String fileName, {
      String mapType = 'plane view',
    }) async {
      final id = Uuid.v7();
      await maps.addRasterMap(
        RasterMapsCompanion.insert(
          uuid: id,
          title: 'Map $mapType',
          mapType: mapType,
          fileName: fileName,
          caveUuid: cave,
        ),
      );
      return id;
    }

    test('deleting a map removes its picture', () async {
      final name = await storedPicture('cave_$cave/raster_1.png');
      final map = await addMap(name);

      await maps.deleteRasterMap(map);

      expect(picture(name).existsSync(), isFalse);
    });

    test('a picture stays while a map of another type shows it', () async {
      final name = await storedPicture('cave_$cave/raster_1.png');
      final plan = await addMap(name);
      final section = await addMap(name, mapType: 'extended profile');

      await maps.deleteRasterMap(plan);
      expect(picture(name).existsSync(), isTrue);

      await maps.deleteRasterMap(section);
      expect(picture(name).existsSync(), isFalse);
    });

    test('a picture stays when the map could not be deleted', () async {
      final name = await storedPicture('cave_$cave/raster_1.png');
      final map = await addMap(name);
      final places = CavePlaceRepository(db, currentUser, logger);
      await places.addCavePlace(cave, 'Sump');
      final place = (await places.findCavePlaceByTitle(cave, 'Sump'))!;
      // A pinned map cannot go before its pins.
      await DefinitionRepository(
        db,
        currentUser,
        logger,
      ).saveDefinition(place.uuid, map, 1, 2);

      await expectLater(maps.deleteRasterMap(map), throwsA(isA<DbException>()));

      expect((await maps.getRasterMaps(cave)).single.uuid, map);
      expect(picture(name).existsSync(), isTrue);
    });

    test('a new picture removes the one the map showed before', () async {
      final before = await storedPicture('cave_$cave/raster_1.png');
      final after = await storedPicture('cave_$cave/raster_2.png');
      final id = await addMap(before);
      final stored = (await maps.getRasterMaps(cave)).single;

      await maps.updateRasterMap(stored.copyWith(fileName: after));

      expect(picture(before).existsSync(), isFalse);
      expect(picture(after).existsSync(), isTrue);
      expect((await maps.getRasterMaps(cave)).single.uuid, id);
    });

    test('an edit that keeps the picture keeps its file', () async {
      final name = await storedPicture('cave_$cave/raster_1.png');
      await addMap(name);
      final stored = (await maps.getRasterMaps(cave)).single;

      await maps.updateRasterMap(stored.copyWith(title: 'Renamed'));

      expect(picture(name).existsSync(), isTrue);
    });

    test('a picture a documentation file names stays', () async {
      final name = await storedPicture('cave_$cave/raster_1.png');
      final map = await addMap(name);
      await db
          .into(db.documentationFiles)
          .insert(
            DocumentationFilesCompanion.insert(
              uuid: Uuid.v7(),
              title: 'Invented scan',
              fileName: name,
              fileSize: 3,
              fileHash: const Value('invented'),
              fileType: 'image',
            ),
          );

      await maps.deleteRasterMap(map);

      expect(picture(name).existsSync(), isTrue);
    });

    test('a name outside the documents folder is never followed', () async {
      final outside = File(p.join(docs.parent.path, 'raster_outside.png'));
      await outside.writeAsBytes(const <int>[1]);
      addTearDown(() async {
        if (await outside.exists()) await outside.delete();
      });
      final map = await addMap('../raster_outside.png');

      await maps.deleteRasterMap(map);

      expect(outside.existsSync(), isTrue);
    });
  });

  group('deleting a cave', () {
    late Directory docs;
    late AppDatabase db;
    late CurrentUserService currentUser;
    late ChangeLogger logger;
    late CaveRepository caves;
    late Uuid cave;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('cave_pictures_');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      late ChangeLogger loggerRef;
      currentUser = CurrentUserService(
        db,
        UserRepository(db, () => loggerRef),
        ConfigurationRepository(db),
      );
      await currentUser.initialize();
      logger = loggerRef = ChangeLogger(db, currentUser);
      caves = CaveRepository(
        db,
        currentUser,
        logger,
        pictures: RasterMapPictureFiles(db, baseDir: () async => docs),
      );
      cave = await caves.addCave('Invented');
    });
    tearDown(() async {
      await db.close();
      await docs.delete(recursive: true);
    });

    File picture(String name) => File(p.join(docs.path, name));
    Directory caveFolder() =>
        Directory(p.join(docs.path, RasterMapPictureFiles.caveFolder(cave)));

    Future<String> addMap(String name, {String mapType = 'plane view'}) async {
      final file = picture(name);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(const <int>[1, 2, 3]);
      await RasterMapRepository(db, currentUser, logger).addRasterMap(
        RasterMapsCompanion.insert(
          uuid: Uuid.v7(),
          title: 'Map $mapType',
          mapType: mapType,
          fileName: name,
          caveUuid: cave,
        ),
      );
      return name;
    }

    test('removes its maps\' pictures and the folder they were in', () async {
      final plan = await addMap('cave_$cave/raster_1.png');
      final section = await addMap(
        'cave_$cave/raster_2.png',
        mapType: 'extended profile',
      );

      await caves.deleteCave(cave);

      expect(picture(plan).existsSync(), isFalse);
      expect(picture(section).existsSync(), isFalse);
      expect(caveFolder().existsSync(), isFalse);
    });

    test(
      'keeps a picture a documentation file names, and its folder',
      () async {
        final name = await addMap('cave_$cave/raster_1.png');
        await db
            .into(db.documentationFiles)
            .insert(
              DocumentationFilesCompanion.insert(
                uuid: Uuid.v7(),
                title: 'Invented scan',
                fileName: name,
                fileSize: 3,
                fileHash: const Value('invented'),
                fileType: 'image',
              ),
            );

        await caves.deleteCave(cave);

        expect(await db.select(db.rasterMaps).get(), isEmpty);
        expect(picture(name).existsSync(), isTrue);
        expect(caveFolder().existsSync(), isTrue);
      },
    );

    test('keeps a folder that holds a file of its own', () async {
      final name = await addMap('cave_$cave/raster_1.png');
      final other = picture('cave_$cave/notes.txt');
      await other.writeAsString('invented');

      await caves.deleteCave(cave);

      expect(picture(name).existsSync(), isFalse);
      expect(other.existsSync(), isTrue);
    });

    test('inside a transaction that rolls back keeps the pictures', () async {
      final name = await addMap('cave_$cave/raster_1.png');

      await expectLater(
        RasterMapPictureFiles.deferringRemovals(
          () => db.transaction(() async {
            await caves.deleteCave(cave);
            // Inside the caller's transaction the files wait for it.
            expect(picture(name).existsSync(), isTrue);
            throw StateError('invented failure after the delete');
          }),
        ),
        throwsA(isA<StateError>()),
      );

      expect(await caves.findById(cave), isNotNull);
      expect(picture(name).existsSync(), isTrue);
      expect(caveFolder().existsSync(), isTrue);
    });

    test('inside a transaction that commits removes them after it', () async {
      final name = await addMap('cave_$cave/raster_1.png');

      await RasterMapPictureFiles.deferringRemovals(
        () => db.transaction(() async {
          await caves.deleteCave(cave);
          expect(picture(name).existsSync(), isTrue);
        }),
      );

      expect(picture(name).existsSync(), isFalse);
      expect(caveFolder().existsSync(), isFalse);
    });
  });

  group('held-back removals', () {
    late Directory docs;
    late AppDatabase db;

    setUp(() async {
      docs = await Directory.systemTemp.createTemp('raster_pictures_');
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });
    tearDown(() async {
      await db.close();
      await docs.delete(recursive: true);
    });

    test('one that throws an Error neither masks the failure of the '
        'action nor stops the next', () async {
      final unnamed = File(p.join(docs.path, 'cave_x', 'raster_1.png'));
      await unnamed.parent.create(recursive: true);
      await unnamed.writeAsBytes(const <int>[1, 2, 3]);
      final broken = RasterMapPictureFiles(
        db,
        baseDir: () async => throw StateError('invented: database closed'),
      );
      final working = RasterMapPictureFiles(db, baseDir: () async => docs);
      final failure = Exception('invented failure of the transaction');

      await expectLater(
        RasterMapPictureFiles.deferringRemovals<void>(() async {
          await broken.removeUnnamed(['cave_x/raster_0.png']);
          await working.removeUnnamed(['cave_x/raster_1.png']);
          throw failure;
        }),
        throwsA(same(failure)),
      );

      expect(unnamed.existsSync(), isFalse);
    });

    test('one that throws an Error does not fail an action that '
        'succeeded', () async {
      final broken = RasterMapPictureFiles(
        db,
        baseDir: () async => throw StateError('invented: database closed'),
      );

      final result = await RasterMapPictureFiles.deferringRemovals(() async {
        await broken.removeUnnamed(['cave_x/raster_0.png']);
        return 7;
      });

      expect(result, 7);
    });
  });

  group('a sync archive', () {
    late Directory tmp;
    late SyncTestDevice a;
    late SyncTestDevice b;
    late Uuid cave;
    late Uuid map;
    late String name;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('raster_pictures_sync_');
      a = await SyncTestDevice.create();
      b = await SyncTestDevice.create();
      cave = await a.caves.addCave('Invented');
      name = 'cave_$cave/raster_1.png';
      map = Uuid.v7();
      await RasterMapRepository(a.db, a.currentUser, a.logger).addRasterMap(
        RasterMapsCompanion.insert(
          uuid: map,
          title: 'Plan',
          mapType: 'plane view',
          fileName: name,
          caveUuid: cave,
        ),
      );
      await a.sendTo(b, tmp, 'a0.zip');
      final copy = File(p.join(b.assetsDir.path, name));
      await copy.parent.create(recursive: true);
      await copy.writeAsBytes(const <int>[1, 2, 3]);
      await tick();
      await RasterMapRepository(
        a.db,
        a.currentUser,
        a.logger,
      ).deleteRasterMap(map);
      await tick();
    });
    tearDown(() async {
      await a.dispose();
      await b.dispose();
      await tmp.delete(recursive: true);
    });

    test('that deletes a map removes its picture on the peer', () async {
      await a.sendTo(b, tmp, 'a1.zip');

      expect(await b.uuidsOf('raster_maps'), isNot(contains(map)));
      expect(File(p.join(b.assetsDir.path, name)).existsSync(), isFalse);
    });

    test('held back for its deletions keeps the picture', () async {
      final archive = await a.export(tmp, 'a1.zip');

      await expectLater(
        b.sync.importFromZip(archive.path, holdBackDeletions: true),
        throwsA(isA<SyncImportHasDeletionsException>()),
      );

      expect(await b.uuidsOf('raster_maps'), contains(map));
      expect(File(p.join(b.assetsDir.path, name)).existsSync(), isTrue);
    });
  });
}
