import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:drift/drift.dart' show Value, Variable;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/cave_repository.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/sync/ftp/ftp_archive_deferrals.dart';
import 'package:speleoloc/services/sync/ftp/ftp_host_key_store.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_controller.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_progress.dart';
import 'package:speleoloc/services/sync/ftp/ftp_transport.dart';
import 'package:speleoloc/services/sync/ftp/sftp_host_key.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/services/user_repository.dart';

/// In-memory transport used to exercise [FtpSyncController] without touching
/// an actual FTP server. The remote "filesystem" is just a map from filename
/// to bytes, seeded by tests via [seed].
class _FakeTransport implements IFtpTransport {
  _FakeTransport(this.profile);

  @override
  final FtpProfile profile;

  final Map<String, List<int>> store = {};
  bool connected = false;
  int connectCalls = 0;
  final List<String> uploadedNames = <String>[];

  void seed(String name, List<int> bytes) {
    store[name] = bytes;
  }

  /// Puts [name] on the "server" the way a device publishes it: with its
  /// `.sha256` sidecar beside it.
  void publish(String name, List<int> bytes) {
    store[name] = bytes;
    store['$name.sha256'] = utf8.encode('${sha256.convert(bytes)}\n');
  }

  @override
  Future<void> connect({required String password}) async {
    connected = true;
    connectCalls++;
  }

  @override
  Future<void> disconnect() async {
    connected = false;
  }

  @override
  Future<void> verifyReadWriteAccess() async {}

  @override
  Future<List<RemoteFileEntry>> listFolder({void Function()? onAlive}) async {
    return [
      for (final e in store.entries)
        RemoteFileEntry(name: e.key, size: e.value.length),
    ];
  }

  @override
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final bytes = await localFile.readAsBytes();
    store[remoteName] = bytes;
    uploadedNames.add(remoteName);
    onProgress?.call(bytes.length, bytes.length);
  }

  /// Archives go up under a temporary name; [uploadedNames] records the name
  /// they are published under.
  @override
  Future<void> rename(String fromName, String toName) async {
    final bytes = store.remove(fromName);
    if (bytes == null) throw FtpTransportException('missing $fromName');
    store[toName] = bytes;
    final i = uploadedNames.lastIndexOf(fromName);
    if (i >= 0) uploadedNames[i] = toName;
  }

  @override
  Future<void> deleteFile(String remoteName) async {
    store.remove(remoteName);
  }

  @override
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    final bytes = store[remoteName];
    if (bytes == null) {
      throw FtpTransportException('missing $remoteName');
    }
    await localFile.writeAsBytes(bytes);
    onProgress?.call(bytes.length, bytes.length);
  }
}

/// Takes its time over the goodbye, as a server answering QUIT slowly does:
/// [disconnect] waits for [goodbye] once [holdGoodbye] is set.
class _SlowGoodbyeTransport extends _FakeTransport {
  _SlowGoodbyeTransport(super.profile);

  bool holdGoodbye = false;
  final Completer<void> goodbye = Completer<void>();

  @override
  Future<void> disconnect() async {
    if (holdGoodbye) await goodbye.future;
    await super.disconnect();
  }
}

/// Connects like an SFTP server whose key this device trusts on first use:
/// the key is recorded in [hostKeys] during the handshake.
class _FirstUseSftpTransport extends _FakeTransport {
  _FirstUseSftpTransport(super.profile, this.hostKeys, this.fingerprint);
  final FtpHostKeyStore hostKeys;
  final String fingerprint;

  @override
  Future<void> connect({required String password}) async {
    await hostKeys.write(
      profile.profileUuid,
      SftpHostKey(
        host: profile.host,
        port: profile.effectivePort,
        keyType: 'ssh-ed25519',
        fingerprint: fingerprint,
        recordedAt: DateTime.now(),
      ),
    );
    await super.connect(password: password);
  }
}

/// An SFTP server presenting a key other than the trusted one.
class _ChangedHostKeyTransport extends _FakeTransport {
  _ChangedHostKeyTransport(super.profile, this.expected, this.received);
  final SftpHostKey expected;
  final SftpHostKey received;

  @override
  Future<void> connect({required String password}) async {
    connectCalls++;
    throw FtpHostKeyMismatchException(expected: expected, received: received);
  }
}

/// Delegating transport that records the order in which files are
/// downloaded, used to validate the oldest-first scheduling.
class _OrderTrackingTransport implements IFtpTransport {
  _OrderTrackingTransport(this._inner, this._downloadOrder);
  final IFtpTransport _inner;
  final List<String> _downloadOrder;

  @override
  FtpProfile get profile => _inner.profile;

  @override
  Future<void> connect({required String password}) =>
      _inner.connect(password: password);

  @override
  Future<void> disconnect() => _inner.disconnect();

  @override
  Future<void> verifyReadWriteAccess() => _inner.verifyReadWriteAccess();

  @override
  Future<List<RemoteFileEntry>> listFolder({void Function()? onAlive}) =>
      _inner.listFolder(onAlive: onAlive);

  @override
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) => _inner.uploadFile(
    localFile,
    remoteName,
    onProgress: onProgress,
    cancelToken: cancelToken,
  );

  @override
  Future<void> rename(String fromName, String toName) =>
      _inner.rename(fromName, toName);

  @override
  Future<void> deleteFile(String remoteName) => _inner.deleteFile(remoteName);

  @override
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    _downloadOrder.add(remoteName);
    await _inner.downloadFile(
      remoteName,
      localFile,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }
}

/// Transport that pauses inside downloadFile until [release] is called, and
/// fires [onDownloadStarted] as soon as the download begins. Lets tests drive
/// the controller's cancel/pause logic at a known mid-transfer point.
class _BlockingTransport implements IFtpTransport {
  _BlockingTransport(this._inner);
  final IFtpTransport _inner;
  final Completer<void> _gate = Completer<void>();

  void release() {
    if (!_gate.isCompleted) _gate.complete();
  }

  @override
  FtpProfile get profile => _inner.profile;

  @override
  Future<void> connect({required String password}) =>
      _inner.connect(password: password);

  @override
  Future<void> disconnect() => _inner.disconnect();

  @override
  Future<void> verifyReadWriteAccess() => _inner.verifyReadWriteAccess();

  @override
  Future<List<RemoteFileEntry>> listFolder({void Function()? onAlive}) =>
      _inner.listFolder(onAlive: onAlive);

  @override
  Future<void> uploadFile(
    File localFile,
    String remoteName, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) => _inner.uploadFile(
    localFile,
    remoteName,
    onProgress: onProgress,
    cancelToken: cancelToken,
  );

  @override
  Future<void> rename(String fromName, String toName) =>
      _inner.rename(fromName, toName);

  @override
  Future<void> deleteFile(String remoteName) => _inner.deleteFile(remoteName);

