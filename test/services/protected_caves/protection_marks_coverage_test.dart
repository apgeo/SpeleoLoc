import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/protection_marks_coverage.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/utils/clock.dart';

import '../../support/fake_silexgis_server.dart';
import '../../support/protection_marks.dart';
import '../../support/silexgis_test_device.dart';

/// When a phone knows that the marks it holds are all there are. Every cave
/// is invented.
void main() {
  final clock = FakeClock(DateTime.utc(2026, 11, 1, 9));

  late FakeSilexgisServer server;
  late SilexgisTestDevice phone;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    // One row a page, so a read of two caves can be cut short.
    server = FakeSilexgisServer(clock: clock, pageSizeMax: 1);
    phone = await SilexgisTestDevice.create(server, clock: clock);
  });
  tearDown(() async {
    expect(server.faults, isEmpty);
    await phone.dispose();
  });

  Future<bool> complete(SilexgisTestDevice device) =>
      ProtectionMarksCoverage(device.db).isComplete();

  Future<void> syncOk(SilexgisTestDevice device) async {
    await device.sync();
    expect(
      device.controller.progress.phase,
      SilexgisSyncPhase.completed,
      reason: device.controller.progress.message,
    );
  }

  /// A sync whose connection is refused at page [page] of the features.
  Future<void> syncCutShortAt(int page, SilexgisTestDevice device) async {
    final path = SilexgisContract.downloadPath(server.setId);
    var pages = 0;
    server.onRequest = (request) {
      if (request.path != path || ++pages != page) return;
      server.refuseNext(path, status: 503, code: 'invented.unavailable');
    };
    await device.sync();
    server.onRequest = null;
    expect(pages, page);
    expect(device.controller.progress.phase, SilexgisSyncPhase.failed);
  }

  /// This phone with two caves of the installation, updated from the version
  /// that did not keep the marks.
  Future<SilexgisTestDevice> updated() async {
    await phone.caves.addCave('Invented cave');
    await phone.caves.addCave('Another cave');
    await syncOk(phone);
    clock.advance(const Duration(minutes: 1));
    final device = await SilexgisTestDevice.create(
      server,
      clock: clock,
      database: await copyFromBeforeTheMarks(phone.db),
    );
    addTearDown(device.dispose);
    return device;
  }

  test('a phone that never used SilexGIS has nothing missing', () async {
    await phone.caves.addCave('Invented cave');
    expect(await complete(phone), isTrue);
    await phone.profiles.delete(phone.profile.profileUuid);
    expect(await complete(phone), isTrue);
  });

  test('a profile nothing has come from yet is no reason', () async {
    server.putFeature({
      'id': '${Uuid.v7()}',
      'kind': 'cave',
      'name': 'Invented cave',
    });
    await syncCutShortAt(1, phone);
    expect(await complete(phone), isTrue);
  });

  test('after the update marks are missing until one read ends', () async {
    final device = await updated();
    expect(await complete(device), isFalse);

    await syncCutShortAt(2, device);
    expect(
      await device.db.select(device.db.locationProtection).get(),
      hasLength(1),
    );
    expect(await complete(device), isFalse);

    // Goes on from where it was cut, and that is enough.
    await syncOk(device);
    expect(await complete(device), isTrue);

    // For good, also while a later read is under way.
    await device.caves.addCave('Third cave');
    await syncCutShortAt(1, device);
    expect(await complete(device), isTrue);
  });

  test('forgetting the installation leaves them missing, until it is '
      'read under a new profile', () async {
    final device = await updated();
    await device.profiles.delete(device.profile.profileUuid);
    expect(await complete(device), isFalse);

    final again = SilexgisProfile(
      profileUuid: 'p-again',
      displayName: 'Invented club, once more',
      baseUrl: '${device.profile.baseUrl}/',
      syncSetId: server.setId,
    );
    await device.profiles.save(again);
    await device.tokens.write(again.profileUuid, server.signIn());
    expect(await complete(device), isFalse);
    await syncOk(device);
    expect(await complete(device), isTrue);
  });

  test('so does another address or another account', () async {
    for (final change in [
      (SilexgisTestDevice d) =>
          d.profile.copyWith(baseUrl: 'https://elsewhere.example.test'),
      (SilexgisTestDevice d) =>
          d.profile.copyWith(accountEmail: 'another@example.test'),
    ]) {
      final device = await updated();
      await device.profiles.save(change(device));
      expect(
        await device.db.select(device.db.silexgisRowRevision).get(),
        isEmpty,
      );
      expect(await complete(device), isFalse);
    }
  });

  test('a phone that had read them all forgets with nothing missing', () async {
    final device = await updated();
    await syncOk(device);
    await device.profiles.delete(device.profile.profileUuid);
    expect(await complete(device), isTrue);
  });

  test('the caver can say that they will not come any more', () async {
    final signedIn = await updated();
    await ProtectionMarksCoverage(signedIn.db).takeAsComplete();
    expect(await complete(signedIn), isTrue);

    final forgotten = await updated();
    await forgotten.profiles.delete(forgotten.profile.profileUuid);
    await ProtectionMarksCoverage(forgotten.db).takeAsComplete();
    expect(await complete(forgotten), isTrue);
  });
}
