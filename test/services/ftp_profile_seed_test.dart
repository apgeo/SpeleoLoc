import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/sync/ftp/ftp_host_key_store.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_seed.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key_verifier.dart';

const _seed = FtpSeedConfig(
  displayName: 'congress',
  protocol: FtpProtocol.ftp,
  host: 'ftp.example.org',
  port: null,
  username: 'shared@example.org',
  password: 'sekrit',
  remoteFolder: '/',
);

/// A fingerprint as an SSH connection presents it: `SHA256:` and the
/// unpadded base64 of a 32-byte digest, here an invented one.
String _fingerprint(int fill) =>
    'SHA256:${base64.encode(List<int>.filled(32, fill)).replaceAll('=', '')}';

FtpSeedConfig _sftpSeed(String hostKey) => FtpSeedConfig(
  displayName: 'congress',
  protocol: FtpProtocol.sftp,
  host: 'sftp.example.org',
  port: null,
  username: 'shared',
  password: 'sekrit',
  remoteFolder: '/',
  hostKey: hostKey,
);

void main() {
  late AppDatabase db;
  late FtpProfileRepository repo;
  late Map<String, String> keystore;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    keystore = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          switch (call.method) {
            case 'write':
              keystore[args['key'] as String] = args['value'] as String;
              return null;
            case 'read':
              return keystore[args['key'] as String];
            case 'delete':
              keystore.remove(args['key'] as String);
              return null;
          }
          return null;
        });
  });

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repo = FtpProfileRepository(db);
    keystore.clear();
  });

  tearDown(() async => db.close());

  test('creates the seeded profile and makes it the default', () async {
    await ensureSeededFtpProfile(repo, config: _seed);

    final profiles = await repo.list();
    expect(profiles, hasLength(1));
    expect(profiles.single.profileUuid, seededFtpProfileUuid);
    expect(profiles.single.displayName, 'congress');
    expect(profiles.single.host, 'ftp.example.org');
    expect(profiles.single.username, 'shared@example.org');
    expect(profiles.single.effectivePort, 21);
    expect(await repo.getDefaultUuid(), seededFtpProfileUuid);
    expect(await repo.readPassword(seededFtpProfileUuid), 'sekrit');
  });

  test('is idempotent and never overwrites user edits', () async {
    await ensureSeededFtpProfile(repo, config: _seed);
    final edited = (await repo.list()).single.copyWith(host: 'moved.example');
    await repo.save(edited, password: 'user-typed');

    await ensureSeededFtpProfile(repo, config: _seed);

    final profiles = await repo.list();
    expect(profiles, hasLength(1));
    expect(profiles.single.host, 'moved.example');
    expect(await repo.readPassword(seededFtpProfileUuid), 'user-typed');
  });

  test('does nothing when the build configures no host', () async {
    await ensureSeededFtpProfile(
      repo,
      config: const FtpSeedConfig(
        displayName: '',
        protocol: FtpProtocol.ftp,
        host: '',
        port: null,
        username: '',
        password: '',
        remoteFolder: '/',
      ),
    );
    expect(await repo.list(), isEmpty);
    expect(await repo.getDefaultUuid(), isNull);
  });

  test('seeds nothing when the build asks for FTPS', () async {
    await ensureSeededFtpProfile(
      repo,
      config: const FtpSeedConfig(
        displayName: 'congress',
        protocol: FtpProtocol.ftps,
        host: 'ftps.example.org',
        port: null,
        username: 'shared@example.org',
        password: 'sekrit',
        remoteFolder: '/',
      ),
    );
    expect(await repo.list(), isEmpty);
    expect(await repo.getDefaultUuid(), isNull);
    expect(await repo.readPassword(seededFtpProfileUuid), isNull);
  });

  const other = FtpProfile(
    profileUuid: 'other',
    displayName: 'My NAS',
    protocol: FtpProtocol.sftp,
    host: 'nas.local',
    port: null,
    username: 'me',
    remoteFolder: '/',
  );

  test('leaves another default profile the default', () async {
    // Sync uploads the whole database to the default profile, so the shared
    // account must never take over from one the caver chose.
    await repo.save(other, password: 'pw');
    await repo.setDefaultUuid('other');

    await ensureSeededFtpProfile(repo, config: _seed);

    expect(await repo.list(), hasLength(2));
    expect(await repo.getDefaultUuid(), 'other');
  });

  test(
    'becomes the default when the stored default names no profile',
    () async {
      await repo.save(other, password: 'pw');
      await repo.setDefaultUuid('deleted-long-ago');

      await ensureSeededFtpProfile(repo, config: _seed);

      expect(await repo.getDefaultUuid(), seededFtpProfileUuid);
    },
  );

  test('stays gone once the caver deleted it', () async {
    await ensureSeededFtpProfile(repo, config: _seed);
    await repo.save(other, password: 'pw');
    await repo.delete(seededFtpProfileUuid);
    expect(await repo.getDefaultUuid(), 'other');

    await ensureSeededFtpProfile(repo, config: _seed);

    final profiles = await repo.list();
    expect(profiles.map((p) => p.profileUuid), ['other']);
    expect(await repo.getDefaultUuid(), 'other');
    expect(await repo.readPassword(seededFtpProfileUuid), isNull);
  });

  test('stays gone when it was the only profile', () async {
    await ensureSeededFtpProfile(repo, config: _seed);
    await repo.delete(seededFtpProfileUuid);

    await ensureSeededFtpProfile(repo, config: _seed);

    expect(await repo.list(), isEmpty);
    expect(await repo.getDefaultUuid(), isNull);
  });

  test('deleting another profile does not dismiss the seed', () async {
    await repo.save(other, password: 'pw');
    await repo.delete('other');

    await ensureSeededFtpProfile(repo, config: _seed);

    expect((await repo.list()).map((p) => p.profileUuid), [
      seededFtpProfileUuid,
    ]);
    expect(await repo.getDefaultUuid(), seededFtpProfileUuid);
  });

  group('a host key the build ships', () {
    final hostKeys = FtpHostKeyStore();

    /// Whether a connection to the seeded profile accepts [fingerprint], and
    /// why not when it does not.
    Future<(bool, Exception?)> present(
      String fingerprint, {
      bool interactive = false,
    }) async {
      final verifier = SftpHostKeyVerifier(
        profile: (await repo.list()).single,
        store: hostKeys,
        confirmFirstUse: interactive ? (_, _, _) async => true : null,
      );
      final accepted = await verifier.verify(
        'ssh-ed25519',
        Uint8List.fromList(utf8.encode(fingerprint)),
      );
      return (accepted, verifier.rejection);
    }

    test('is pinned, so the first connection checks it', () async {
      await ensureSeededFtpProfile(
        repo,
        config: _sftpSeed(_fingerprint(7)),
        hostKeys: hostKeys,
      );

      final pinned = (await hostKeys.read(seededFtpProfileUuid))!;
      expect(pinned.fingerprint, _fingerprint(7));
      expect(pinned.endpoint, 'sftp.example.org:22');
      expect((await present(_fingerprint(7))).$1, isTrue);
    });

    test('refuses a server presenting another key, even when a person could '
        'be asked', () async {
      await ensureSeededFtpProfile(
        repo,
        config: _sftpSeed(_fingerprint(7)),
        hostKeys: hostKeys,
      );

      for (final interactive in [false, true]) {
        final (accepted, rejection) = await present(
          _fingerprint(8),
          interactive: interactive,
        );
        expect(accepted, isFalse);
        expect(rejection, isA<FtpHostKeyMismatchException>());
      }
      expect(
        (await hostKeys.read(seededFtpProfileUuid))!.fingerprint,
        _fingerprint(7),
      );
    });

    test('accepts the padded form and stores it as a connection presents '
        'it', () async {
      final padded = 'SHA256:${base64.encode(List<int>.filled(32, 7))}';
      expect(padded, endsWith('='));

      await ensureSeededFtpProfile(
        repo,
        config: _sftpSeed('  $padded '),
        hostKeys: hostKeys,
      );

      expect(
        (await hostKeys.read(seededFtpProfileUuid))!.fingerprint,
        _fingerprint(7),
      );
    });

    for (final malformed in [
      'not a fingerprint',
      'SHA256:tooShort',
      'MD5:${base64.encode(List<int>.filled(32, 7))}',
      'SHA256:${base64Url.encode(List<int>.filled(32, 0xfb)).replaceAll('=', '')}',
    ]) {
      test(
        'pins nothing but still seeds the profile for "$malformed"',
        () async {
          await ensureSeededFtpProfile(
            repo,
            config: _sftpSeed(malformed),
            hostKeys: hostKeys,
          );

          expect(await repo.list(), hasLength(1));
          expect(await hostKeys.read(seededFtpProfileUuid), isNull);
        },
      );
    }

    test('is ignored for a plain FTP profile', () async {
      await ensureSeededFtpProfile(
        repo,
        config: FtpSeedConfig(
          displayName: 'congress',
          protocol: FtpProtocol.ftp,
          host: 'ftp.example.org',
          port: null,
          username: 'shared',
          password: 'sekrit',
          remoteFolder: '/',
          hostKey: _fingerprint(7),
        ),
        hostKeys: hostKeys,
      );

      expect(await repo.list(), hasLength(1));
      expect(await hostKeys.read(seededFtpProfileUuid), isNull);
    });

    test('is not pinned over an install already seeded', () async {
      await ensureSeededFtpProfile(
        repo,
        config: _sftpSeed(''),
        hostKeys: hostKeys,
      );
      await ensureSeededFtpProfile(
        repo,
        config: _sftpSeed(_fingerprint(7)),
        hostKeys: hostKeys,
      );

      expect(await hostKeys.read(seededFtpProfileUuid), isNull);
    });
  });
}
