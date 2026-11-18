import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/test_database_loader.dart';
import 'package:speleoloc/services/database_restore_helper.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_registry.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/utils/constants.dart';

import '../support/database_file_fixtures.dart';

/// Reinitializing never costs the caver their data when it cannot finish.
/// Every database here is invented; the bundled test database is never read.
void main() {
  late Directory tmp;
  late File liveFile;
  late LiveDatabaseSwap swap;
  late InMemoryRefreshTokenStore tokens;

  Future<String?> config(String key) =>
      ConfigurationRepository(appDatabase).readString(key);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('database_restore_helper_');
    final docs = await Directory(p.join(tmp.path, 'docs')).create();
    liveFile = File(p.join(docs.path, 'speleo_loc.sqlite'));
    await appDatabaseFile(liveFile.path, marker: 'live');
    appDatabase = AppDatabase.file(liveFile);
    await ConfigurationRepository(
      appDatabase,
    ).writeString(appLanguageKey, 'ro');
    swap = LiveDatabaseSwap(
      documentsDirectory: () async => docs,
      openLiveDatabase: () => AppDatabase.file(liveFile),
      install: (db) => appDatabase = db,
    );
    tokens = InMemoryRefreshTokenStore();
  });

  tearDown(() async {
    await appDatabase.close();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('test data a build does not carry is refused before anything is '
      'deleted', () async {
    final live = appDatabase;

    await expectLater(
      DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: true,
        swap: swap,
        silexgisTokens: tokens,
        loadTestDatabaseBytes: () async => null,
      ),
      throwsA(isA<TestDatabaseUnavailableException>()),
    );

    expect(appDatabase, same(live));
    expect(await config('invented_key'), 'live');
  });

  test(
    'test data loads in place of the database, keeping the language',
    () async {
      final seed = await appDatabaseFile(
        p.join(tmp.path, 'seed.sqlite'),
        marker: 'sample',
      );
      var copied = 0;

      await DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: true,
        swap: swap,
        silexgisTokens: tokens,
        loadTestDatabaseBytes: seed.readAsBytes,
        copyTestResources: (db) async => copied++,
      );

      expect(await config('invented_key'), 'sample');
      expect(await config(appLanguageKey), 'ro');
      expect(copied, 1);
    },
  );

  test('a failure while loading test data puts the database back', () async {
    final seed = await appDatabaseFile(
      p.join(tmp.path, 'seed.sqlite'),
      marker: 'sample',
    );

    await expectLater(
      DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: true,
        swap: swap,
        silexgisTokens: tokens,
        loadTestDatabaseBytes: seed.readAsBytes,
        copyTestResources: (db) async =>
            throw const FileSystemException('invented: disk full'),
      ),
      throwsA(isA<FileSystemException>()),
    );

    expect(await config('invented_key'), 'live');
  });

  test('reinitializing empty keeps only the device settings', () async {
    await DatabaseRestoreHelper.reinitializeDatabase(
      populateTestData: false,
      swap: swap,
      silexgisTokens: tokens,
    );

    expect(await config('invented_key'), isNull);
    expect(await config(appLanguageKey), 'ro');
  });

  for (final populate in [false, true]) {
    test('this device keeps its identity, reinitialized '
        '${populate ? 'with test data' : 'empty'}', () async {
      final own = Uuid.v7().toString();
      await ConfigurationRepository(
        appDatabase,
      ).writeString(ConfigKey.deviceUuid, own);
      final seed = await appDatabaseFile(
        p.join(tmp.path, 'seed.sqlite'),
        marker: 'sample',
      );
      final seedDb = AppDatabase.file(seed);
      await ConfigurationRepository(
        seedDb,
      ).writeString(ConfigKey.deviceUuid, Uuid.v7().toString());
      await seedDb.close();

      await DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: populate,
        swap: swap,
        silexgisTokens: tokens,
        loadTestDatabaseBytes: seed.readAsBytes,
        copyTestResources: (db) async {},
      );

      expect(await config(ConfigKey.deviceUuid), own);
    });
  }

  test('nothing is reinitialized while a sync run is in progress', () async {
    final live = appDatabase;
    final busy = LiveDatabaseSwap(
      documentsDirectory: () async => liveFile.parent,
      openLiveDatabase: () => AppDatabase.file(liveFile),
      install: (db) => appDatabase = db,
      isSyncRunning: () => true,
    );

    await expectLater(
      DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: false,
        swap: busy,
        silexgisTokens: tokens,
      ),
      throwsA(isA<SyncRunActiveException>()),
    );

    expect(appDatabase, same(live));
    expect(await config('invented_key'), 'live');
  });
  group('a SilexGIS sign-in', () {
    const mine = SilexgisProfile(
      profileUuid: 'p-1',
      displayName: 'Invented club',
      baseUrl: 'https://club.example.test',
    );

    // The test data's file is written apart from this device's keystore.
    SilexgisProfileRepository profiles(
      AppDatabase db, {
      SilexgisRefreshTokenStore? store,
    }) => SilexgisProfileRepository(
      ConfigurationRepository(db),
      store ?? tokens,
      SilexgisLocalStateRepository(db),
    );

    setUp(() async {
      await profiles(appDatabase).save(mine);
      await tokens.write(mine.profileUuid, 'refresh-token');
    });

    test('is let go of with the profile an empty database no longer has, '
        'together with the live one', () async {
      final signIns = SilexgisAuthRegistry(store: tokens);
      final live = signIns.forProfile(mine);

      await DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: false,
        swap: swap,
        silexgisTokens: tokens,
        silexgisSignIns: signIns,
      );

      expect(await tokens.read(mine.profileUuid), isNull);
      expect(signIns.forProfile(mine), isNot(same(live)));
    });

    test('is never sent to another server the test data names under this '
        'profile', () async {
      final seedFile = await appDatabaseFile(
        p.join(tmp.path, 'seed.sqlite'),
        marker: 'sample',
      );
      final seedDb = AppDatabase.file(seedFile);
      await profiles(
        seedDb,
        store: InMemoryRefreshTokenStore(),
      ).save(mine.copyWith(baseUrl: 'https://elsewhere.example.test'));
      await seedDb.close();

      await DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: true,
        swap: swap,
        silexgisTokens: tokens,
        loadTestDatabaseBytes: seedFile.readAsBytes,
        copyTestResources: (db) async {},
      );

      expect(await tokens.read(mine.profileUuid), isNull);
    });

    test('stays when loading test data that lacks the profile fails and the '
        'database is put back', () async {
      // The keystore is not put back with the database, so a sign-in let go
      // of before a later step failed would leave the restored profile
      // signed out.
      final seedFile = await appDatabaseFile(
        p.join(tmp.path, 'seed.sqlite'),
        marker: 'sample',
      );
      final signIns = SilexgisAuthRegistry(store: tokens);
      final live = signIns.forProfile(mine);

      await expectLater(
        DatabaseRestoreHelper.reinitializeDatabase(
          populateTestData: true,
          swap: swap,
          silexgisTokens: tokens,
          silexgisSignIns: signIns,
          loadTestDatabaseBytes: seedFile.readAsBytes,
          copyTestResources: (db) async =>
              throw const FileSystemException('invented: disk full'),
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(await config('invented_key'), 'live');
      expect(await tokens.read(mine.profileUuid), 'refresh-token');
      expect(signIns.forProfile(mine), same(live));
    });

    test('stays when the test data names the same server', () async {
      final seedFile = await appDatabaseFile(
        p.join(tmp.path, 'seed.sqlite'),
        marker: 'sample',
      );
      final seedDb = AppDatabase.file(seedFile);
      await profiles(seedDb, store: InMemoryRefreshTokenStore()).save(mine);
      await seedDb.close();

      await DatabaseRestoreHelper.reinitializeDatabase(
        populateTestData: true,
        swap: swap,
        silexgisTokens: tokens,
        loadTestDatabaseBytes: seedFile.readAsBytes,
        copyTestResources: (db) async {},
      );

      expect(await tokens.read(mine.profileUuid), 'refresh-token');
    });
  });
}
