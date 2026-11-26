import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_auth_registry.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/utils/app_exceptions.dart';

void main() {
  late AppDatabase db;
  late SilexgisProfileRepository repo;
  late InMemoryRefreshTokenStore tokens;
  late SilexgisLocalStateRepository localState;

  const profile = SilexgisProfile(
    profileUuid: 'p-1',
    displayName: 'Clubul Speo Example',
    baseUrl: 'https://speo.example.org',
    accountEmail: 'caver@example.org',
  );

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    tokens = InMemoryRefreshTokenStore();
    localState = SilexgisLocalStateRepository(db);
    repo = SilexgisProfileRepository(
      ConfigurationRepository(db),
      tokens,
      localState,
    );
  });
  tearDown(() => db.close());

  group('a server profile stays out of the FTP machinery', () {
    test('the FTP protocol enum has exactly its three wire protocols', () {
      // **Never add a `silexgis` member here.** An older build reading a
      // profile with a protocol it does not recognise falls back to plain FTP.
      // It would then try to speak FTP to an HTTPS server, with the caver's
      // stored credential, on whatever host the profile names — and the best
      // case is that it fails confusingly.
      expect(FtpProtocol.values.map((p) => p.name), <String>[
        'ftp',
        'ftps',
        'sftp',
      ]);
    });

    test('it is stored under its own configuration key', () async {
      await repo.save(profile);
      final configs = ConfigurationRepository(db);
      expect(
        await configs.readString(ConfigKey.silexgisProfiles),
        contains('speo.example.org'),
      );
      // The FTP profile list is untouched by anything here.
      expect(await configs.readString(ConfigKey.ftpProfiles), isNull);
      expect(ConfigKey.silexgisProfiles, isNot(ConfigKey.ftpProfiles));
    });

    test('it carries no credential of its own', () {
      // The refresh token — 45 days of access to the club's registry — goes to
      // the platform keystore, not to a database a plaintext export carries
      // off. `accountEmail` is for the re-sign-in prompt and is not one.
      expect(profile.toJson().keys, <String>[
        'profileUuid',
        'displayName',
        'baseUrl',
        'accountEmail',
        'syncSetId',
        'uploadsNewRoots',
        'sendsFiles',
        'filesOnlyOverWifi',
        'asksBeforeMobileData',
      ]);
    });
  });

  group('the absence of a profile fails soft', () {
    test('no profile configured is the ordinary case, not an error', () async {
      expect(await repo.list(), isEmpty);
      expect(await repo.getDefaultProfile(), isNull);
      expect(await repo.getDefaultUuid(), isNull);
    });

    test('a corrupt stored list reads as none rather than throwing', () async {
      // A build that could not start because a configuration row was mangled
      // would be the one failure this whole design exists to avoid, and it
      // would be discovered in a cave.
      await ConfigurationRepository(
        db,
      ).writeString(ConfigKey.silexgisProfiles, '{not json at all');
      expect(await repo.list(), isEmpty);
    });

    test('does not push a caver\'s own surveys unless they asked', () {
      // A caver who picked the club's caves to carry would not expect their
      // survey of an unrelated cave to be published because a profile happens
      // to be configured.
      expect(profile.uploadsNewRoots, isFalse);
      expect(profile.copyWith(uploadsNewRoots: true).uploadsNewRoots, isTrue);
    });

    test('a profile with no sync set chosen is configured, not broken', () {
      expect(profile.isReadyToSync, isFalse);
      expect(profile.copyWith(syncSetId: 'set-1').isReadyToSync, isTrue);
    });
  });

  group('storage', () {
    test('round-trips through JSON without losing a field', () {
      final decoded = SilexgisProfile.decode(
        profile.copyWith(syncSetId: 'set-1').encode(),
      );
      expect(decoded.profileUuid, 'p-1');
      expect(decoded.displayName, 'Clubul Speo Example');
      expect(decoded.baseUrl, 'https://speo.example.org');
      expect(decoded.accountEmail, 'caver@example.org');
      expect(decoded.syncSetId, 'set-1');
      expect(decoded.servedFeatures, isNull);
    });

    test('keeps what the installation offered, until another address', () {
      final served = SilexgisProfile.decode(
        profile.copyWith(servedFeatures: <String>['trips', 'people']).encode(),
      );
      expect(served.servedFeatures, <String>['trips', 'people']);
      expect(served.copyWith(sendsFiles: false).servedFeatures, <String>[
        'trips',
        'people',
      ]);
      expect(served.copyWith(clearServedFeatures: true).servedFeatures, isNull);
    });

    test('records what was offered on the stored profile, keeping the rest '
        'of it', () async {
      await repo.save(profile);
      await repo.save(profile.copyWith(sendsFiles: false));

      await repo.recordServedFeatures('p-1', <String>['documents']);

      final stored = (await repo.find('p-1'))!;
      expect(stored.servedFeatures, <String>['documents']);
      expect(stored.sendsFiles, isFalse);
    });

    test('keeps a base address that carries a path prefix', () {
      // An installation may sit behind a reverse proxy under a subdirectory.
      const behindProxy = SilexgisProfile(
        profileUuid: 'p-2',
        displayName: 'Behind a proxy',
        baseUrl: 'https://example.org/silexgis',
      );
      expect(behindProxy.baseUri.path, '/silexgis');
    });

    test('the first profile saved becomes the default', () async {
      await repo.save(profile);
      expect(await repo.getDefaultUuid(), 'p-1');
    });

    test('saving the same uuid replaces rather than duplicates', () async {
      await repo.save(profile);
      await repo.save(profile.copyWith(displayName: 'Renamed'));
      final all = await repo.list();
      expect(all, hasLength(1));
      expect(all.single.displayName, 'Renamed');
    });

    test('deleting takes the credential and the conversation with it', () async {
      await repo.save(profile);
      await tokens.write('p-1', 'refresh-token');
      await localState.writeSetState(
        'p-1',
        'set-1',
        cursor: 'MXwxNjM4',
        setRevision: 4,
      );
      final rowId = Uuid.v7();
      await localState.writeRevision(
        'p-1',
        rowId,
        entityTable: 'caves',
        revision: 'r1',
      );

      await repo.delete('p-1');

      expect(await repo.list(), isEmpty);
      expect(await repo.getDefaultUuid(), isNull);
      expect(await tokens.read('p-1'), isNull);
      // A resume position issued by a server this device no longer talks to is
      // at best dead weight, and at worst something to be sent back after the
      // account changed.
      expect((await localState.readSetState('p-1', 'set-1')).cursor, isNull);
      expect(await localState.readRevision('p-1', rowId), isNull);
    });

    test('a sign-in made from the profile while it is forgotten goes with '
        'it', () async {
      // A caller holding a copy of the profile read just before builds a
      // sign-in while the token is being deleted, and that sign-in stores
      // the successor of a refresh it had started.
      final store = _SignsInDuringDelete();
      final signIns = SilexgisAuthRegistry(store: store);
      final guarded = SilexgisProfileRepository(
        ConfigurationRepository(db),
        store,
        localState,
        signIns: signIns,
      );
      await guarded.save(profile);
      await store.write('p-1', 'refresh-token');
      store.onDelete = () async {
        store.built = signIns.forProfile(profile);
        await store.write('p-1', 'successor');
      };

      await guarded.delete('p-1');

      expect(await store.read('p-1'), isNull);
      expect(signIns.forProfile(profile), isNot(same(store.built)));
    });

    test(
      'deleting the default promotes another rather than leaving none',
      () async {
        await repo.save(profile);
        const second = SilexgisProfile(
          profileUuid: 'p-2',
          displayName: 'Second',
          baseUrl: 'https://two.example.org',
        );
        await repo.save(second);

        await repo.delete('p-1');
        expect(await repo.getDefaultUuid(), 'p-2');
      },
    );
  });

  group('pointing a profile at another server', () {
    final rowId = Uuid.v7();

    /// A profile that has been signed in and has synced: everything the old
    /// installation issued is on the device.
    Future<SilexgisProfile> boundProfile() async {
      final bound = profile.copyWith(
        syncSetId: 'set-1',
        uploadsNewRoots: true,
        sendsFiles: false,
        servedFeatures: <String>['trips'],
      );
      await repo.save(bound);
      await tokens.write('p-1', 'refresh-token');
      await localState.writeSetState(
        'p-1',
        'set-1',
        cursor: 'MXwxNjM4',
        setRevision: 4,
      );
      await localState.writeRevision(
        'p-1',
        rowId,
        entityTable: 'caves',
        revision: 'r1',
      );
      return bound;
    }

    test(
      'drops the old server\'s credential and everything it issued',
      () async {
        final bound = await boundProfile();

        await repo.save(bound.copyWith(baseUrl: 'https://test.example.org'));

        // The next run must not present the old installation's 45-day refresh
        // token to whatever answers at the new address.
        expect(await tokens.read('p-1'), isNull);
        expect((await localState.readSetState('p-1', 'set-1')).cursor, isNull);
        expect(await localState.readRevision('p-1', rowId), isNull);

        final stored = (await repo.find('p-1'))!;
        expect(stored.baseUrl, 'https://test.example.org');
        // The selection and what was offered are the old server's; the account
        // was an account there.
        expect(stored.syncSetId, isNull);
        expect(stored.servedFeatures, isNull);
        expect(stored.accountEmail, isEmpty);
        // Off again until the caver turns it on for this server: what the
        // device publishes by default is decided per installation.
        expect(stored.uploadsNewRoots, isFalse);
        // The device's own preferences and the caver's name for it stay.
        expect(stored.displayName, 'Clubul Speo Example');
        expect(stored.sendsFiles, isFalse);
        expect(await repo.getDefaultUuid(), 'p-1');
      },
    );

    test('another port, scheme or path prefix is another server', () async {
      for (final address in <String>[
        'https://speo.example.org:8443',
        'http://speo.example.org',
        'https://speo.example.org/other',
      ]) {
        final bound = await boundProfile();
        await repo.save(bound.copyWith(baseUrl: address));
        expect(await tokens.read('p-1'), isNull, reason: address);
        expect((await repo.find('p-1'))!.syncSetId, isNull, reason: address);
      }
    });

    test('renaming keeps the sign-in and the conversation', () async {
      final bound = await boundProfile();

      await repo.save(bound.copyWith(displayName: 'Renamed'));

      expect(await tokens.read('p-1'), 'refresh-token');
      expect(
        (await localState.readSetState('p-1', 'set-1')).cursor,
        'MXwxNjM4',
      );
      expect(await localState.readRevision('p-1', rowId), 'r1');
      final stored = (await repo.find('p-1'))!;
      expect(stored.syncSetId, 'set-1');
      expect(stored.accountEmail, 'caver@example.org');
      expect(stored.uploadsNewRoots, isTrue);
    });

    test(
      'a trailing slash or a change of letter case is the same server',
      () async {
        final bound = await boundProfile();

        await repo.save(bound.copyWith(baseUrl: 'https://Speo.Example.org/'));

        expect(await tokens.read('p-1'), 'refresh-token');
        expect(await localState.readRevision('p-1', rowId), 'r1');
        expect((await repo.find('p-1'))!.syncSetId, 'set-1');
      },
    );

    test(
      'keeps every local row: only the binding to the server goes',
      () async {
        final bound = await boundProfile();
        await db.into(db.caves).insert(Cave(uuid: rowId, title: 'Test Cave'));

        await repo.save(bound.copyWith(baseUrl: 'https://test.example.org'));

        final caves = await db.select(db.caves).get();
        expect(caves.map((c) => c.title), <String>['Test Cave']);
      },
    );

    test('a credential the keystore will not let go of keeps the old '
        'address', () async {
      final stuck = _UndeletableTokenStore();
      final guarded = SilexgisProfileRepository(
        ConfigurationRepository(db),
        stuck,
        localState,
      );
      await guarded.save(profile);
      await stuck.write('p-1', 'refresh-token');

      await expectLater(
        guarded.save(profile.copyWith(baseUrl: 'https://test.example.org')),
        throwsA(isA<IoException>()),
      );
      expect((await guarded.find('p-1'))!.baseUrl, 'https://speo.example.org');
    });
  });

  group('another account signing in on the same server', () {
    final rowId = Uuid.v7();

    /// Signed in and synced as caver@example.org. The token is already the
    /// newly signed-in account's by the time the profile is saved.
    Future<SilexgisProfile> syncedProfile() async {
      final synced = profile.copyWith(
        syncSetId: 'set-1',
        uploadsNewRoots: true,
        servedFeatures: <String>['trips'],
      );
      await repo.save(synced);
      await tokens.write('p-1', 'refresh-new-sign-in');
      await localState.writeSetState(
        'p-1',
        'set-1',
        cursor: 'MXwxNjM4',
        setRevision: 4,
      );
      await localState.writeRevision(
        'p-1',
        rowId,
        entityTable: 'caves',
        revision: 'r1',
      );
      return synced;
    }

    test('forgets what the earlier account was told, and its selection, but '
        'keeps the new sign-in', () async {
      final synced = await syncedProfile();
      await db.into(db.caves).insert(Cave(uuid: rowId, title: 'Test Cave'));

      await repo.save(synced.copyWith(accountEmail: 'other@example.org'));

      expect((await localState.readSetState('p-1', 'set-1')).cursor, isNull);
      expect(await localState.readRevision('p-1', rowId), isNull);
      final stored = (await repo.find('p-1'))!;
      expect(stored.accountEmail, 'other@example.org');
      expect(stored.syncSetId, isNull);
      // The server and what it offers have not changed, nor the caver's
      // choices about it.
      expect(stored.servedFeatures, <String>['trips']);
      expect(stored.uploadsNewRoots, isTrue);
      expect(await tokens.read('p-1'), 'refresh-new-sign-in');
      // The caver's own rows are never server bookkeeping.
      final caves = await db.select(db.caves).get();
      expect(caves.map((c) => c.title), <String>['Test Cave']);
    });

    test(
      'the same account again, in other letter case, keeps everything',
      () async {
        final synced = await syncedProfile();

        await repo.save(synced.copyWith(accountEmail: ' Caver@Example.ORG'));

        expect(
          (await localState.readSetState('p-1', 'set-1')).cursor,
          'MXwxNjM4',
        );
        expect(await localState.readRevision('p-1', rowId), 'r1');
        expect((await repo.find('p-1'))!.syncSetId, 'set-1');
      },
    );

    test('a first sign-in is no change of account', () async {
      await repo.save(profile.copyWith(accountEmail: '', syncSetId: 'set-1'));
      await localState.writeSetState(
        'p-1',
        'set-1',
        cursor: 'MXwxNjM4',
        setRevision: 4,
      );

      await repo.save(
        (await repo.find('p-1'))!.copyWith(accountEmail: 'caver@example.org'),
      );

      expect(
        (await localState.readSetState('p-1', 'set-1')).cursor,
        'MXwxNjM4',
      );
      expect((await repo.find('p-1'))!.syncSetId, 'set-1');
    });
  });
}

/// A keystore whose delete fails the way the platform one does: quietly.
class _UndeletableTokenStore extends InMemoryRefreshTokenStore {
  @override
  Future<void> delete(String profileUuid) async {}
}

/// A keystore that runs [onDelete], once, right after its first delete, as a
/// caller signing in at that moment would.
class _SignsInDuringDelete extends InMemoryRefreshTokenStore {
  Future<void> Function()? onDelete;
  Object? built;

  @override
  Future<void> delete(String profileUuid) async {
    await super.delete(profileUuid);
    final hook = onDelete;
    onDelete = null;
    await hook?.call();
  }
}
