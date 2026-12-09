import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_progress.dart';

import '../support/fake_ftp_folder.dart';
import '../support/ftp_sync_peer.dart';
import '../support/sync_device.dart';

/// Every sync run reaches an end the user can act on, whatever goes wrong
/// on the way: a run stuck in a running phase blocks later syncs and
/// database restores until the app is killed.
void main() {
  late Directory workspaces;
  setUpAll(() async => workspaces = await installFtpSyncPlatformFakes());

  late FakeFtpFolder folder;
  late FtpSyncPeer peer;

  setUp(() async {
    folder = FakeFtpFolder();
    final device = await SyncTestDevice.create();
    addTearDown(device.dispose);
    peer = await FtpSyncPeer.join(device, folder);
  });

  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  TestDefaultBinaryMessenger messenger() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test('a scratch folder that cannot be made fails the run, and the next '
      'one starts', () async {
    messenger().setMockMethodCallHandler(
      pathProvider,
      (call) async => throw PlatformException(code: 'no-temp-dir'),
    );
    final end = await peer.sync().timeout(const Duration(seconds: 10));

    expect(end.phase, FtpSyncPhase.failed);
    expect(peer.controller.isRunning, isFalse);

    messenger().setMockMethodCallHandler(
      pathProvider,
      (call) async =>
          call.method == 'getTemporaryDirectory' ? workspaces.path : null,
    );
    await peer.device.caves.addCave('Invented Cave');
    expect((await peer.sync()).phase, FtpSyncPhase.completed);
    expect(folder.archives, hasLength(1));
  });

  test(
    'stop on a paused run cancels it, which brings back the start button',
    () async {
      final listing = Completer<void>();
      folder.hold = (step, _) =>
          step == FtpFolderStep.list ? listing.future : null;
      final run = peer.controller.startDefault();
      while (peer.controller.progress.phase != FtpSyncPhase.listing) {
        await tick();
      }
      peer.controller.pause();
      listing.complete();
      await run;
      expect(peer.controller.progress.phase, FtpSyncPhase.paused);

      peer.controller.cancel();

      expect(peer.controller.progress.phase, FtpSyncPhase.cancelled);
      folder.hold = null;
      expect((await peer.sync()).phase, FtpSyncPhase.completed);
    },
  );

  test('cancel while the connection hangs ends the run and drops the '
      'connection', () async {
    folder.hold = (step, _) =>
        step == FtpFolderStep.connect ? Completer<void>().future : null;
    final run = peer.controller.startDefault();
    await tick();
    expect(peer.controller.progress.phase, FtpSyncPhase.connecting);

    peer.controller.cancel();
    await run.timeout(const Duration(seconds: 5));

    expect(peer.controller.progress.phase, FtpSyncPhase.cancelled);
    expect(folder.disconnects, greaterThan(0));
    folder.hold = null;
    expect((await peer.sync()).phase, FtpSyncPhase.completed);
  });

  test('pause while a download hangs pauses the run', () async {
    await publishFrom(folder);
    folder.hold = (step, _) =>
        step == FtpFolderStep.download ? Completer<void>().future : null;
    final run = peer.controller.startDefault();
    while (peer.controller.progress.phase != FtpSyncPhase.downloading) {
      await tick();
    }

    peer.controller.pause();
    await run.timeout(const Duration(seconds: 5));

    expect(peer.controller.progress.phase, FtpSyncPhase.paused);
    expect(folder.disconnects, greaterThan(0));
  });

  test('a download that goes silent fails the run as a lost connection, '
      'and the next run imports the archive', () async {
    final silent = await FtpSyncPeer.join(
      peer.device,
      folder,
      silenceLimit: const Duration(milliseconds: 200),
    );
    await publishFrom(folder);
    final stalled = Completer<void>();
    folder.hold = (step, _) =>
        step == FtpFolderStep.download ? stalled.future : null;

    final end = await silent.sync().timeout(const Duration(seconds: 5));

    expect(end.phase, FtpSyncPhase.failed);
    expect(end.statusMessage, 'ftp_connection_lost');
    expect(end.errorMessage, isNotEmpty);
    expect(folder.disconnects, greaterThan(0));

    folder.hold = null;
    expect((await silent.sync()).phase, FtpSyncPhase.completed);
    expect(
      [for (final c in await peer.device.caves.getCaves()) c.title],
      ['Invented Cave Elsewhere'],
    );
  });
}

/// Publishes, from another invented device, one archive holding a cave.
Future<void> publishFrom(FakeFtpFolder folder) async {
  final other = await SyncTestDevice.create();
  addTearDown(other.dispose);
  final sender = await FtpSyncPeer.join(other, folder);
  await other.caves.addCave('Invented Cave Elsewhere');
  await syncRound([sender]);
}
