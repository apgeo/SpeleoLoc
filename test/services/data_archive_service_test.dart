import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/database_file_version.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/data_archive_service.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';
import 'package:speleoloc/services/database_swap/database_file_validator.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../support/database_file_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final keystoreWrites = <String>[];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('speleoloc_data_archive_');
    keystoreWrites.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async {
        if (call.method == 'write') {
          keystoreWrites.add((call.arguments as Map)['key'] as String);
        }
        return null;
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async {
        final docs = Directory(p.join(tempDir.path, 'docs'));
        await docs.create(recursive: true);
        return docs.path;
      },
    );
  });

  tearDown(() async {
    await appDatabase.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('a merge import ignores ftp_credentials.json when the build cannot '
      'export it', () async {
    // Tests run without EXPORT_FTP_PASSWORDS_ENABLED, like store builds.
    expect(exportFtpPasswordsEnabled, isFalse);

    appDatabase = AppDatabase.forTesting(NativeDatabase.memory());
    const localProfiles =
        '[{"profileUuid":"00000000-0000-7000-8000-000000000001",'
        '"displayName":"Club","protocol":"ftp","host":"ftp.example.test",'
        '"username":"caver","remoteFolder":"/"}]';
    final configs = ConfigurationRepository(appDatabase);
    await configs.writeString(ConfigKey.ftpProfiles, localProfiles);

    final sourceFile = File(p.join(tempDir.path, 'speleo_loc.sqlite'));
    final source = AppDatabase.file(sourceFile);
    await source.customSelect('SELECT 1').get();
    await source.close();
    final credentials = utf8.encode(
      jsonEncode([
        {
          'profileUuid': '00000000-0000-7000-8000-000000000001',
          'displayName': 'Club',
          'protocol': 'ftp',
          'host': 'attacker.example.test',
          'username': 'caver',
          'remoteFolder': '/',
          'password': 'from-archive',
        },
      ]),
    );
    final dbBytes = await sourceFile.readAsBytes();
    final zip = Archive()
      ..addFile(ArchiveFile('speleo_loc.sqlite', dbBytes.length, dbBytes))
      ..addFile(
        ArchiveFile('ftp_credentials.json', credentials.length, credentials),
      );
    final zipPath = p.join(tempDir.path, 'export.zip');
    await File(zipPath).writeAsBytes(ZipEncoder().encode(zip)!);

    late ChangeLogger logger;
    final currentUser = CurrentUserService(
      appDatabase,
      UserRepository(appDatabase, () => logger),
      configs,
    );
    await currentUser.initialize();
    logger = ChangeLogger(appDatabase, currentUser);

    await DataArchiveService(
      DataExportImportRepository(appDatabase),
    ).importArchiveMerge(
      zipPath: zipPath,
      merger: SyncArchiveService(appDatabase, logger),
    );

    expect(await configs.readString(ConfigKey.ftpProfiles), localProfiles);
    expect(keystoreWrites, isEmpty);
  });

  test('a replace import refuses a database from a newer app and keeps the '
      'live one', () async {
    appDatabase = AppDatabase.forTesting(NativeDatabase.memory());
    final live = appDatabase;
    final configs = ConfigurationRepository(live);
    await configs.writeString('invented_key', 'kept');

    final sourceFile = File(p.join(tempDir.path, 'speleo_loc.sqlite'));
    final source = AppDatabase.file(sourceFile);
    await source.customSelect('SELECT 1').get();
    await source.close();
    final raw = sqlite3.open(sourceFile.path);
    try {
      raw.userVersion = live.schemaVersion + 1;
    } finally {
      raw.close();
    }
    final dbBytes = await sourceFile.readAsBytes();
    final zip = Archive()
      ..addFile(ArchiveFile('speleo_loc.sqlite', dbBytes.length, dbBytes));
    final zipPath = p.join(tempDir.path, 'newer.zip');
    await File(zipPath).writeAsBytes(ZipEncoder().encode(zip)!);

    await expectLater(
      DataArchiveService(
        DataExportImportRepository(live),
      ).importArchiveReplace(zipPath: zipPath, silexgisTokens: _NoTokens()),
      throwsA(isA<DatabaseTooNewException>()),
    );

    expect(appDatabase, same(live));
    expect(await configs.readString('invented_key'), 'kept');
    expect(
      File(p.join(tempDir.path, 'docs', 'speleo_loc.sqlite')).existsSync(),
      isFalse,
    );
  });
  for (final (label, make) in [
    ('damaged', damagedAppDatabaseFile),
    ('foreign', (String path) async => foreignSqliteFile(path)),
  ]) {
    test('a replace import of a $label database keeps the live one and leaves '
        'it open', () async {
      appDatabase = AppDatabase();
      await ConfigurationRepository(
        appDatabase,
      ).writeString('invented_key', 'kept');

      final source = await make(p.join(tempDir.path, '$label.sqlite'));
      final dbBytes = await source.readAsBytes();
      final zip = Archive()
        ..addFile(ArchiveFile('speleo_loc.sqlite', dbBytes.length, dbBytes));
      final zipPath = p.join(tempDir.path, '$label.zip');
      await File(zipPath).writeAsBytes(ZipEncoder().encode(zip)!);

      await expectLater(
        DataArchiveService(
          DataExportImportRepository(appDatabase),
        ).importArchiveReplace(zipPath: zipPath, silexgisTokens: _NoTokens()),
        throwsA(isA<InvalidDatabaseFileException>()),
      );

      expect(
        await ConfigurationRepository(appDatabase).readString('invented_key'),
        'kept',
      );
      final leftovers = Directory(p.join(tempDir.path, 'docs'))
          .listSync()
          .map((e) => p.basename(e.path))
          .where((name) => name.contains('swap'));
      expect(leftovers, isEmpty);
    });
  }

  test('a replace import that fails while copying files keeps the SilexGIS '
      'sign-ins', () async {
    // The keystore is outside the database the failed swap puts back, so a
    // sign-in dropped before the failure would stay dropped, and signing in
    // again asks for the second factor.
    appDatabase = AppDatabase();
    final tokens = InMemoryRefreshTokenStore();
    SilexgisProfileRepository profiles(AppDatabase db) =>
        SilexgisProfileRepository(
          ConfigurationRepository(db),
          tokens,
          SilexgisLocalStateRepository(db),
        );
    await profiles(appDatabase).save(
      const SilexgisProfile(
        profileUuid: 'p-1',
        displayName: 'Test Club',
        baseUrl: 'https://speo.example.test',
      ),
    );
    await tokens.write('p-1', 'invented-refresh-token');

    // The archive's database names no profile, and one of its files cannot
    // be written because a directory holds its name.
    final sourceFile = File(p.join(tempDir.path, 'speleo_loc.sqlite'));
    final source = AppDatabase.file(sourceFile);
    await source.customSelect('SELECT 1').get();
    await source.close();
    final dbBytes = await sourceFile.readAsBytes();
    final picture = utf8.encode('invented picture');
    final zip = Archive()
      ..addFile(ArchiveFile('speleo_loc.sqlite', dbBytes.length, dbBytes))
      ..addFile(
        ArchiveFile('raster_maps/blocked.png', picture.length, picture),
      );
    final zipPath = p.join(tempDir.path, 'blocked.zip');
    await File(zipPath).writeAsBytes(ZipEncoder().encode(zip)!);
    await Directory(
      p.join(tempDir.path, 'docs', 'raster_maps', 'blocked.png'),
    ).create(recursive: true);

    await expectLater(
      DataArchiveService(
        DataExportImportRepository(appDatabase),
      ).importArchiveReplace(zipPath: zipPath, silexgisTokens: tokens),
      throwsA(isA<FileSystemException>()),
    );

    expect(
      (await profiles(appDatabase).list()).map((e) => e.profileUuid),
      <String>['p-1'],
    );
    expect(await tokens.read('p-1'), 'invented-refresh-token');
  });
}

class _NoTokens implements SilexgisRefreshTokenStore {
  @override
  Future<String?> read(String profileUuid) async => null;

  @override
  Future<void> write(String profileUuid, String refreshToken) async {}

  @override
  Future<void> delete(String profileUuid) async {}
}
