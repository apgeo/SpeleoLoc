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
}
