import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/legacy_timestamps.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

/// Every row here is invented.
void main() {
  const seconds = 1600000000; // 2020-09-13, as older data stored it
  const millis = 1600000000000;

  late Directory tempDir;
  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('legacy_ts_test_');
  });
  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// A database an app from before the conversion was recorded wrote: it
  /// never set the record.
  Future<void> asOlderApp(AppDatabase db) => db.customStatement(
    'DELETE FROM configurations WHERE title = ?',
    [ConfigKey.legacyTimestampsNormalized],
  );

  Future<String?> recorded(AppDatabase db) => ConfigurationRepository(
    db,
  ).readString(ConfigKey.legacyTimestampsNormalized);

  /// Rows written on [db]'s connection since it opened, the open included.
  Future<int> rowsWrittenSinceOpen(AppDatabase db) async =>
      (await db.customSelect('SELECT total_changes() AS n').getSingle())
          .read<int>('n');

  test('timestampToMillis converts only values that must be seconds', () {
    expect(timestampToMillis(seconds), millis);
    expect(timestampToMillis(millis), millis);
    expect(timestampToMillis(0), 0);
    expect(timestampToMillis(null), isNull);
  });

  test('the record is a device-only key', () {
    expect(
      ConfigKey.synced,
      isNot(contains(ConfigKey.legacyTimestampsNormalized)),
    );
  });

  test('opening a database converts seconds and leaves the rest', () async {
    final file = File(p.join(tempDir.path, 'db.sqlite'));
    var db = AppDatabase.forTesting(NativeDatabase(file));
    final secondsCave = Uuid.v7();
    final millisCave = Uuid.v7();
    await db
        .into(db.caves)
        .insert(
          CavesCompanion.insert(
            uuid: secondsCave,
            title: 'Old',
            createdAt: const Value(seconds),
          ),
        );
    await db
        .into(db.caves)
        .insert(
          CavesCompanion.insert(
            uuid: millisCave,
            title: 'New',
            createdAt: const Value(millis),
            updatedAt: const Value(millis + 5),
          ),
        );
    await asOlderApp(db);
    await db.close();

    db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    final byUuid = {for (final c in await db.select(db.caves).get()) c.uuid: c};

    expect(byUuid[secondsCave]!.createdAt, millis);
    expect(byUuid[secondsCave]!.updatedAt, isNull);
    expect(byUuid[millisCave]!.createdAt, millis);
    expect(byUuid[millisCave]!.updatedAt, millis + 5);

    // Idempotent: a second pass changes nothing.
    await normalizeLegacyTimestamps(db);
    final again = await db.select(db.caves).get();
    expect(again.map((c) => c.createdAt), everyElement(millis));
  });

  test('the conversion runs on the first open only, and records it', () async {
    final file = File(p.join(tempDir.path, 'db.sqlite'));
    var db = AppDatabase.forTesting(NativeDatabase(file));
    final cave = Uuid.v7();
    await db
        .into(db.caves)
        .insert(
          CavesCompanion.insert(
            uuid: cave,
            title: 'Old',
            createdAt: const Value(seconds),
          ),
        );
    await asOlderApp(db);
    await db.close();

    db = AppDatabase.forTesting(NativeDatabase(file));
    // The converted cave and the record.
    expect(await rowsWrittenSinceOpen(db), 2);
    expect((await db.select(db.caves).getSingle()).createdAt, millis);
    expect(await recorded(db), isNotNull);
    await db.close();

    db = AppDatabase.forTesting(NativeDatabase(file));
    expect(await rowsWrittenSinceOpen(db), 0);
    expect((await db.select(db.caves).getSingle()).createdAt, millis);
    await db.close();

    // Not even scanned: a value in seconds put behind the record's back
    // stays as it is.
    final raw = sqlite3.open(file.path);
    try {
      raw.execute('UPDATE caves SET created_at = ?', [seconds]);
    } finally {
      raw.close();
    }
    db = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(db.close);
    expect(await rowsWrittenSinceOpen(db), 0);
    expect((await db.select(db.caves).getSingle()).createdAt, seconds);
  });

  test(
    'a trip dated in the early 1970s keeps its dates across a reopen',
    () async {
      // A caver may document an old expedition. Its dates are the caver's, not
      // the app's: a value small enough to look like seconds is a real date.
      final started = DateTime.utc(1971, 3, 15, 9).millisecondsSinceEpoch;
      final ended = DateTime.utc(1971, 3, 15, 17).millisecondsSinceEpoch;
      final scanned = DateTime.utc(1971, 3, 15, 11).millisecondsSinceEpoch;
      expect(started, lessThan(100000000000));
      final file = File(p.join(tempDir.path, 'db.sqlite'));
      var db = AppDatabase.forTesting(NativeDatabase(file));
      final cave = Uuid.v7();
      final trip = Uuid.v7();
      await db
          .into(db.caves)
          .insert(CavesCompanion.insert(uuid: cave, title: 'Invented Cave'));
      await db
          .into(db.caveTrips)
          .insert(
            CaveTripsCompanion.insert(
              uuid: trip,
              caveUuid: cave,
              title: '1971 expedition',
              tripStartedAt: started,
              tripEndedAt: Value(ended),
            ),
          );
      await db
          .into(db.caveTripPoints)
          .insert(
            CaveTripPointsCompanion.insert(
              uuid: Uuid.v7(),
              caveTripUuid: trip,
              scannedAt: scanned,
            ),
          );
      await asOlderApp(db);
      await db.close();

      db = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(db.close);
      final row = await db.select(db.caveTrips).getSingle();
      expect(row.tripStartedAt, started);
      expect(row.tripEndedAt, ended);
      expect(
        (await db.select(db.caveTripPoints).getSingle()).scannedAt,
        scanned,
      );
    },
  );

  group('sync', () {
    Future<(AppDatabase, CaveRepository, SyncArchiveService)> device() async {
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
      return (
        db,
        CaveRepository(db, currentUser, logger),
        SyncArchiveService(
          db,
          logger,
          assetsBaseDirResolver: () async => tempDir,
        ),
      );
    }

    /// An archive from a peer holding one cave, written by an app that still
    /// stores seconds when [inSeconds].
    Future<(File, Uuid)> peerArchive(
      String name, {
      required bool inSeconds,
    }) async {
      final (peerDb, peerCaves, peerSync) = await device();
      final cave = await peerCaves.addCave('From $name');
      if (inSeconds) {
        await peerDb.customStatement(
          'UPDATE caves SET created_at = ?, updated_at = NULL WHERE uuid = ?',
          [seconds, cave.bytes],
        );
      }
      final zip = await peerSync.exportToZip(
        tempDir.path,
        filenameHint: '$name.zip',
      );
      return (zip, cave);
    }

    /// A row in seconds already in this database, which only the
    /// whole-database pass reaches: whether it is converted shows whether
    /// the pass ran.
    Future<Uuid> plantSecondsRow(AppDatabase db) async {
      final uuid = Uuid.v7();
      await db
          .into(db.caves)
          .insert(
            CavesCompanion.insert(
              uuid: uuid,
              title: 'Planted',
              createdAt: const Value(seconds),
            ),
          );
      return uuid;
    }

    Future<int?> createdAtOf(AppDatabase db, Uuid uuid) async =>
        (await (db.select(
          db.caves,
        )..where((c) => c.uuid.equalsValue(uuid))).getSingle()).createdAt;

    test('a synced row in seconds is stored in milliseconds', () async {
      final (zip, cave) = await peerArchive('older', inSeconds: true);
      final (db, caves, sync) = await device();
      await sync.importFromZip(zip.path);

      final row = (await caves.getCaves()).single;
      expect(row.uuid, cave);
      expect(row.createdAt, millis);
    });

    test('a merge that brings seconds runs the conversion again', () async {
      final (zip, _) = await peerArchive('older', inSeconds: true);
      final (db, _, sync) = await device();
      expect(await recorded(db), isNotNull);
      final planted = await plantSecondsRow(db);

      await sync.importFromZip(zip.path);

      expect(await createdAtOf(db, planted), millis);
      expect(await recorded(db), isNotNull);
    });

    test('a merge without seconds leaves the conversion alone', () async {
      final (zip, _) = await peerArchive('current', inSeconds: false);
      final (db, _, sync) = await device();
      final planted = await plantSecondsRow(db);

      await sync.importFromZip(zip.path);

      expect(await createdAtOf(db, planted), seconds);
    });

    test('the record stays out of a sync archive', () async {
      final (db, caves, sync) = await device();
      await caves.addCave('Invented');
      await ConfigurationRepository(db).writeString(
        ConfigKey.placeCodeStrategy,
        'per_cave_sequential',
        isSynced: true,
      );
      expect(await recorded(db), isNotNull);

      final zip = await sync.exportToZip(tempDir.path, filenameHint: 'out.zip');

      final entry = ZipDecoder()
          .decodeBytes(await zip.readAsBytes())
          .findFile('tables/configurations.jsonl');
      expect(entry, isNotNull);
      final text = utf8.decode(entry!.content as List<int>);
      expect(text, contains(ConfigKey.placeCodeStrategy));
      expect(text, isNot(contains(ConfigKey.legacyTimestampsNormalized)));
    });
  });
}
