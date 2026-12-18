import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/ftp_sync_progress_page.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_controller.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_progress.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';

import '../support/fake_ftp_folder.dart';
import '../support/ftp_sync_peer.dart';
import '../support/sync_device.dart';

const _report = SyncImportReport(
  rowsInserted: 1,
  rowsUpdated: 0,
  rowsSkipped: 0,
  deletesApplied: 2,
  changeLogMerged: 0,
  filesCopied: 0,
  filesSkipped: 0,
  warnings: <String>[],
);

/// An archive that would delete records here, without one being read.
class _DeletingArchiveService extends SyncArchiveService {
  _DeletingArchiveService(super.db, super.logger);

  final List<bool> heldBack = <bool>[];

  @override
  Future<SyncImportReport> importFromZip(
    String zipPath, {
    ConflictResolver? conflictResolver,
    bool holdBackDeletions = false,
  }) async {
    heldBack.add(holdBackDeletions);
    if (holdBackDeletions) {
      throw const SyncImportHasDeletionsException(_report);
    }
    return _report;
  }
}

/// Leaving the progress page while the run asks about deletions answers
/// "not now", and leaving it is not an error.
void main() {
  setUpAll(installFtpSyncPlatformFakes);

  testWidgets('leaving the page with the deletion question open finishes '
      'the run as not now', (tester) async {
    const peerArchive = 'speleo_loc_sync_1000_deadbeef.zip';
    final folder = FakeFtpFolder()..publish(peerArchive, <int>[1, 2, 3]);
    late SyncTestDevice device;
    late _DeletingArchiveService archives;
    late FtpSyncController controller;
    await tester.runAsync(() async {
      device = await SyncTestDevice.create();
      archives = _DeletingArchiveService(device.db, device.logger);
      final profiles = FtpProfileRepository(device.db);
      await profiles.save(fakeFtpProfile, password: 'invented');
      await profiles.setDefaultUuid(fakeFtpProfile.profileUuid);
    });
    addTearDown(() => tester.runAsync(device.dispose));
    controller = FtpSyncController(
      db: device.db,
      profileRepository: FtpProfileRepository(device.db),
      archiveService: archives,
      currentUserService: device.currentUser,
      transportBuilder: folder.transport,
      appVersionReader: () async => '1.0.0+1',
    );
    // The provider owns the controller and disposes it with the container.
    final container = ProviderContainer(
      overrides: <Override>[
        ftpSyncControllerProvider.overrideWith((ref) => controller),
      ],
    );
    addTearDown(container.dispose);

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: navigator,
          home: const Scaffold(body: SizedBox()),
        ),
      ),
    );
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const FtpSyncProgressPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      unawaited(controller.startDefault());
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (controller.progress.pendingDeletions == null) {
        if (DateTime.now().isAfter(deadline)) {
          fail('the run never asked: ${controller.progress.phase}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pump();
    expect(find.byType(FtpSyncProgressPage), findsOneWidget);

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(FtpSyncProgressPage), findsNothing);

    late FtpSyncProgress end;
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (controller.progress.isRunning) {
        if (DateTime.now().isAfter(deadline)) {
          fail('the run did not end: ${controller.progress.phase}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      end = controller.progress;
    });

    expect(end.phase, FtpSyncPhase.completed, reason: end.errorMessage);
    expect(end.pendingDeletions, isNull);
    expect(
      end.log
          .where((e) => e.level == FtpSyncLogLevel.warning)
          .map((e) => e.message),
      contains(contains('not answered')),
    );
    expect(archives.heldBack, <bool>[true], reason: 'nothing deleted');
  });
}
