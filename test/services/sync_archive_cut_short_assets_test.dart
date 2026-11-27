import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_repository.dart';

/// A sync import keeps a file it already has by name, so one an earlier
/// build cut short — killed mid-write — would stay cut short for good. A
/// local file shorter than the archive's copy is written again when a
/// record names the archive's size, and none names the local one; any other
/// local file is kept. Every file and row here is invented.
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('speleoloc_sync_cut_short_');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<({AppDatabase db, SyncArchiveService sync, Directory docs})> device(
    String name,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    late ChangeLogger logger;
    final currentUser = CurrentUserService(
      db,
      UserRepository(db, () => logger),
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    logger = ChangeLogger(db, currentUser);
    final docs = await Directory(
      p.join(root.path, name, 'docs'),
    ).create(recursive: true);
    return (
      db: db,
      sync: SyncArchiveService(
        db,
        logger,
        assetsBaseDirResolver: () async => docs,
      ),
      docs: docs,
    );
  }

  Future<void> record(AppDatabase db, String relPath, int size) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: Uuid.v7(),
            title: p.basename(relPath),
            fileName: relPath,
            fileSize: size,
            fileType: p.extension(relPath).substring(1),
            createdAt: Value(now),
            updatedAt: Value(now),
          ),
        );
  }

  const relPath = 'documentation_files/invented_photo.jpg';
  final whole = List<int>.generate(4096, (i) => (i * 7) % 256);

  /// An archive from another device carrying [whole] at [relPath], and the
  /// importing device's own copy of the file, holding [local].
  Future<({String zip, File local, AppDatabase db, SyncArchiveService sync})>
  setUpPair(List<int> local) async {
    final a = await device('a');
    final f = File(p.join(a.docs.path, relPath));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(whole);
    await record(a.db, relPath, whole.length);
    final zip = await a.sync.exportToZip(root.path, filenameHint: 'a.zip');

    final b = await device('b');
    final mine = File(p.join(b.docs.path, relPath));
    await mine.parent.create(recursive: true);
    await mine.writeAsBytes(local);
    return (zip: zip.path, local: mine, db: b.db, sync: b.sync);
  }

  test(
    'a local file shorter than the archive\'s copy is written again',
    () async {
      final pair = await setUpPair(whole.sublist(0, 1000));

      final report = await pair.sync.importFromZip(pair.zip);

      expect(await pair.local.readAsBytes(), whole);
      expect(report.filesCopied, 1);
      expect(report.filesSkipped, 0);
      expect(await File('${pair.local.path}.part').exists(), isFalse);
    },
  );

  test('a shorter local file a record vouches for is kept', () async {
    final short = whole.sublist(0, 1000);
    final pair = await setUpPair(short);
    await record(pair.db, relPath, short.length);

    final report = await pair.sync.importFromZip(pair.zip);

    expect(await pair.local.readAsBytes(), short);
    expect(report.filesCopied, 0);
    expect(report.filesSkipped, 1);
  });

  test('a shorter local file no record names is kept', () async {
    // A hand-made archive can carry any file under any name; without a
    // record naming the archive's size, the shorter local file may be the
    // newer one.
    const unrecorded = 'beacon_photos/invented_beacon.jpg';
    final pair = await setUpPair(whole);
    final zip = ZipDecoder().decodeBytes(await File(pair.zip).readAsBytes())
      ..addFile(ArchiveFile('assets/$unrecorded', whole.length, whole));
    await File(pair.zip).writeAsBytes(ZipEncoder().encode(zip)!);
    final short = whole.sublist(0, 1000);
    final mine = File(
      p.join(p.dirname(p.dirname(pair.local.path)), unrecorded),
    );
    await mine.parent.create(recursive: true);
    await mine.writeAsBytes(short);

    final report = await pair.sync.importFromZip(pair.zip);

    expect(await mine.readAsBytes(), short);
    expect(report.filesCopied, 0);
    expect(report.filesSkipped, 2);
  });

  test('a local file longer than the archive\'s copy is kept', () async {
    final longer = [...whole, 1, 2, 3];
    final pair = await setUpPair(longer);

    final report = await pair.sync.importFromZip(pair.zip);

    expect(await pair.local.readAsBytes(), longer);
    expect(report.filesCopied, 0);
    expect(report.filesSkipped, 1);
  });
}