  @override
  Future<void> downloadFile(
    String remoteName,
    File localFile, {
    TransferProgressCallback? onProgress,
    CancelToken? cancelToken,
  }) async {
    onProgress?.call(1, 100);
    // Wait for release *or* cancellation.
    while (!_gate.isCompleted) {
      if (cancelToken?.cancelled ?? false) {
        throw const TransferCancelledException();
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await _inner.downloadFile(
      remoteName,
      localFile,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }
}

/// Archive service whose imports return what a test scripts, without
/// reading the downloaded file.
class _ScriptedArchiveService extends SyncArchiveService {
  _ScriptedArchiveService(super.db, super.logger, this.onImport);

  Future<SyncImportReport> Function(String zipPath) onImport;

  /// Used instead of [onImport] for an import holding back deletions.
  Future<SyncImportReport> Function(String zipPath)? onHeldBackImport;
  final List<String> imported = <String>[];
  final List<bool> heldBack = <bool>[];

  @override
  Future<SyncImportReport> importFromZip(
    String zipPath, {
    ConflictResolver? conflictResolver,
    bool holdBackDeletions = false,
  }) {
    imported.add(zipPath.split(Platform.pathSeparator).last);
    heldBack.add(holdBackDeletions);
    final held = onHeldBackImport;
    return holdBackDeletions && held != null
        ? held(zipPath)
        : onImport(zipPath);
  }
}

SyncImportReport _report({
  List<String> warnings = const [],
  int filesFailed = 0,
  int deletes = 0,
}) => SyncImportReport(
  rowsInserted: 1,
  rowsUpdated: 0,
  rowsSkipped: 0,
  deletesApplied: deletes,
  changeLogMerged: 0,
  filesCopied: 0,
  filesSkipped: 0,
  filesFailed: filesFailed,
  warnings: warnings,
);

class _Harness {
  _Harness(
    this.db,
    this.caveRepo,
    this.logger,
    this.sync,
    this.currentUser,
    this.assetsDir,
  );
  final AppDatabase db;
  final CaveRepository caveRepo;
  final ChangeLogger logger;
  final SyncArchiveService sync;
  final CurrentUserService currentUser;
  final Directory assetsDir;
}

Future<_Harness> _buildHarness() async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  late ChangeLogger loggerRef;
  final userRepo = UserRepository(db, () => loggerRef);
  final currentUser = CurrentUserService(
    db,
    userRepo,
    ConfigurationRepository(db),
  );
  await currentUser.initialize();
  loggerRef = ChangeLogger(db, currentUser);
  final caveRepo = CaveRepository(db, currentUser, loggerRef);
  final assetsDir = await Directory.systemTemp.createTemp(
    'speleoloc_ftp_ctrl_assets_',
  );
  final sync = SyncArchiveService(
    db,
    loggerRef,
    assetsBaseDirResolver: () async => assetsDir,
  );
  return _Harness(db, caveRepo, loggerRef, sync, currentUser, assetsDir);
}

/// Archive uploads only — every `<name>.zip` upload is followed by a
/// best-effort `<name>.zip.sha256` sidecar upload, which these tests
/// deliberately ignore when counting archives.
Iterable<String> _zipsOnly(Iterable<String> names) =>
    names.where((n) => n.endsWith('.zip'));

/// Drives the controller through [FtpSyncController.progress] and returns the
/// final progress once it reaches a terminal phase and the run has closed:
/// what the run learnt about the server is saved only after its end shows.
/// A run that never ends fails the test with its last progress, rather than
/// hanging the suite.
Future<FtpSyncProgress> _waitForTerminal(FtpSyncController c) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (c.isRunning || c.progress.phase == FtpSyncPhase.idle) {
    if (DateTime.now().isAfter(deadline)) {
      fail('sync run did not end: ${c.progress.phase}');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return c.progress;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('speleoloc_ftp_ctrl_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  // Mock flutter_secure_storage's MethodChannel with an in-memory map so
  // profile-password read/write calls work in unit tests.
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel(
      'plugins.it_nomads.com/flutter_secure_storage',
    );
    final store = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          switch (call.method) {
            case 'write':
              store[args['key'] as String] = args['value'] as String;
              return null;
            case 'read':
              return store[args['key'] as String];
            case 'delete':
              store.remove(args['key'] as String);
              return null;
            case 'readAll':
              return Map<String, String>.from(store);
            case 'deleteAll':
              store.clear();
              return null;
            case 'containsKey':
              return store.containsKey(args['key'] as String);
          }
          return null;
        });

    // Also mock path_provider so the controller's call to
    // getTemporaryDirectory() returns a sandboxed directory.
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async {
          if (call.method == 'getTemporaryDirectory' ||
              call.method == 'getApplicationDocumentsDirectory' ||
              call.method == 'getApplicationSupportDirectory') {
            final d = await Directory.systemTemp.createTemp(
              'speleoloc_ftp_ctrl_pp_',
            );
            return d.path;
          }
          return null;
        });
  });

  // Convenience: build a controller wired to the given harness + transport.
  Future<(FtpSyncController, _FakeTransport)> makeController(
    _Harness h, {
    Map<String, List<int>>? seedFromHarnessExports,
    SyncArchiveService? archiveService,
  }) async {
    final profileRepo = FtpProfileRepository(h.db);
    const profile = FtpProfile(
      profileUuid: 'test-uuid',
      displayName: 'Test',
      protocol: FtpProtocol.ftp,
      host: 'example.com',
      port: 21,
      username: 'u',
      remoteFolder: '/',
    );
    await profileRepo.save(profile, password: 'pw');
    await profileRepo.setDefaultUuid(profile.profileUuid);

    final fake = _FakeTransport(profile);
    if (seedFromHarnessExports != null) {
      seedFromHarnessExports.forEach(fake.publish);
    }
    final controller = FtpSyncController(
      db: h.db,
      profileRepository: profileRepo,
      archiveService: archiveService ?? h.sync,
      currentUserService: h.currentUser,
      transportBuilder: (_) => fake,
    );
    return (controller, fake);
  }

  Future<Set<String>> seenArchives(_Harness h) async {
    final rows = await h.db
        .customSelect(
          'SELECT value FROM configurations WHERE title = ?',
          variables: [const Variable<String>(ConfigKey.ftpSeenArchives)],
        )
        .get();
    if (rows.isEmpty) return {};
    return rows.single.read<String>('value').split('\n').toSet();
  }

  Iterable<String> logLines(FtpSyncProgress p, FtpSyncLogLevel level) =>
      p.log.where((e) => e.level == level).map((e) => e.message);

  test('fails cleanly when no default profile is set', () async {
    final h = await _buildHarness();
    final profileRepo = FtpProfileRepository(h.db);
    final controller = FtpSyncController(
      db: h.db,
      profileRepository: profileRepo,
      archiveService: h.sync,
      currentUserService: h.currentUser,
      transportBuilder: (p) => _FakeTransport(p),
    );
    await controller.startDefault();
    expect(controller.progress.phase, FtpSyncPhase.failed);
    expect(controller.progress.errorMessage, 'no_default_profile');
  });

  test('a run still reporting after its controller was disposed, as a '
      'database swap disposes it, does not throw', () async {
    final h = await _buildHarness();
    final controller = FtpSyncController(
      db: h.db,
      profileRepository: FtpProfileRepository(h.db),
      archiveService: h.sync,
      currentUserService: h.currentUser,
      transportBuilder: (p) => _FakeTransport(p),
    )..dispose();

    await controller.startDefault();

    expect(controller.progress.phase, FtpSyncPhase.failed);
  });

  test('an FTPS profile fails before any connection, pointing to the '
      'profile editor', () async {
    final h = await _buildHarness();
    final profileRepo = FtpProfileRepository(h.db);
    const ftps = FtpProfile(
      profileUuid: 'ftps-uuid',
      displayName: 'Old FTPS',
      protocol: FtpProtocol.ftps,
      host: 'ftps.example.test',
      port: null,
      username: 'u',
      remoteFolder: '/',
    );
    await profileRepo.save(ftps, password: 'pw');
    await profileRepo.setDefaultUuid(ftps.profileUuid);
    final built = <_FakeTransport>[];
    final controller = FtpSyncController(
      db: h.db,
      profileRepository: profileRepo,
      archiveService: h.sync,
      currentUserService: h.currentUser,
      transportBuilder: (p) {
        final t = _FakeTransport(p);
        built.add(t);
        return t;
      },
    );

    await controller.startDefault();
    final end = controller.progress;

    expect(end.phase, FtpSyncPhase.failed);
    expect(end.statusMessage, 'ftp_ftps_unsupported');
    expect(end.errorMessage, 'ftp_ftps_unsupported_sync');
    expect(end.profileName, 'Old FTPS');
    expect(end.failureFixableInSettings, isTrue);
    expect(
      built.fold<int>(0, (n, t) => n + t.connectCalls),
      0,
      reason: 'no transport may connect for an FTPS profile',
    );
  });

  test('a sync asked for while the last run still closes its connection '
      'starts once it has, and the run counts as running until then', () async {
    final h = await _buildHarness();
    await h.caveRepo.addCave('Alpha');
    final profileRepo = FtpProfileRepository(h.db);
    const profile = FtpProfile(
      profileUuid: 'test-uuid',
      displayName: 'Test',
      protocol: FtpProtocol.ftp,
      host: 'example.com',
      port: 21,
      username: 'u',
      remoteFolder: '/',
    );
    await profileRepo.save(profile, password: 'pw');
    await profileRepo.setDefaultUuid(profile.profileUuid);
    final slow = _SlowGoodbyeTransport(profile)..holdGoodbye = true;
    final controller = FtpSyncController(
      db: h.db,
      profileRepository: profileRepo,
      archiveService: h.sync,
      currentUserService: h.currentUser,
      transportBuilder: (_) => slow,
    );
    final running = <bool>[];
    controller.addListener(() => running.add(controller.isRunning));

    final first = controller.startDefault();
    while (controller.progress.isRunning ||
        controller.progress.phase == FtpSyncPhase.idle) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(controller.isRunning, isTrue, reason: 'still saying goodbye');

    final second = controller.startDefault();
    slow
      ..holdGoodbye = false
      ..goodbye.complete();
    await first;
    expect(controller.isRunning, isFalse);
    expect(running.last, isFalse, reason: 'listeners hear the run end');

    await second;
    expect(slow.connectCalls, 2, reason: 'the second sync was not dropped');
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(controller.isRunning, isFalse);
  });

  test('a second start while the first still reads the profile joins the '
      'first run instead of starting another', () async {
    final h = await _buildHarness();
    await h.caveRepo.addCave('Alpha');
    final (controller, fake) = await makeController(h);

    final first = controller.startDefault();
    final second = controller.startDefault();
    await Future.wait([first, second]);
    await _waitForTerminal(controller);

    expect(fake.connectCalls, 1);
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(_zipsOnly(fake.store.keys), hasLength(1));
  });

  test('uploads a fresh archive when the remote is empty', () async {
    final h = await _buildHarness();
    await h.caveRepo.addCave('Alpha');
    final (controller, fake) = await makeController(h);

    await controller.startDefault();
    await _waitForTerminal(controller);

    expect(controller.progress.phase, FtpSyncPhase.completed);
    // Exactly one archive should be on the remote — the one we just
    // uploaded — plus its SHA-256 sidecar.
    final archives = _zipsOnly(fake.store.keys).toList();
    expect(archives, hasLength(1));
    expect(fake.store.containsKey('${archives.single}.sha256'), isTrue);
  });

  test('downloads unseen remote archives and imports them', () async {
    // Peer A produces an archive carrying two caves. Remote archive names
    // must match the strict `speleo_loc_sync_<ts>_<deviceHex>.zip` pattern —
    // suffix-less names are treated as alien files and ignored.
    final a = await _buildHarness();
    await a.caveRepo.addCave('FromPeerA1');
    await a.caveRepo.addCave('FromPeerA2');
    final zipA = await a.sync.exportToZip(
      tempDir.path,
      filenameHint: 'speleo_loc_sync_1000_deadbeef.zip',
    );

    // Peer B starts empty and pulls it.
    final b = await _buildHarness();
    final (controller, fake) = await makeController(
      b,
      seedFromHarnessExports: {
        'speleo_loc_sync_1000_deadbeef.zip': await zipA.readAsBytes(),
        'unrelated.txt': [1, 2, 3],
      },
    );

    await controller.startDefault();
    await _waitForTerminal(controller);

    expect(
      controller.progress.phase,
      FtpSyncPhase.completed,
      reason: controller.progress.log.map((e) => e.message).join('\n'),
    );
    // Both peer caves should now exist locally on B.
    final caves = await b.db.select(b.db.caves).get();
    final names = caves.map((c) => c.title).toList();
    expect(
      names,
      containsAll(<String>['FromPeerA1', 'FromPeerA2']),
      reason: controller.progress.log.map((e) => e.message).join('\n'),
    );
    // B must have uploaded its own archive too, and the non-archive file must
    // still be on the server untouched.
    final bArchives = fake.store.keys
        .where(
          (k) =>
              RegExp(r'^speleo_loc_sync_\d+(?:_[a-f0-9]+)?\.zip$').hasMatch(k),
        )
        .toList();
    expect(bArchives.length, greaterThanOrEqualTo(2));
    expect(fake.store.containsKey('unrelated.txt'), isTrue);
  });

  test('processes archives oldest-first by embedded timestamp', () async {
    // Two valid archives from two DIFFERENT peers (same-device archives are
    // deduped to only the latest snapshot, so cross-archive ordering is
    // only observable across devices), different timestamps.
    final a = await _buildHarness();
    await a.caveRepo.addCave('Cave1');
    final zip1 = await a.sync.exportToZip(
      tempDir.path,
      filenameHint: 'speleo_loc_sync_2000_bbbbbbbb.zip',
    );
    final zip2 = await a.sync.exportToZip(
      tempDir.path,
      filenameHint: 'speleo_loc_sync_1000_aaaaaaaa.zip',
    );

    final b = await _buildHarness();
    final downloadOrder = <String>[];
    final profileRepo = FtpProfileRepository(b.db);
    const profile = FtpProfile(
      profileUuid: 'test-uuid',
      displayName: 'Test',
      protocol: FtpProtocol.ftp,
      host: 'example.com',
      port: 21,
      username: 'u',
      remoteFolder: '/',
    );
    await profileRepo.save(profile, password: 'pw');
    await profileRepo.setDefaultUuid(profile.profileUuid);
    final fake = _FakeTransport(profile);
    fake.publish('speleo_loc_sync_2000_bbbbbbbb.zip', await zip1.readAsBytes());
    fake.publish('speleo_loc_sync_1000_aaaaaaaa.zip', await zip2.readAsBytes());

    // Wrap the fake to record download order.
    final tracking = _OrderTrackingTransport(fake, downloadOrder);

    final controller = FtpSyncController(
      db: b.db,
      profileRepository: profileRepo,
      archiveService: b.sync,
      currentUserService: b.currentUser,
      transportBuilder: (_) => tracking,
    );
    await controller.startDefault();
    await _waitForTerminal(controller);

    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(_zipsOnly(downloadOrder), [
      'speleo_loc_sync_1000_aaaaaaaa.zip',
      'speleo_loc_sync_2000_bbbbbbbb.zip',
    ]);
  });

  test(
    'skips archives previously seen so repeat syncs are idempotent',
    () async {
      final a = await _buildHarness();
      await a.caveRepo.addCave('FromPeer');
      final zip = await a.sync.exportToZip(
        tempDir.path,
        filenameHint: 'speleo_loc_sync_5000_deadbeef.zip',
      );

      final b = await _buildHarness();
      final (c1, fake) = await makeController(
        b,
        seedFromHarnessExports: {
          'speleo_loc_sync_5000_deadbeef.zip': await zip.readAsBytes(),
        },
      );
      await c1.startDefault();
      await _waitForTerminal(c1);
      expect(c1.progress.phase, FtpSyncPhase.completed);

      // Second pass: same remote, but the archive is now in "seen".
      final beforeCaveCount = (await b.db.select(b.db.caves).get()).length;
      // Spin up a second controller sharing the same DB (and therefore the
      // persisted seen set) but a fresh fake that still has the archive.
      final profileRepo = FtpProfileRepository(b.db);
      final c2 = FtpSyncController(
        db: b.db,
        profileRepository: profileRepo,
        archiveService: b.sync,
        currentUserService: b.currentUser,
        transportBuilder: (_) => fake,
      );
      await c2.startDefault();
      await _waitForTerminal(c2);
      expect(c2.progress.phase, FtpSyncPhase.completed);
      // No rows should have been re-imported.
      final afterCaveCount = (await b.db.select(b.db.caves).get()).length;
      expect(afterCaveCount, beforeCaveCount);
    },
  );

  test(
    'pause leaves the run in paused phase; resume reruns to completion',
    () async {
      final a = await _buildHarness();
      await a.caveRepo.addCave('Peer');
      final zip = await a.sync.exportToZip(
        tempDir.path,
        filenameHint: 'speleo_loc_sync_7000_deadbeef.zip',
      );

      final b = await _buildHarness();
      final profileRepo = FtpProfileRepository(b.db);
      const profile = FtpProfile(
        profileUuid: 'test-uuid',
        displayName: 'Test',
        protocol: FtpProtocol.ftp,
        host: 'example.com',
        port: 21,
        username: 'u',
        remoteFolder: '/',
      );
      await profileRepo.save(profile, password: 'pw');
      await profileRepo.setDefaultUuid(profile.profileUuid);

      final inner = _FakeTransport(profile);
      inner.publish(
        'speleo_loc_sync_7000_deadbeef.zip',
        await zip.readAsBytes(),
      );

      // First run: blocking transport that waits inside downloadFile until we
      // release it. We pause while the transport is stuck → controller should
      // surface phase=paused and the blocking download should abort.
      _BlockingTransport? currentBlocking;
      var blockingBuilt = 0;
      late final FtpSyncController controller;
      controller = FtpSyncController(
        db: b.db,
        profileRepository: profileRepo,
        archiveService: b.sync,
        currentUserService: b.currentUser,
        transportBuilder: (_) {
          blockingBuilt++;
          if (blockingBuilt == 1) {
            currentBlocking = _BlockingTransport(inner);
            return currentBlocking!;
          }
          // Second call (resume) uses the plain fake so the run can finish.
          return inner;
        },
      );

      // Kick off the run and wait until the blocking transport is actually
      // sitting inside downloadFile.
      final runFuture = controller.startDefault();
      while (controller.progress.phase != FtpSyncPhase.downloading) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      controller.pause();
      await runFuture;
      expect(
        controller.progress.phase,
        FtpSyncPhase.paused,
        reason: controller.progress.log.map((e) => e.message).join('\n'),
      );

      // Resume: second run uses the non-blocking fake and completes normally.
      await controller.resume();
      await _waitForTerminal(controller);
      expect(
        controller.progress.phase,
        FtpSyncPhase.completed,
        reason: controller.progress.log.map((e) => e.message).join('\n'),
      );
      final caves = await b.db.select(b.db.caves).get();
      expect(caves.map((c) => c.title), contains('Peer'));
    },
  );

  // -------------------------------------------------------------------
  // Decision matrix: upload only when local has unsynced changes,
  // download only when remote has unseen archives, and skip both when
  // neither side has changes.
  // -------------------------------------------------------------------

  test('skips upload when local has no changes since last upload', () async {
    final h = await _buildHarness();
    await h.caveRepo.addCave('Alpha');
    final (controller, fake) = await makeController(h);

    // First sync: localChanged=true (lastUploadAt=null), remote empty →
    // generates + uploads exactly one archive.
    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(_zipsOnly(fake.uploadedNames), hasLength(1));

    // Second sync, no local mutations between runs: should NOT upload.
    fake.uploadedNames.clear();
    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(
      fake.uploadedNames,
      isEmpty,
      reason:
          'Second sync without local changes must not produce a new archive',
    );
    expect(controller.progress.statusMessage, 'ftp_phase_completed_nothing');
  });

  test('every finished run records when the data was last synced, even one '
      'with nothing to transfer', () async {
    final h = await _buildHarness();
    await h.caveRepo.addCave('Alpha');
    final (controller, _) = await makeController(h);
    Future<int?> lastSynced() async => int.tryParse(
      await ConfigurationRepository(
            h.db,
          ).readString(ConfigKey.ftpLastSyncedAt) ??
          '',
    );

    expect(await lastSynced(), isNull);
    await controller.startDefault();
    await _waitForTerminal(controller);
    final first = await lastSynced();
    expect(first, isNotNull);

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(controller.progress.statusMessage, 'ftp_phase_completed_nothing');
    expect(await lastSynced(), greaterThan(first!));
  });

  test('uploads again after a fresh local mutation', () async {
    final h = await _buildHarness();
    await h.caveRepo.addCave('Alpha');
    final (controller, fake) = await makeController(h);

    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(_zipsOnly(fake.uploadedNames), hasLength(1));

    // Touch the DB → change_log gets a new row → next sync must upload.
    fake.uploadedNames.clear();
    // Wait one millisecond so the change_log row is strictly later than
    // the previous lastUploadAt (both are millisecond-precision).
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await h.caveRepo.addCave('Beta');

    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(
      _zipsOnly(fake.uploadedNames),
      hasLength(1),
      reason: 'A local change after lastUploadAt must trigger an upload',
    );
  });

  test('an upload time stored by an older build still counts, and is kept '
      'as JSON from then on', () async {
    final h = await _buildHarness();
    await h.caveRepo.addCave('Alpha');
    final configs = ConfigurationRepository(h.db);
    final (controller, fake) = await makeController(h);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    // No own archive on the server, so the stored time is the reference.
    await configs.writeString(
      ConfigKey.ftpLastUploadAt,
      'other-profile=1\ntest-uuid=${DateTime.now().millisecondsSinceEpoch}',
    );

    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(fake.uploadedNames, isEmpty);

    await Future<void>.delayed(const Duration(milliseconds: 5));
    await h.caveRepo.addCave('Beta');
    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(_zipsOnly(fake.uploadedNames), hasLength(1));
    final stored = jsonDecode(
      (await configs.readString(ConfigKey.ftpLastUploadAt))!,
    );
    expect(stored, containsPair('other-profile', 1));
    expect(stored['test-uuid'], isA<int>());
  });

  group('configuration-only changes', () {
    // Settings writes leave no change_log row; the synced ones must still
    // reach the other devices.
    Future<(FtpSyncController, _FakeTransport, ConfigurationRepository)>
    syncedOnce(_Harness h) async {
      final configs = ConfigurationRepository(h.db);
      await configs.writeString(
        ConfigKey.placeCodeStrategy,
        'global_hierarchical',
        isSynced: true,
      );
      final (controller, fake) = await makeController(h);
      await controller.startDefault();
      await _waitForTerminal(controller);
      expect(_zipsOnly(fake.uploadedNames), hasLength(1));
      fake.uploadedNames.clear();
      // Millisecond timestamps: the next write must land strictly after the
      // archive just uploaded.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return (controller, fake, configs);
    }

    test('a place-code strategy change alone triggers an upload', () async {
      final h = await _buildHarness();
      final (controller, fake, configs) = await syncedOnce(h);

      await configs.writeString(
        ConfigKey.placeCodeStrategy,
        'per_cave_sequential',
        isSynced: true,
      );
      await controller.startDefault();
      await _waitForTerminal(controller);

      expect(controller.progress.phase, FtpSyncPhase.completed);
      expect(_zipsOnly(fake.uploadedNames), hasLength(1));
    });

    test('a device-only setting change does not trigger an upload', () async {
      final h = await _buildHarness();
      final (controller, fake, configs) = await syncedOnce(h);

      await configs.writeString(ConfigKey.tripLogMethod, 'other');
      // A device-only key flagged as synced by an older import still does
      // not travel, so it must not cause an upload either.
      await configs.writeString(ConfigKey.ftpDefaultProfileUuid, 'test-uuid');
      await h.db.customStatement(
        'UPDATE configurations SET is_synced = 1 WHERE title = ?',
        [ConfigKey.ftpDefaultProfileUuid],
      );
      await controller.startDefault();
      await _waitForTerminal(controller);

      expect(controller.progress.phase, FtpSyncPhase.completed);
      expect(fake.uploadedNames, isEmpty);
      expect(controller.progress.statusMessage, 'ftp_phase_completed_nothing');
    });

    test('an unchanged synced setting does not trigger an upload', () async {
      final h = await _buildHarness();
      final (controller, fake, _) = await syncedOnce(h);

      await controller.startDefault();
      await _waitForTerminal(controller);

      expect(controller.progress.phase, FtpSyncPhase.completed);
      expect(fake.uploadedNames, isEmpty);
      expect(controller.progress.statusMessage, 'ftp_phase_completed_nothing');
    });

    test('a setting dated ahead of this clock triggers one upload, not one '
        'per run', () async {
      final h = await _buildHarness();
      final (controller, fake, _) = await syncedOnce(h);
      // As imported from a peer whose clock runs half an hour fast: inside
      // the tolerance, so it counts, but this clock will not pass it soon.
      final ahead = DateTime.now()
          .add(const Duration(minutes: 30))
          .millisecondsSinceEpoch;
      await h.db.customStatement(
        'UPDATE configurations SET updated_at = ? WHERE title = ?',
        [ahead, ConfigKey.placeCodeStrategy],
      );

      await controller.startDefault();
      await _waitForTerminal(controller);
      expect(controller.progress.phase, FtpSyncPhase.completed);
      expect(_zipsOnly(fake.uploadedNames), hasLength(1));
      fake.uploadedNames.clear();

      await controller.startDefault();
      await _waitForTerminal(controller);
      expect(controller.progress.phase, FtpSyncPhase.completed);
      expect(fake.uploadedNames, isEmpty);
      expect(controller.progress.statusMessage, 'ftp_phase_completed_nothing');
    });
  });

  test('downloads only — no re-upload when local is unchanged but remote has '
      'a newer archive', () async {
    // Peer-side harness produces an archive.
    final peer = await _buildHarness();
    await peer.caveRepo.addCave('FromPeer');
    final peerZip = await peer.sync.exportToZip(
      tempDir.path,
      filenameHint: 'speleo_loc_sync_8000_deadbeef.zip',
    );

    // Receiver harness: do an initial empty sync to set lastUploadAt, then
    // place a peer archive on the remote and run again.
    final me = await _buildHarness();
    final (controller, fake) = await makeController(me);

    // First run: no local data, no remote → uploads an empty (state-only)
    // archive because lastUploadAt is null on first run.
    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(_zipsOnly(fake.uploadedNames), hasLength(1));

    // Now seed the remote with a peer archive. No local DB changes since
    // the upload above, so this run must download + import only.
    fake.uploadedNames.clear();
    fake.publish(
      'speleo_loc_sync_8000_deadbeef.zip',
      await peerZip.readAsBytes(),
    );

    await controller.startDefault();
    await _waitForTerminal(controller);
    expect(controller.progress.phase, FtpSyncPhase.completed);
    expect(
      controller.progress.statusMessage,
      'ftp_phase_completed_download_only',
    );
    expect(
      fake.uploadedNames,
      isEmpty,
      reason: 'Pure import-only run must not upload',
    );
    final caves = await me.db.select(me.db.caves).get();
    expect(caves.map((c) => c.title), contains('FromPeer'));
  });

  test(
    'a corrupt latest archive does not permanently strand valid older ones',
    () async {
      final peer = await _buildHarness();
      await peer.caveRepo.addCave('FromPeer');
      final validOld = await peer.sync.exportToZip(
        tempDir.path,
        filenameHint: 'speleo_loc_sync_1000_deadbeef.zip',
      );

      final b = await _buildHarness();
      final (controller, fake) = await makeController(
        b,
        seedFromHarnessExports: {
          'speleo_loc_sync_1000_deadbeef.zip': await validOld.readAsBytes(),
          // Newer archive from the SAME device, but not a valid zip.
          'speleo_loc_sync_2000_deadbeef.zip': <int>[0, 1, 2, 3],
        },
      );

      // Round 1: the corrupt newer archive is the device's latest and fails
      // to import; the valid older one is superseded and must NOT be marked
      // seen (pre-fix it was, permanently).
      await controller.startDefault();
      await _waitForTerminal(controller);
      expect(
        (await b.caveRepo.getCaves()).any((c) => c.title == 'FromPeer'),
        isFalse,
      );

      // The corrupt archive is removed (source device replaced it). The
      // previously-superseded valid archive must now import.
      fake.store.remove('speleo_loc_sync_2000_deadbeef.zip');
      await controller.startDefault();
      await _waitForTerminal(controller);
      expect(
        (await b.caveRepo.getCaves()).any((c) => c.title == 'FromPeer'),
        isTrue,
        reason:
            'the valid older archive should import once the corrupt '
            'latest is gone',
      );
    },
  );

  test(
    'an unseen archive older than its device\'s seen one is never imported',
    () async {
      // A database taken over from another device carries that device's seen
      // set: its own latest upload, but not the half-uploaded archive it
      // left on the server before it.
      final b = await _buildHarness();
      await b.db.customStatement(
        'INSERT INTO configurations (title, value) VALUES (?, ?)',
        [ConfigKey.ftpSeenArchives, 'speleo_loc_sync_2000_deadbeef.zip'],
      );
      final (controller, _) = await makeController(
        b,
        seedFromHarnessExports: {
          'speleo_loc_sync_1000_deadbeef.zip': <int>[0x50, 0x4b, 3, 4, 0],
          'speleo_loc_sync_2000_deadbeef.zip': <int>[0x50, 0x4b, 3, 4, 1],
        },
      );

      await controller.startDefault();
      final end = await _waitForTerminal(controller);

      // Not even downloaded, so not reported as unreadable either.
      expect(end.phase, FtpSyncPhase.completed, reason: '${end.errorMessage}');
      expect(end.warningMessage, isNull);

      // Marked seen, so the next run does not reconsider it either.
      final seen = await b.db
          .customSelect(
            'SELECT value FROM configurations WHERE title = ?',
            variables: [const Variable<String>(ConfigKey.ftpSeenArchives)],
          )
          .getSingle();
      expect(
        seen.read<String>('value').split('\n'),
        contains('speleo_loc_sync_1000_deadbeef.zip'),
      );
    },
  );

  test(
    'an unreadable archive is skipped with a warning, not a failed sync',
    () async {
      final peer = await _buildHarness();
      await peer.caveRepo.addCave('FromPeer');
      final valid = await peer.sync.exportToZip(
        tempDir.path,
        filenameHint: 'speleo_loc_sync_1000_cafebabe.zip',
      );

      final b = await _buildHarness();
      final (_, fake) = await makeController(
        b,
        seedFromHarnessExports: {
          'speleo_loc_sync_1000_cafebabe.zip': await valid.readAsBytes(),
          // Another device's upload, cut off part-way.
          'speleo_loc_sync_2000_deadbeef.zip': <int>[0x50, 0x4b, 3, 4, 0],
        },
      );
      final downloads = <String>[];
      final controller = FtpSyncController(
        db: b.db,
        profileRepository: FtpProfileRepository(b.db),
        archiveService: b.sync,
        currentUserService: b.currentUser,
        transportBuilder: (_) => _OrderTrackingTransport(fake, downloads),
      );

      await controller.startDefault();
      final first = await _waitForTerminal(controller);

      expect(first.phase, FtpSyncPhase.completed, reason: first.errorMessage);
      expect(first.warningMessage, contains('speleo_loc_sync_2000_deadbeef'));
      expect(
        (await b.caveRepo.getCaves()).map((c) => c.title),
        contains('FromPeer'),
        reason: 'the readable archive still imports',
      );

      // Unchanged on the server: not downloaded again.
      downloads.clear();
      await controller.startDefault();
      final second = await _waitForTerminal(controller);
      expect(downloads, isNot(contains('speleo_loc_sync_2000_deadbeef.zip')));
      expect(second.warningMessage, isNull);

      // Its size changed (the upload went on): tried again.
      fake.publish('speleo_loc_sync_2000_deadbeef.zip', <int>[
        0x50, 0x4b, 3, 4, 0, 0, 0, //
      ]);
      await controller.startDefault();
      await _waitForTerminal(controller);
      expect(downloads, contains('speleo_loc_sync_2000_deadbeef.zip'));
    },
  );

  test(
    'publishes the archive only once uploaded, and clears own leftovers',
    () async {
      final b = await _buildHarness();
      final (controller, fake) = await makeController(b);
      final mine = b.currentUser.deviceUuid.value!.toString().replaceAll(
        '-',
        '',
      );
      final ownLeftover = 'speleo_loc_sync_1000_$mine.zip.part';
      final othersUpload =
          'speleo_loc_sync_${DateTime.now().millisecondsSinceEpoch}'
          '_deadbeef.zip.part';
      fake.seed(ownLeftover, <int>[1, 2, 3]);
      fake.seed(othersUpload, <int>[1, 2, 3]);

      await controller.startDefault();
      final end = await _waitForTerminal(controller);

      expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
      final published = _zipsOnly(fake.store.keys).toList();
      expect(published, hasLength(1));
      expect(fake.store.keys, isNot(contains(ownLeftover)));
      expect(fake.store.keys, contains(othersUpload));
      expect(fake.store.keys.where((n) => n.endsWith('.part')), [othersUpload]);
    },
  );

  test('names uploads with the full device id', () async {
    final b = await _buildHarness();
    final (controller, fake) = await makeController(b);
    final mine = b.currentUser.deviceUuid.value!.toString().replaceAll('-', '');

    await controller.startDefault();
    await _waitForTerminal(controller);

    final name = _zipsOnly(fake.uploadedNames).single;
    expect(mine, hasLength(32));
    expect(name, endsWith('_$mine.zip'));
  });

  test('an old short-id archive groups with its device\'s full id', () async {
    final peer = await _buildHarness();
    await peer.caveRepo.addCave('FromPeer');
    const full = '0123456789abcdef0123456789abcdef';
    final valid = await peer.sync.exportToZip(
      tempDir.path,
      filenameHint: 'speleo_loc_sync_2000_$full.zip',
    );

    final b = await _buildHarness();
    final (controller, _) = await makeController(
      b,
      seedFromHarnessExports: {
        // Written by the same device before it switched to full ids, and
        // unreadable: it must be treated as superseded, not imported.
        'speleo_loc_sync_1000_01234567.zip': <int>[0x50, 0x4b, 3, 4, 0],
        'speleo_loc_sync_2000_$full.zip': await valid.readAsBytes(),
      },
    );

    await controller.startDefault();
    final end = await _waitForTerminal(controller);

    expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
    expect(end.warningMessage, isNull);
    expect(
      (await b.caveRepo.getCaves()).map((c) => c.title),
      contains('FromPeer'),
    );
  });

  test('two devices sharing the first 8 digits stay apart', () async {
    final one = await _buildHarness();
    await one.caveRepo.addCave('FromOne');
    final two = await _buildHarness();
    await two.caveRepo.addCave('FromTwo');
    final oneZip = await one.sync.exportToZip(
      tempDir.path,
      filenameHint: 'speleo_loc_sync_1000_01234567aaaaaaaaaaaaaaaaaaaaaaaa.zip',
    );
    final twoZip = await two.sync.exportToZip(
      tempDir.path,
      filenameHint: 'speleo_loc_sync_2000_01234567bbbbbbbbbbbbbbbbbbbbbbbb.zip',
    );

    final b = await _buildHarness();
    final (controller, _) = await makeController(
      b,
      seedFromHarnessExports: {
        'speleo_loc_sync_1000_01234567aaaaaaaaaaaaaaaaaaaaaaaa.zip':
            await oneZip.readAsBytes(),
        'speleo_loc_sync_2000_01234567bbbbbbbbbbbbbbbbbbbbbbbb.zip':
            await twoZip.readAsBytes(),
      },
    );

    await controller.startDefault();
    await _waitForTerminal(controller);

    final titles = (await b.caveRepo.getCaves()).map((c) => c.title);
    expect(titles, containsAll(['FromOne', 'FromTwo']));
  });

  test(
    'an archive without its checksum file is skipped, not imported',
    () async {
      final peer = await _buildHarness();
      await peer.caveRepo.addCave('Verified');
      final older = await peer.sync.exportToZip(
        tempDir.path,
        filenameHint: 'speleo_loc_sync_1000_deadbeef.zip',
      );
      await peer.caveRepo.addCave('Unverified');
      final newer = await peer.sync.exportToZip(
        tempDir.path,
        filenameHint: 'speleo_loc_sync_2000_deadbeef.zip',
      );

      final b = await _buildHarness();
      final (controller, fake) = await makeController(
        b,
        seedFromHarnessExports: {
          'speleo_loc_sync_1000_deadbeef.zip': await older.readAsBytes(),
        },
      );
      // A complete, valid archive — but its sidecar never arrived.
      fake.seed('speleo_loc_sync_2000_deadbeef.zip', await newer.readAsBytes());

      await controller.startDefault();
      final end = await _waitForTerminal(controller);

      expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
      expect(end.warningMessage, contains('speleo_loc_sync_2000_deadbeef'));
      final titles = (await b.caveRepo.getCaves()).map((c) => c.title);
      expect(titles, contains('Verified'), reason: 'the checked older one');
      expect(titles, isNot(contains('Unverified')));
    },
  );

  test('uploads the checksum file before the archive appears', () async {
    final b = await _buildHarness();
    final (controller, fake) = await makeController(b);
    final mine = b.currentUser.deviceUuid.value!.toString().replaceAll('-', '');
    // A sidecar an earlier, cut-off upload of ours left without its archive.
    final orphan = 'speleo_loc_sync_1000_$mine.zip.sha256';
    fake.seed(orphan, utf8.encode('${'0' * 64}\n'));

    await controller.startDefault();
    final end = await _waitForTerminal(controller);

    expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
    final zip = _zipsOnly(fake.uploadedNames).single;
    expect(fake.uploadedNames, ['$zip.sha256', zip]);
    expect(fake.store.keys, isNot(contains(orphan)));
  });

  test(
    'sha256 sidecars inherit their base archive timestamp (seen-set trim)',
    () async {
      final h = await _buildHarness();
      final controller = FtpSyncController(
        db: h.db,
        profileRepository: FtpProfileRepository(h.db),
        archiveService: h.sync,
        currentUserService: h.currentUser,
        transportBuilder: (p) => _FakeTransport(p),
      );
      const zip = 'speleo_loc_sync_1700000000000_aabbccdd.zip';
      expect(controller.timestampOfArchiveName(zip), 1700000000000);
      // Sidecars must sort WITH their archive, not as timestamp 0 — the
      // 500-entry seen-set trim used to evict every sidecar first, causing
      // re-downloads on each later sync.
      expect(controller.timestampOfArchiveName('$zip.sha256'), 1700000000000);
      expect(controller.timestampOfArchiveName('garbage.txt'), 0);
    },
  );

  group('import report', () {
    const peerArchive = 'speleo_loc_sync_1000_deadbeef.zip';

    test('every import warning reaches the log, and the run says so', () async {
      final h = await _buildHarness();
      final service = _ScriptedArchiveService(
        h.db,
        h.logger,
        (_) async =>
            _report(warnings: [for (var i = 0; i < 30; i++) 'row $i skipped']),
      );
      final (controller, fake) = await makeController(
        h,
        archiveService: service,
      );
      fake.publish(peerArchive, [1, 2, 3]);

      await controller.startDefault();
      final end = await _waitForTerminal(controller);

      expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
      final warnings = logLines(end, FtpSyncLogLevel.warning).toList();
      expect(warnings, contains(contains('row 0 skipped')));
      expect(warnings, contains(contains('row 19 skipped')));
      expect(warnings, isNot(contains(contains('row 20 skipped'))));
      expect(warnings, contains(contains('10 more')));
      expect(end.log.last.message, contains('30 import warning(s)'));
      expect(end.warningMessage, isNull);
      expect(await seenArchives(h), contains(peerArchive));
    });

    test('an archive whose files could not be written stays unseen', () async {
      final h = await _buildHarness();
      final service = _ScriptedArchiveService(
        h.db,
        h.logger,
        (_) async => _report(
          filesFailed: 3,
          warnings: ['asset extraction failed: disk full'],
        ),
      );
      final (controller, fake) = await makeController(
        h,
        archiveService: service,
      );
      fake.publish(peerArchive, [1, 2, 3]);

      await controller.startDefault();
      final first = await _waitForTerminal(controller);

      expect(first.phase, FtpSyncPhase.failed);
      expect(first.errorMessage, contains(peerArchive));
      expect(
        logLines(first, FtpSyncLogLevel.error),
        contains(contains('3 file(s)')),
      );
      expect(await seenArchives(h), isNot(contains(peerArchive)));

      // Space was freed: the next run imports it again and completes.
      service.onImport = (_) async => _report();
      await controller.startDefault();
      final second = await _waitForTerminal(controller);
      expect(service.imported, [peerArchive, peerArchive]);
      expect(second.phase, FtpSyncPhase.completed, reason: second.errorMessage);
      expect(await seenArchives(h), contains(peerArchive));
    });

    test('an archive whose files fail again waits a few runs, and the log '
        'says why', () async {
      final h = await _buildHarness();
      final service = _ScriptedArchiveService(
        h.db,
        h.logger,
        (_) async => _report(
          filesFailed: 1,
          warnings: ['asset extraction failed: file name too long'],
        ),
      );
      final (controller, fake) = await makeController(
        h,
        archiveService: service,
      );
      fake.publish(peerArchive, [1, 2, 3]);

      for (var run = 0; run < 2; run++) {
        await controller.startDefault();
        final failed = await _waitForTerminal(controller);
        expect(failed.phase, FtpSyncPhase.failed, reason: 'run $run');
      }
      expect(service.imported, [peerArchive, peerArchive]);

      for (
        var run = 0;
        run < FtpArchiveDeferrals.failedImportSkippedRuns;
        run++
      ) {
        await controller.startDefault();
        final held = await _waitForTerminal(controller);
        expect(held.phase, FtpSyncPhase.completed, reason: 'run $run');
        expect(held.warningMessage, contains(peerArchive));
        expect(
          logLines(held, FtpSyncLogLevel.warning),
          contains(contains('could not be written')),
        );
      }
      expect(service.imported, hasLength(2), reason: 'skipped meanwhile');
      expect(await seenArchives(h), isNot(contains(peerArchive)));

      await controller.startDefault();
      await _waitForTerminal(controller);
      expect(service.imported, hasLength(3), reason: 'tried again after');
    });
  });

  group('unimportable archives', () {
    const peerArchive = 'speleo_loc_sync_1000_deadbeef.zip';

    /// A controller over [service] whose downloads are recorded, and whose
    /// app version a test can change between runs.
    Future<(FtpSyncController, _FakeTransport, List<String>)> build(
      _Harness h,
      SyncArchiveService service,
      String Function() appVersion,
    ) async {
      final (_, fake) = await makeController(h);
      final downloads = <String>[];
      final controller = FtpSyncController(
        db: h.db,
        profileRepository: FtpProfileRepository(h.db),
        archiveService: service,
        currentUserService: h.currentUser,
        transportBuilder: (_) => _OrderTrackingTransport(fake, downloads),
        appVersionReader: () async => appVersion(),
      );
      return (controller, fake, downloads);
    }

    test(
      'an archive from a newer app is downloaded once per app version',
      () async {
        final h = await _buildHarness();
        final service = _ScriptedArchiveService(
          h.db,
          h.logger,
          (_) async => throw const SyncArchiveSchemaMismatchException(
            archiveSchemaVersion: 99,
            localSchemaVersion: 36,
            archiveAppVersion: '9.0.0',
            archiveAppBuildNumber: null,
            tooNew: true,
          ),
        );
        var version = '1.0.0+1';
        final (controller, fake, downloads) = await build(
          h,
          service,
          () => version,
        );
        fake.publish(peerArchive, [1, 2, 3]);

        await controller.startDefault();
        final first = await _waitForTerminal(controller);
        expect(downloads, [peerArchive, '$peerArchive.sha256']);
        expect(first.warningMessage, contains('v9.0.0'));

        downloads.clear();
        await controller.startDefault();
        final second = await _waitForTerminal(controller);
        expect(downloads, isEmpty, reason: 'same app: not downloaded again');
        expect(second.phase, FtpSyncPhase.completed);
        expect(second.warningMessage, contains(peerArchive));
        expect(
          logLines(second, FtpSyncLogLevel.warning),
          contains(contains('tried again once this app is updated')),
        );

        version = '1.1.0+2';
        await controller.startDefault();
        await _waitForTerminal(controller);
        expect(downloads, contains(peerArchive), reason: 'updated app retries');
        expect(await seenArchives(h), isNot(contains(peerArchive)));
      },
    );

    test(
      'a failed import waits a few runs, or until the file changes',
      () async {
        final h = await _buildHarness();
        final service = _ScriptedArchiveService(
          h.db,
          h.logger,
          (_) async => throw StateError('FOREIGN KEY constraint failed'),
        );
        final (controller, fake, downloads) = await build(
          h,
          service,
          () => '1.0.0+1',
        );
        fake.publish(peerArchive, [1, 2, 3]);

        await controller.startDefault();
        final first = await _waitForTerminal(controller);
        expect(first.phase, FtpSyncPhase.failed);
        expect(service.imported, [peerArchive]);

        for (
          var run = 0;
          run < FtpArchiveDeferrals.failedImportSkippedRuns;
          run++
        ) {
          await controller.startDefault();
          final held = await _waitForTerminal(controller);
          expect(held.phase, FtpSyncPhase.completed, reason: 'run $run');
          expect(held.warningMessage, contains(peerArchive));
        }
        expect(service.imported, [peerArchive], reason: 'skipped meanwhile');

        await controller.startDefault();
        await _waitForTerminal(controller);
        expect(service.imported, [peerArchive, peerArchive]);

        // Failed again, and now the device re-uploads it: tried at once.
        downloads.clear();
        fake.publish(peerArchive, [1, 2, 3, 4]);
        service.onImport = (_) async => _report();
        await controller.startDefault();
        final fixed = await _waitForTerminal(controller);
        expect(downloads, contains(peerArchive));
        expect(fixed.phase, FtpSyncPhase.completed, reason: fixed.errorMessage);
        expect(await seenArchives(h), contains(peerArchive));
      },
    );
  });

  group('wrong clocks', () {
    // Far enough ahead to be a wrong clock, not drift between phones.
    final future = DateTime.now()
        .add(const Duration(days: 5 * 365))
        .millisecondsSinceEpoch;
    final recent = DateTime.now()
        .subtract(const Duration(minutes: 5))
        .millisecondsSinceEpoch;

    String ownId(_Harness h) =>
        h.currentUser.deviceUuid.value!.toString().replaceAll('-', '');

    test(
      'a future-dated archive does not hide its device\'s later one',
      () async {
        final peer = await _buildHarness();
        await peer.caveRepo.addCave('Made after the clock was fixed');
        final later = await peer.sync.exportToZip(
          tempDir.path,
          filenameHint: 'later.zip',
        );
        final b = await _buildHarness();
        final futureName = 'speleo_loc_sync_${future}_deadbeef.zip';
        // The peer's wrong-clock archive was imported by an earlier run.
        await b.db.customStatement(
          'INSERT INTO configurations (title, value) VALUES (?, ?)',
          [ConfigKey.ftpSeenArchives, futureName],
        );
        final (controller, fake) = await makeController(b);
        fake.publish(futureName, [1, 2, 3]);
        fake.publish(
          'speleo_loc_sync_${recent}_deadbeef.zip',
          await later.readAsBytes(),
        );

        await controller.startDefault();
        final end = await _waitForTerminal(controller);

        expect(
          (await b.caveRepo.getCaves()).map((c) => c.title),
          contains('Made after the clock was fixed'),
          reason: end.log.map((e) => e.message).join('\n'),
        );
        expect(end.warningMessage, contains("dated after this device's clock"));
      },
    );

    test(
      'an own future-dated archive is replaced, then uploads stop',
      () async {
        final h = await _buildHarness();
        await h.caveRepo.addCave('Alpha');
        final (controller, fake) = await makeController(h);
        final futureName = 'speleo_loc_sync_${future}_${ownId(h)}.zip';
        fake.publish(futureName, [1, 2, 3]);
        await h.db.customStatement(
          'INSERT INTO configurations (title, value) VALUES (?, ?)',
          [ConfigKey.ftpSeenArchives, futureName],
        );

        await controller.startDefault();
        final first = await _waitForTerminal(controller);

        expect(first.phase, FtpSyncPhase.completed, reason: first.errorMessage);
        expect(_zipsOnly(fake.uploadedNames), hasLength(1));
        expect(fake.store.keys, isNot(contains(futureName)));
        expect(fake.store.keys, isNot(contains('$futureName.sha256')));

        fake.uploadedNames.clear();
        await controller.startDefault();
        await _waitForTerminal(controller);
        expect(fake.uploadedNames, isEmpty, reason: 'nothing new to send');
      },
    );

    test(
      'changes dated ahead of the clock upload once, not every run',
      () async {
        final h = await _buildHarness();
        await h.caveRepo.addCave('Alpha');
        final (controller, fake) = await makeController(h);
        await controller.startDefault();
        await _waitForTerminal(controller);
        expect(_zipsOnly(fake.uploadedNames), hasLength(1));

        // An edit made while this phone's clock ran years ahead.
        final caveUuid = (await h.caveRepo.getCaves()).single.uuid;
        await h.db
            .into(h.db.changeLog)
            .insert(
              ChangeLogCompanion.insert(
                uuid: Uuid.v7(),
                entityTable: 'caves',
                entityUuid: caveUuid,
                changeType: ChangeType.update,
                changedAt: future,
                deviceUuid: Value(h.currentUser.deviceUuid.value),
              ),
            );

        fake.uploadedNames.clear();
        await controller.startDefault();
        final second = await _waitForTerminal(controller);
        expect(_zipsOnly(fake.uploadedNames), hasLength(1));
        expect(second.warningMessage, contains('dated after its clock'));

        fake.uploadedNames.clear();
        await controller.startDefault();
        await _waitForTerminal(controller);
        expect(fake.uploadedNames, isEmpty);
      },
    );
  });

  group('incoming deletions', () {
    const peerArchive = 'speleo_loc_sync_1000_deadbeef.zip';

    /// Waits for the run [c] was just told to start to ask its question.
    Future<FtpSyncProgress> waitForQuestion(FtpSyncController c) async {
      while (!c.progress.isRunning) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      while (c.progress.phase != FtpSyncPhase.awaitingConfirmation) {
        if (!c.progress.isRunning && c.progress.phase != FtpSyncPhase.idle) {
          fail('the run ended without asking: ${c.progress.phase}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      return c.progress;
    }

    Future<(FtpSyncController, _FakeTransport, _ScriptedArchiveService)> build(
      _Harness h,
    ) async {
      final service =
          _ScriptedArchiveService(
              h.db,
              h.logger,
              (_) async => _report(deletes: 2),
            )
            ..onHeldBackImport = (_) async =>
                throw SyncImportHasDeletionsException(_report(deletes: 2));
      final (controller, fake) = await makeController(
        h,
        archiveService: service,
      );
      fake.publish(peerArchive, [1, 2, 3]);
      return (controller, fake, service);
    }

    test('a one-tap sync asks before applying them, then imports', () async {
      final h = await _buildHarness();
      final (controller, fake, service) = await build(h);

      unawaited(controller.startDefault());
      final asking = await waitForQuestion(controller);

      expect(asking.pendingDeletions?.archiveName, peerArchive);
      expect(asking.pendingDeletions?.deletes, 2);
      expect(service.heldBack, [true], reason: 'nothing applied yet');

      controller.applyPendingDeletions();
      final end = await _waitForTerminal(controller);

      expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
      expect(end.pendingDeletions, isNull);
      expect(service.heldBack, [true, false]);
      expect(await seenArchives(h), contains(peerArchive));
      expect(fake.connectCalls, 2, reason: 'reconnects after the wait');
    });

    test(
      'keeping the records imports nothing and asks again next time',
      () async {
        final h = await _buildHarness();
        final (controller, _, service) = await build(h);

        unawaited(controller.startDefault());
        await waitForQuestion(controller);
        controller.skipPendingDeletions();
        final end = await _waitForTerminal(controller);

        expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
        expect(end.warningMessage, contains(peerArchive));
        expect(service.heldBack, [true]);
        expect(await seenArchives(h), isNot(contains(peerArchive)));

        unawaited(controller.startDefault());
        await waitForQuestion(controller);
        controller.cancel();
        expect(
          (await _waitForTerminal(controller)).phase,
          FtpSyncPhase.cancelled,
        );
      },
    );

    Future<void> expectLeftAside(
      _Harness h,
      FtpSyncProgress end,
      _ScriptedArchiveService service,
    ) async {
      expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
      expect(end.pendingDeletions, isNull);
      expect(end.warningMessage, contains(peerArchive));
      expect(
        logLines(end, FtpSyncLogLevel.warning),
        contains(contains('not answered')),
      );
      expect(service.heldBack, [true], reason: 'nothing deleted');
      expect(await seenArchives(h), isNot(contains(peerArchive)));
    }

    test('a question left on screen is taken as not now, and the run '
        'finishes', () async {
      final h = await _buildHarness();
      final (controller, _, service) = await build(h);

      unawaited(controller.startDefault());
      await waitForQuestion(controller);
      controller.leavePendingDeletionsUnanswered();

      await expectLeftAside(h, await _waitForTerminal(controller), service);
    });

    test('a question pending when the app goes to the background is taken '
        'as not now, and the run finishes', () async {
      final h = await _buildHarness();
      final (controller, _, service) = await build(h);

      unawaited(controller.startDefault());
      await waitForQuestion(controller);
      controller.setAttended(false);

      await expectLeftAside(h, await _waitForTerminal(controller), service);
    });

    test('while the app is in the background, no question is asked', () async {
      final h = await _buildHarness();
      final (controller, _, service) = await build(h);
      controller.setAttended(false);

      await controller.startDefault();
      await expectLeftAside(h, await _waitForTerminal(controller), service);

      // Back in front, the next sync asks again.
      controller.setAttended(true);
      unawaited(controller.startDefault());
      await waitForQuestion(controller);
      controller.applyPendingDeletions();
      expect(
        (await _waitForTerminal(controller)).phase,
        FtpSyncPhase.completed,
      );
    });
  });

  group('SFTP host key', () {
    const sftpProfile = FtpProfile(
      profileUuid: 'sftp-uuid',
      displayName: 'Test SFTP',
      protocol: FtpProtocol.sftp,
      host: 'sftp.example.test',
      port: 22,
      username: 'u',
      remoteFolder: '/',
    );
    SftpHostKey keyWith(String fingerprint) => SftpHostKey(
      host: 'sftp.example.test',
      port: 22,
      keyType: 'ssh-ed25519',
      fingerprint: fingerprint,
      recordedAt: DateTime.now(),
    );
    const trustedFp = 'SHA256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const otherFp = 'SHA256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

    Future<FtpProfileRepository> saveDefault(_Harness h) async {
      final repo = FtpProfileRepository(h.db);
      await repo.save(sftpProfile, password: 'pw');
      await repo.setDefaultUuid(sftpProfile.profileUuid);
      return repo;
    }

    test('a changed key fails the sync, naming both fingerprints', () async {
      final h = await _buildHarness();
      final repo = await saveDefault(h);
      final transport = _ChangedHostKeyTransport(
        sftpProfile,
        keyWith(trustedFp),
        keyWith(otherFp),
      );
      final controller = FtpSyncController(
        db: h.db,
        profileRepository: repo,
        archiveService: h.sync,
        currentUserService: h.currentUser,
        transportBuilder: (_) => transport,
      );

      await controller.startDefault();
      final end = await _waitForTerminal(controller);

      expect(end.phase, FtpSyncPhase.failed);
      expect(end.statusMessage, 'ftp_host_key_changed');
      expect(end.failureFixableInSettings, isTrue);
      expect(end.errorMessage, contains(trustedFp));
      expect(end.errorMessage, contains(otherFp));
      final logText = end.log.map((e) => e.message).join('\n');
      expect(logText, contains(trustedFp));
      expect(logText, contains(otherFp));
      expect(transport.uploadedNames, isEmpty);
    });

    test('a key trusted on first use is reported in the log', () async {
      final h = await _buildHarness();
      final repo = await saveDefault(h);
      final hostKeys = FtpHostKeyStore();
      await hostKeys.forget(sftpProfile.profileUuid);
      final controller = FtpSyncController(
        db: h.db,
        profileRepository: repo,
        archiveService: h.sync,
        currentUserService: h.currentUser,
        hostKeyStore: hostKeys,
        transportBuilder: (p) => _FirstUseSftpTransport(p, hostKeys, trustedFp),
      );

      await controller.startDefault();
      final end = await _waitForTerminal(controller);

      expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
      final firstUse = end.log.where(
        (e) => e.message.contains('trusted its host key'),
      );
      expect(firstUse.single.message, contains(trustedFp));
      expect(firstUse.single.message, contains('sftp.example.test:22'));
    });

    test('an already trusted key is not reported again', () async {
      final h = await _buildHarness();
      final repo = await saveDefault(h);
      final hostKeys = FtpHostKeyStore();
      await hostKeys.write(
        sftpProfile.profileUuid,
        SftpHostKey(
          host: 'sftp.example.test',
          port: 22,
          keyType: 'ssh-ed25519',
          fingerprint: trustedFp,
          recordedAt: DateTime.utc(2026, 1, 1),
        ),
      );
      final controller = FtpSyncController(
        db: h.db,
        profileRepository: repo,
        archiveService: h.sync,
        currentUserService: h.currentUser,
        hostKeyStore: hostKeys,
        transportBuilder: (p) => _FakeTransport(p),
      );

      await controller.startDefault();
      final end = await _waitForTerminal(controller);

      expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
      expect(
        end.log.where((e) => e.message.contains('trusted its host key')),
        isEmpty,
      );
    });
  });
}
