import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/ftp_sync_progress_page.dart';
import 'package:speleoloc/screens/settings/ftp_sync_settings_page.dart';
import 'package:speleoloc/services/protected_caves/protection_marks_coverage.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/ftp/ftp_protected_caves_consent.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_progress.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/ftp_sync_drawer_card.dart';

import '../support/fake_ftp_folder.dart';
import '../support/ftp_sync_peer.dart';
import '../support/protection_marks.dart';
import '../support/pump_app.dart';
import '../support/sync_device.dart';
import '../support/toast_host.dart';

/// What a caver sees of the question whether protected caves may be sent to
/// an FTP server. The cave is invented and no server is contacted.
void main() {
  late SyncTestDevice phone;
  late FtpSyncPeer peer;
  late FakeFtpFolder folder;
  late ProviderContainer container;
  late FtpProtectedCavesConsent consent;
  late Uuid cave;

  String t(String key) => LocServ.inst.t(key);

  setUpAll(() async {
    await installFtpSyncPlatformFakes();
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  Future<void> prepare(
    WidgetTester tester, {
    required bool guarded,
    bool marksMissing = false,
  }) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      folder = FakeFtpFolder();
      phone = await SyncTestDevice.create();
      peer = await FtpSyncPeer.join(phone, folder);
      cave = await phone.caves.addCave('Invented cave');
      if (guarded) await markProtection(phone.db, cave);
      if (marksMissing) await leaveMarksMissing(phone.db, cave);
    });
    consent = FtpProtectedCavesConsent(phone.db);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(phone.db),
        ftpProfileRepositoryProvider.overrideWithValue(
          FtpProfileRepository(phone.db),
        ),
        // The peer disposes its controller itself, so the container, which
        // would do it again, is left alone.
        ftpSyncControllerProvider.overrideWith((ref) => peer.controller),
      ],
    );
    initRootContainer(container);
    addTearDown(() => tester.runAsync(phone.dispose));
  }

  Future<void> saveProfile(WidgetTester tester) async {
    await tester.tap(find.text(fakeFtpProfile.displayName));
    await settleWithRealTime(tester, rounds: 10);
    await tester.tap(find.byIcon(Icons.save).first);
    await settleWithRealTime(tester, rounds: 20);
  }

  Future<void> leave(WidgetTester tester) async {
    await drainToasts(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    await settleWithRealTime(tester, rounds: 2);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.text(t(key)));
    await settleWithRealTime(tester, rounds: 10);
  }

  testWidgets('a waiting sync asks on its page and goes on with the '
      'answer', (tester) async {
    await prepare(tester, guarded: true);
    await pumpScreenWithToasts(tester, container, const FtpSyncProgressPage());
    unawaited(peer.controller.startDefault());
    await settleWithRealTime(tester, rounds: 20);

    expect(find.text(t('ftp_protected_title')), findsOneWidget);
    await tap(tester, 'protected_show_names');
    expect(find.text('Invented cave'), findsOneWidget);
    expect(folder.archives, isEmpty);

    await tap(tester, 'ftp_protected_receive_only');
    expect(find.text(t('ftp_protected_title')), findsNothing);
    expect(peer.controller.progress.phase, FtpSyncPhase.completed);
    expect(find.text(t('ftp_protected_not_sent')), findsOneWidget);
    expect(find.text(t('ftp_phase_completed_not_sent')), findsOneWidget);
    expect(find.text(t('ftp_phase_completed')), findsNothing);
    expect(folder.archives, isEmpty);
    await leave(tester);
  });

  testWidgets('leaving the page leaves the question open and sends '
      'nothing', (tester) async {
    await prepare(tester, guarded: true);
    await pumpScreenWithToasts(tester, container, const FtpSyncProgressPage());
    unawaited(peer.controller.startDefault());
    await settleWithRealTime(tester, rounds: 20);
    expect(find.text(t('ftp_protected_title')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await settleWithRealTime(tester, rounds: 10);
    expect(tester.takeException(), isNull);
    expect(peer.controller.progress.phase, FtpSyncPhase.completed);
    expect(folder.archives, isEmpty);
    final answer = await tester.runAsync(
      () async => (await consent.answerFor(fakeFtpProfile)).toString(),
    );
    expect(answer, 'null');
    await leave(tester);
  });

  testWidgets('the menu says that a sync waits for the answer', (tester) async {
    await prepare(tester, guarded: true);
    await pumpScreenWithToasts(
      tester,
      container,
      const Scaffold(body: FtpSyncDrawerCard()),
    );
    unawaited(peer.controller.startDefault());
    await settleWithRealTime(tester, rounds: 20);
    expect(find.text(t('ftp_protected_waiting')), findsOneWidget);

    peer.controller.answerProtectedCaves((
      send: false,
      takeMarksAsComplete: false,
    ));
    await settleWithRealTime(tester, rounds: 10);
    expect(find.text(t('ftp_protected_waiting')), findsNothing);
    expect(find.text(t('ftp_protected_not_sent')), findsOneWidget);
    expect(find.text(t('ftp_phase_completed_not_sent')), findsOneWidget);
    expect(find.text(t('ftp_phase_completed')), findsNothing);
    await leave(tester);
  });

  testWidgets('the settings keep a note of the answer, and change it', (
    tester,
  ) async {
    await prepare(tester, guarded: true);
    await pumpScreenWithToasts(tester, container, const FtpSyncSettingsPage());
    expect(find.text(t('ftp_protected_note_open')), findsOneWidget);
    expect(find.text(t('ftp_protected_title')), findsNothing);

    await tap(tester, 'ftp_protected_choose');
    await tap(tester, 'ftp_protected_send');
    expect(find.text(t('ftp_protected_note_send')), findsOneWidget);

    await tap(tester, 'ftp_protected_change');
    await tap(tester, 'ftp_protected_receive_only');
    expect(find.text(t('ftp_protected_note_receive_only')), findsOneWidget);
    expect(
      await tester.runAsync(() => consent.answerFor(fakeFtpProfile)),
      isFalse,
    );
    await leave(tester);
  });

  testWidgets('while marks are missing a sync asks for this once, and the '
      'answer can put the notice away', (tester) async {
    await prepare(tester, guarded: false, marksMissing: true);
    await pumpScreenWithToasts(tester, container, const FtpSyncProgressPage());
    unawaited(peer.controller.startDefault());
    await settleWithRealTime(tester, rounds: 20);
    expect(find.text(t('protection_unknown')), findsOneWidget);
    expect(find.text(t('ftp_protection_unknown_hint')), findsOneWidget);
    expect(find.text(t('ftp_protected_receive_only')), findsNothing);

    await tap(tester, 'ftp_protected_not_now');
    expect(find.text(t('ftp_phase_completed_not_sent')), findsOneWidget);
    expect(find.text(t('ftp_protection_unknown_not_sent')), findsOneWidget);
    expect(folder.archives, isEmpty);

    unawaited(peer.controller.startDefault());
    await settleWithRealTime(tester, rounds: 20);
    await tap(tester, 'protection_unknown_put_away');
    await tap(tester, 'ftp_protected_send');
    await settleWithRealTime(tester, rounds: 20);
    expect(find.text(t('ftp_phase_completed')), findsOneWidget);
    expect(folder.archives, hasLength(1));
    expect(
      await tester.runAsync(ProtectionMarksCoverage(phone.db).isComplete),
      isTrue,
    );
    await leave(tester);
  });

  testWidgets('while marks are missing the settings take no lasting yes', (
    tester,
  ) async {
    await prepare(tester, guarded: true, marksMissing: true);
    await pumpScreenWithToasts(tester, container, const FtpSyncSettingsPage());
    await saveProfile(tester);
    expect(find.text(t('ftp_protected_title')), findsNothing);
    expect(find.text(t('ftp_protection_unknown_note')), findsOneWidget);
    expect(find.text(t('ftp_protected_choose')), findsNothing);
    await leave(tester);
  });

  testWidgets('setting a server up asks at once, but not a second time', (
    tester,
  ) async {
    await prepare(tester, guarded: true);
    await pumpScreenWithToasts(tester, container, const FtpSyncSettingsPage());
    await saveProfile(tester);
    expect(find.text(t('ftp_protected_title')), findsOneWidget);
    await tap(tester, 'ftp_protected_send');
    expect(find.text(t('ftp_protected_note_send')), findsOneWidget);

    await saveProfile(tester);
    expect(find.text(t('ftp_protected_title')), findsNothing);
    expect(find.text(t('ftp_protected_note_send')), findsOneWidget);
    await leave(tester);
  });

  testWidgets('without protected caves the settings neither ask nor '
      'note', (tester) async {
    await prepare(tester, guarded: false);
    await pumpScreenWithToasts(tester, container, const FtpSyncSettingsPage());
    await saveProfile(tester);
    expect(find.text(t('ftp_protected_title')), findsNothing);
    expect(find.byIcon(Icons.shield_outlined), findsNothing);
    await leave(tester);
  });
}
