import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_cache.dart';
import 'package:speleoloc/services/cave_geometry/cave_geometry_sweeper.dart';
import 'package:speleoloc/services/cave_model/survey_model_format.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_survey_model_copies.dart';

import '../../support/sync_device.dart';

/// Cached geometry goes when its survey file belongs to no document, by
/// whichever way the document went, and stays as long as one is left. The
/// surveys are those of test_data/cave_models, every row is invented.
void main() {
  late SyncTestDevice phone;
  late Directory folder;
  late CaveGeometryCache cache;

  setUp(() async {
    phone = await SyncTestDevice.create();
    folder = await Directory.systemTemp.createTemp('cave_geometry_');
    cache = CaveGeometryCache(directory: () async => folder);
  });
  tearDown(() async {
    await phone.dispose();
    if (await folder.exists()) await folder.delete(recursive: true);
  });

  CaveGeometrySweeper sweeperOf(SyncTestDevice device) => CaveGeometrySweeper(
    db: device.db,
    directory: () async => folder,
    documentsDirectory: () async => device.assetsDir,
  );
  Future<void> sweep() => sweeperOf(phone).sweep();

  const kept = 'test_cave.lox';
  const other = 'test_surface.lox';
  SurveyModelFormat formatOf(String name) =>
      SurveyModelFormat.fromFileName(name)!;

  /// Puts a fixture among the phone's document files and draws it.
  Future<CaveGeometry> cached(String fixture) async {
    final file = File('${phone.assetsDir.path}/$fixture');
    await File('test_data/cave_models/$fixture').copy(file.path);
    return cache.open(file, formatOf(fixture));
  }

  Future<Uuid> document(
    String fixture,
    String? hash, {
    SyncTestDevice? on,
    String? fileName,
  }) => (on ?? phone).documents.insertDocumentationFile(
    companion: DocumentationFilesCompanion.insert(
      uuid: Uuid.v7(),
      title: 'Invented model',
      fileName: fileName ?? fixture,
      fileSize: 1,
      fileType: 'survey_model',
    ).copyWith(fileHash: Value(hash)),
  );

  bool holds(CaveGeometry cave) =>
      File('${folder.path}/${cave.sha256Hex}.line').existsSync() ||
      cave.wallsGlb!.existsSync();

  /// One document that stays, beside the one [remove] takes away.
  Future<void> goesBy(Future<void> Function(String hash) remove) async {
    final staying = await cached(kept);
    await document(kept, staying.sha256Hex);
    final going = await cached(other);
    await remove(going.sha256Hex);
    await sweep();
    expect(holds(going), isFalse);
    expect(holds(staying), isTrue);
    expect(folder.listSync(), hasLength(2));
  }

  group('the entry goes with', () {
    test(
      'a document deleted here',
      () => goesBy((hash) async {
        final uuid = await document(other, hash);
        await sweep();
        expect(folder.listSync(), hasLength(4), reason: 'while it is there');
        await phone.documents.deleteDocumentationFile(uuid);
      }),
    );

    test(
      'a document only marked as deleted',
      () => goesBy((hash) async {
        final uuid = await document(other, hash);
        await phone.documents.updateDocumentationFile(
          uuid: uuid,
          companion: const DocumentationFilesCompanion(deletedAt: Value(1)),
        );
      }),
    );

    test(
      'a model the server withdrew',
      () => goesBy((hash) async {
        final cave = await phone.caves.addCave('Invented cave');
        final copies = SilexgisSurveyModelCopies(
          db: phone.db,
          logger: phone.logger,
          copies: SilexgisFileCopyRepository(phone.db),
          baseDir: () async => phone.assetsDir,
        );
        final uuid = Uuid.v7();
        await copies.store(
          documentUuid: uuid,
          caveUuid: cave,
          title: other,
          relativePath: other,
          sizeBytes: 1,
          sha256: hash,
        );
        await sweep();
        expect(folder.listSync(), hasLength(4), reason: 'while it is there');
        await copies.remove(uuid);
      }),
    );

    test(
      'a document a peer deleted',
      () => goesBy((hash) async {
        final peer = await SyncTestDevice.create();
        addTearDown(peer.dispose);
        final uuid = await document(other, hash);
        await phone.sendTo(peer, peer.assetsDir, 'to_peer');
        await tick();
        await peer.documents.deleteDocumentationFile(uuid);
        await peer.sendTo(phone, peer.assetsDir, 'back');
        expect(await phone.documents.findById(uuid), isNull);
      }),
    );

    test(
      'a file another one took the place of',
      () => goesBy((hash) async {
        final uuid = await document(other, hash);
        await phone.documents.updateDocumentationFile(
          uuid: uuid,
          companion: const DocumentationFilesCompanion(
            fileHash: Value('another'),
          ),
        );
        await File(
          '${phone.assetsDir.path}/$other',
        ).writeAsString('another file');
      }),
    );
  });

  test('a replaced database keeps only what it has itself', () async {
    final mine = await cached(kept);
    final theirs = await cached(other);
    await document(kept, mine.sha256Hex);
    final replaced = await SyncTestDevice.create();
    addTearDown(replaced.dispose);
    await document(other, theirs.sha256Hex, on: replaced);

    await sweeperOf(replaced).sweep();

    expect(holds(mine), isFalse);
    expect(holds(theirs), isTrue);
  });

  group('the entry stays', () {
    test('for a document whose row lacks the hash, or has it wrong', () async {
      for (final hash in [null, 'of an earlier content']) {
        final cave = await cached(other);
        final uuid = await document(other, hash);
        await sweep();
        expect(holds(cave), isTrue, reason: '$hash');
        await phone.documents.deleteDocumentationFile(uuid);
      }
    });

    test('for a hash written in capitals', () async {
      final cave = await cached(other);
      await document(other, cave.sha256Hex.toUpperCase(), fileName: 'gone.lox');
      await sweep();
      expect(holds(cave), isTrue);
    });

    test('for the second document of the same file', () async {
      final cave = await cached(other);
      final first = await document(other, cave.sha256Hex);
      await document(other, cave.sha256Hex, fileName: 'copy.lox');
      await phone.documents.deleteDocumentationFile(first);
      await sweep();
      expect(holds(cave), isTrue);
    });

    test('while the documents cannot be read', () async {
      final cave = await cached(other);
      await phone.db.close();
      await sweep();
      expect(holds(cave), isTrue);
    });
  });

  test('half-written files go by the same rule, others are left', () async {
    final cave = await cached(kept);
    await document(kept, cave.sha256Hex);
    final half = File('${folder.path}/${'0' * 64}.glb.part');
    final foreign = File('${folder.path}/notes.txt');
    for (final file in [half, foreign]) {
      await file.writeAsString('invented');
    }
    await sweep();
    expect(half.existsSync(), isFalse);
    expect(foreign.existsSync(), isTrue);
  });

  test('no cache folder is nothing to do', () async {
    await folder.delete(recursive: true);
    await sweep();
    expect(folder.existsSync(), isFalse);
  });
}
