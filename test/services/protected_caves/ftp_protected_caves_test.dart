import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/protected_caves/protection_marks_coverage.dart';
import 'package:speleoloc/services/sync/ftp/ftp_protected_caves_consent.dart';
import 'package:speleoloc/services/sync/ftp/ftp_sync_progress.dart';

import '../../support/fake_ftp_folder.dart';
import '../../support/ftp_sync_peer.dart';
import '../../support/protection_marks.dart';
import '../../support/sync_device.dart';

/// FTP sync on a phone that holds protected caves: it asks once per server.
/// Every cave is invented.
void main() {
  setUpAll(() async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    await installFtpSyncPlatformFakes();
  });

  late FakeFtpFolder folder;
  late SyncTestDevice phone;
  late FtpSyncPeer peer;
  late Uuid cave;

  /// The run [startAndWaitForQuestion] left waiting.
  late Future<void> run;

  setUp(() async {
    folder = FakeFtpFolder();
    phone = await SyncTestDevice.create();
    peer = await FtpSyncPeer.join(phone, folder);
    cave = await phone.caves.addCave('Invented cave');
  });
  tearDown(() => phone.dispose());

  FtpSyncProgress now() => peer.controller.progress;

  /// Taps Sync and waits for the question about protected caves.
  Future<void> startAndWaitForQuestion() async {
    run = peer.controller.startDefault();
    final asked = Completer<void>();
    void look() {
      if (now().pendingProtectedCaves != null && !asked.isCompleted) {
        asked.complete();
      }
    }

    peer.controller.addListener(look);
    await Future.any([asked.future, run]);
    peer.controller.removeListener(look);
    expect(now().phase, FtpSyncPhase.awaitingConfirmation);
  }

  Future<void> syncUnasked() async {
    var asked = false;
    void look() => asked |= now().pendingProtectedCaves != null;
    peer.controller.addListener(look);
    await peer.controller.startDefault();
    peer.controller.removeListener(look);
    expect(asked, isFalse, reason: 'a question was asked');
    expect(now().phase, FtpSyncPhase.completed, reason: now().errorMessage);
  }

  /// The times kept of the last complete sync and the last that only
  /// received.
  Future<(int?, int?)> finishTimes() async {
    final configs = ConfigurationRepository(phone.db);
    Future<int?> at(String key) async =>
        int.tryParse(await configs.readString(key) ?? '');
    return (
      await at(ConfigKey.ftpLastSyncedAt),
      await at(ConfigKey.ftpLastReceivedAt),
    );
  }

  Future<void> changeSomething() async {
    await tick();
    await phone.caves.addCave('Cave ${Uuid.v7()}');
  }

  test('without protected caves nothing is asked', () async {
    await syncUnasked();
    expect(folder.archives, hasLength(1));
  });

  test('asks before anything is sent, then remembers the yes', () async {
    await markProtection(phone.db, cave);
    await startAndWaitForQuestion();
    expect(folder.archives, isEmpty);
    expect(now().pendingProtectedCaves!.titles, ['Invented cave']);
    expect(now().pendingProtectedCaves!.serverName, fakeFtpProfile.displayName);

    peer.controller.answerProtectedCaves((
      send: true,
      takeMarksAsComplete: false,
    ));
    await run;
    expect(now().phase, FtpSyncPhase.completed, reason: now().errorMessage);
    expect(now().pendingProtectedCaves, isNull);
    expect(now().unsent, isNull);
    expect(folder.archives, hasLength(1));

    await changeSomething();
    await syncUnasked();
    expect(folder.archives, hasLength(2));
    expect(
      now().log.map((l) => l.message),
      contains(contains('sent, as you chose')),
    );
  });

  test('connects anew after the wait, as a server drops an idle '
      'connection', () async {
    await markProtection(phone.db, cave);
    final steps = <FtpFolderStep>[];
    folder.fault = (step, _) {
      steps.add(step);
      return null;
    };
    await startAndWaitForQuestion();
    steps.clear();
    peer.controller.answerProtectedCaves((
      send: true,
      takeMarksAsComplete: false,
    ));
    await run;
    expect(steps.first, FtpFolderStep.connect);
    expect(steps, contains(FtpFolderStep.upload));
  });

  test('"only receive" sends nothing, still receives, and is '
      'remembered', () async {
    final other = await SyncTestDevice.create();
    addTearDown(other.dispose);
    final otherPeer = await FtpSyncPeer.join(other, folder);
    await other.caves.addCave('From the other phone');
    await otherPeer.sync();
    expect(folder.archives, hasLength(1));

    await markProtection(phone.db, cave);
    await startAndWaitForQuestion();
    peer.controller.answerProtectedCaves((
      send: false,
      takeMarksAsComplete: false,
    ));
    await run;
    expect(now().phase, FtpSyncPhase.completed, reason: now().errorMessage);
    expect(now().unsent, FtpUnsentReason.protectedCaves);
    expect(folder.archives, hasLength(1));
    expect(
      (await phone.caves.getCaves()).map((c) => c.title),
      contains('From the other phone'),
    );

    await changeSomething();
    await syncUnasked();
    expect(now().unsent, FtpUnsentReason.protectedCaves);
    expect(folder.archives, hasLength(1));

    // Once nothing is protected any more, what waited goes out by itself.
    await markProtection(phone.db, cave, on: false);
    await syncUnasked();
    expect(now().unsent, isNull);
    expect(folder.archives, hasLength(2));
  });

  test('a run that sent nothing does not pass for a sync', () async {
    await syncUnasked();
    final (synced, received) = await finishTimes();
    expect(synced, isNotNull);
    expect(received, isNull);
    expect(now().phaseKey, 'ftp_phase_completed');

    await changeSomething();
    await markProtection(phone.db, cave);
    await startAndWaitForQuestion();
    peer.controller.leaveQuestionUnanswered();
    await run;
    expect(now().finishedUnsent, isTrue);
    expect(now().phaseKey, 'ftp_phase_completed_not_sent');
    expect(now().statusMessage, 'ftp_phase_completed_not_sent');
    final (stillSynced, nowReceived) = await finishTimes();
    expect(stillSynced, synced);
    expect(nowReceived, greaterThan(synced!));

    await startAndWaitForQuestion();
    peer.controller.answerProtectedCaves((
      send: true,
      takeMarksAsComplete: false,
    ));
    await run;
    expect(now().finishedUnsent, isFalse);
    expect((await finishTimes()).$1, greaterThan(nowReceived!));
  });

  test('a protected cave that arrives in the same run is asked about '
      'before it is passed on', () async {
    final other = await SyncTestDevice.create();
    addTearDown(other.dispose);
    final otherPeer = await FtpSyncPeer.join(other, folder);
    final theirs = await other.caves.addCave('Guarded elsewhere');
    await markProtection(other.db, theirs);
    await FtpProtectedCavesConsent(
      other.db,
    ).remember(fakeFtpProfile, send: true);
    await otherPeer.sync();

    await startAndWaitForQuestion();
    expect(now().pendingProtectedCaves!.titles, ['Guarded elsewhere']);
    peer.controller.cancel();
    await run;
    expect(
      await ProtectedCavesService(
        phone.db,
      ).protectedCavesIn(const LeavingEverything()),
      hasLength(1),
    );
  });

  for (final (name, act, phase) in [
    (
      'left on screen',
      (FtpSyncPeer p) => p.controller.leaveQuestionUnanswered(),
      FtpSyncPhase.completed,
    ),
    (
      'open when the app goes to the background',
      (FtpSyncPeer p) => p.controller.setAttended(false),
      FtpSyncPhase.completed,
    ),
    (
      'open when the run is cancelled',
      (FtpSyncPeer p) => p.controller.cancel(),
      FtpSyncPhase.cancelled,
    ),
    (
      'open when the run is paused',
      (FtpSyncPeer p) => p.controller.pause(),
      FtpSyncPhase.paused,
    ),
  ]) {
    test('a question $name sends nothing and is asked again', () async {
      await markProtection(phone.db, cave);
      await startAndWaitForQuestion();
      act(peer);
      await run;
      expect(now().phase, phase);
      expect(now().pendingProtectedCaves, isNull);
      expect(folder.archives, isEmpty);

      peer.controller.setAttended(true);
      await startAndWaitForQuestion();
      peer.controller.answerProtectedCaves((
        send: true,
        takeMarksAsComplete: false,
      ));
      await run;
      expect(folder.archives, hasLength(1));
    });
  }

  test('in the background nothing is asked and nothing sent', () async {
    await markProtection(phone.db, cave);
    peer.controller.setAttended(false);
    await syncUnasked();
    expect(now().unsent, FtpUnsentReason.protectedCaves);
    expect(folder.archives, isEmpty);
  });

  group('while marks are missing', () {
    late ProtectionMarksCoverage coverage;

    setUp(() async {
      coverage = ProtectionMarksCoverage(phone.db);
      await leaveMarksMissing(phone.db, cave);
    });

    Future<bool?> lasting() =>
        FtpProtectedCavesConsent(phone.db).answerFor(fakeFtpProfile);

    Future<void> answer({required bool send, bool putAway = false}) async {
      peer.controller.answerProtectedCaves((
        send: send,
        takeMarksAsComplete: putAway,
      ));
      await run;
      expect(now().phase, FtpSyncPhase.completed, reason: now().errorMessage);
    }

    test('a yes sends once, and each sync asks until they are read', () async {
      await startAndWaitForQuestion();
      expect(folder.archives, isEmpty);
      expect(now().pendingProtectedCaves!.titles, isEmpty);
      expect(now().pendingProtectedCaves!.marksMissing, isTrue);
      await answer(send: true);
      expect(folder.archives, hasLength(1));
      expect(await lasting(), isNull);

      await changeSomething();
      await startAndWaitForQuestion();
      await answer(send: true);
      expect(folder.archives, hasLength(2));

      await coverage.readToEnd(inventedInstallation);
      await changeSomething();
      await syncUnasked();
      expect(folder.archives, hasLength(3));
    });

    test('a yes to the caves already known does not last either', () async {
      await markProtection(phone.db, cave);
      await startAndWaitForQuestion();
      expect(now().pendingProtectedCaves!.titles, ['Invented cave']);
      expect(now().pendingProtectedCaves!.marksMissing, isTrue);
      await answer(send: true);

      await coverage.readToEnd(inventedInstallation);
      await changeSomething();
      await startAndWaitForQuestion();
      expect(now().pendingProtectedCaves!.marksMissing, isFalse);
      await answer(send: true);
      expect(await lasting(), isTrue);
    });

    test('"not now" sends nothing and does not last', () async {
      await startAndWaitForQuestion();
      await answer(send: false);
      expect(folder.archives, isEmpty);
      expect(now().unsent, FtpUnsentReason.marksMissing);
      expect(now().unsentKey, 'ftp_protection_unknown_not_sent');
      expect(await lasting(), isNull);

      await coverage.readToEnd(inventedInstallation);
      await syncUnasked();
      expect(folder.archives, hasLength(1));
    });

    test('nothing is sent unasked in the background', () async {
      peer.controller.setAttended(false);
      await syncUnasked();
      expect(now().unsent, FtpUnsentReason.marksMissing);
      expect(folder.archives, isEmpty);
    });

    test('a yes given before does not cover them, and counts again once they '
        'are read', () async {
      await markProtection(phone.db, cave);
      await FtpProtectedCavesConsent(
        phone.db,
      ).remember(fakeFtpProfile, send: true);
      await startAndWaitForQuestion();
      await answer(send: false);
      expect(folder.archives, isEmpty);
      expect(await lasting(), isTrue);

      await coverage.readToEnd(inventedInstallation);
      await syncUnasked();
      expect(folder.archives, hasLength(1));
    });

    test('"only receive" given before still holds back what is known to be '
        'protected', () async {
      await markProtection(phone.db, cave);
      await FtpProtectedCavesConsent(
        phone.db,
      ).remember(fakeFtpProfile, send: false);
      await syncUnasked();
      expect(now().unsent, FtpUnsentReason.protectedCaves);
      expect(folder.archives, isEmpty);
    });

    test('"only receive" without a known protected cave asks', () async {
      await FtpProtectedCavesConsent(
        phone.db,
      ).remember(fakeFtpProfile, send: false);
      await startAndWaitForQuestion();
      await answer(send: true);
      expect(folder.archives, hasLength(1));
      expect(await lasting(), isFalse);
    });

    test('a caver without that server any more is not asked again', () async {
      await startAndWaitForQuestion();
      await answer(send: true, putAway: true);
      await changeSomething();
      await syncUnasked();
      expect(folder.archives, hasLength(2));

      // A cave that is known to be protected is still asked about.
      await changeSomething();
      await markProtection(phone.db, cave);
      await startAndWaitForQuestion();
      await answer(send: false);
      expect(await lasting(), isFalse);
    });
  });

  test('the answer belongs to one server and folder', () async {
    final consent = FtpProtectedCavesConsent(phone.db);
    await consent.remember(fakeFtpProfile, send: true);
    expect(await consent.answerFor(fakeFtpProfile), isTrue);
    expect(
      await consent.answerFor(
        fakeFtpProfile.copyWith(
          displayName: 'Renamed',
          host: 'FTP.example.test',
        ),
      ),
      isTrue,
    );
    for (final moved in [
      fakeFtpProfile.copyWith(host: 'other.example.test'),
      fakeFtpProfile.copyWith(remoteFolder: '/public'),
      fakeFtpProfile.copyWith(port: 2121),
    ]) {
      expect(await consent.answerFor(moved), isNull);
    }
    await consent.remember(fakeFtpProfile, send: false);
    expect(await consent.answerFor(fakeFtpProfile), isFalse);
  });
}
