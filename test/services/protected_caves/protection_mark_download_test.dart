import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/location_protection_repository.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_feature_rekeyer.dart';
import 'package:speleoloc/services/silexgis/silexgis_server_link_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/utils/clock.dart';

import '../../support/fake_silexgis_server.dart';
import '../../support/schema_snapshots.dart';
import '../../support/silexgis_test_device.dart';

/// The protection mark as a phone keeps it: it follows the installation, and
/// only the installation. Every cave is invented.
void main() {
  final clock = FakeClock(DateTime.utc(2026, 11, 1, 9));

  late FakeSilexgisServer server;
  late SilexgisTestDevice phone;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    server = FakeSilexgisServer(clock: clock);
    phone = await SilexgisTestDevice.create(server, clock: clock);
  });
  tearDown(() async {
    expect(server.faults, isEmpty);
    await phone.dispose();
  });

  Future<void> syncOk([SilexgisTestDevice? device]) async {
    final d = device ?? phone;
    await d.sync();
    expect(
      d.controller.progress.phase,
      SilexgisSyncPhase.completed,
      reason: d.controller.progress.message,
    );
  }

  void later() => clock.advance(const Duration(minutes: 1));

  /// Says on the server whether [ids] are guarded.
  void guard(List<Uuid> ids, {required bool on}) {
    for (final id in ids) {
      server.putFeature({'id': '$id', 'protectedEffective': on});
    }
  }

  Future<List<String>> protectedTitles([
    LeavingSelection selection = const LeavingEverything(),
  ]) async => [
    for (final cave in await ProtectedCavesService(
      phone.db,
    ).protectedCavesIn(selection))
      cave.title,
  ];

  /// A cave with one place, both on the server and here.
  Future<(Uuid, Uuid)> sharedCave(String title) async {
    final cave = await phone.caves.addCave(title);
    await phone.places.addCavePlace(cave, '$title sump');
    await syncOk();
    final place = (await phone.places.getCavePlaces(cave)).single.uuid;
    later();
    return (cave, place);
  }

  test('is set and cleared as the installation says', () async {
    final (cave, place) = await sharedCave('Invented cave');
    await sharedCave('Open cave');
    expect(await protectedTitles(), isEmpty);

    guard([cave, place], on: true);
    await syncOk();
    expect(await protectedTitles(), ['Invented cave']);
    expect(await phone.db.select(phone.db.changeLog).get(), hasLength(4));

    later();
    guard([cave, place], on: false);
    await syncOk();
    expect(await protectedTitles(), isEmpty);
  });

  test('goes by the effective mark, not by whether the row is itself the '
      'root', () async {
    final (cave, _) = await sharedCave('Invented cave');
    server.putFeature({
      'id': '$cave',
      'locationProtected': false,
      'protectedEffective': true,
    });
    await syncOk();
    expect(await protectedTitles(), ['Invented cave']);
  });

  test('a guarded place marks its cave, and an export of another place '
      'does not ask', () async {
    final (cave, place) = await sharedCave('Invented cave');
    await phone.places.addCavePlace(cave, 'Hall');
    final hall = (await phone.places.findCavePlaceByTitle(cave, 'Hall'))!.uuid;
    await syncOk();
    guard([place], on: true);
    await syncOk();

    expect(await protectedTitles(LeavingCaves({cave})), ['Invented cave']);
    expect(await protectedTitles(LeavingPlaces({place})), ['Invented cave']);
    expect(await protectedTitles(LeavingPlaces({hall})), isEmpty);
  });

  test('an unsent edit keeps the row but not an old mark', () async {
    final (cave, _) = await sharedCave('Invented cave');
    await phone.caves.updateCave(cave, 'Renamed here');
    guard([cave], on: true);
    // The write is refused, so the edit is still unsent when the read runs.
    server.refuseNext(
      SilexgisContract.uploadPath('set-1'),
      status: 409,
      code: 'sync.invented_refusal',
    );
    await phone.sync();
    await phone.sync();

    final row = await phone.caves.findById(cave);
    expect(row!.title, 'Renamed here');
    expect(await protectedTitles(), ['Renamed here']);
  });

  test('goes with the row when the installation withdraws it', () async {
    final (cave, place) = await sharedCave('Invented cave');
    guard([cave, place], on: true);
    await syncOk();
    expect(
      await phone.db.select(phone.db.locationProtection).get(),
      isNotEmpty,
    );

    later();
    server.removeFeature('$cave');
    await syncOk();

    expect(await phone.caves.findById(cave), isNull);
    expect(await phone.db.select(phone.db.locationProtection).get(), isEmpty);
  });

  test('stays with a cave the caver kept after the installation removed it, '
      'and follows it to a new identifier', () async {
    final (cave, place) = await sharedCave('Invented cave');
    guard([cave, place], on: true);
    await syncOk();
    // Work the server never had keeps the cave here.
    await phone.db
        .into(phone.db.cavePlaceBeacons)
        .insert(
          CavePlaceBeaconsCompanion.insert(
            uuid: Uuid.v7(),
            cavePlaceUuid: place,
            caveUuid: cave,
          ),
        );
    server.removeFeature('$cave');
    await syncOk();
    expect(await protectedTitles(), ['Invented cave']);

    final renamed = await SilexgisFeatureRekeyer(
      db: phone.db,
      logger: phone.logger,
      localState: phone.localState,
      heldRows: phone.heldRows,
      serverLinks: SilexgisServerLinkRepository(phone.db, clock: clock),
      clock: clock,
    ).rekey(phone.profile.profileUuid, 'caves', cave);

    expect(await protectedTitles(LeavingCaves({renamed[cave]!})), [
      'Invented cave',
    ]);
    final marked = await phone.db.select(phone.db.locationProtection).get();
    expect(marked.map((m) => m.entityUuid), isNot(contains(cave)));
  });

  test('stays when the phone forgets the installation', () async {
    final (cave, _) = await sharedCave('Invented cave');
    guard([cave], on: true);
    await syncOk();
    await phone.profiles.delete(phone.profile.profileUuid);
    expect(await protectedTitles(), ['Invented cave']);
  });

  test('is the same installation after signing in anew, which can still '
      'clear it', () async {
    final marks = LocationProtectionRepository(phone.db);
    final before = await marks.serverKeyOf(phone.profile.profileUuid);
    expect(before, isNot(contains('club')));
    final other = await SilexgisTestDevice.create(
      server,
      clock: clock,
      profileUuid: 'p-other',
    );
    addTearDown(other.dispose);
    expect(
      await LocationProtectionRepository(other.db).serverKeyOf('p-other'),
      before,
    );
  });

  test('one installation that guards a cave is enough', () async {
    final (cave, _) = await sharedCave('Invented cave');
    guard([cave], on: true);
    await syncOk();
    await phone.db
        .into(phone.db.locationProtection)
        .insert(
          LocationProtectionCompanion.insert(
            entityUuid: cave,
            serverKey: 'another installation',
            isProtected: false,
            serverUpdatedAt: DateTime.utc(2030).microsecondsSinceEpoch,
          ),
        );
    expect(await protectedTitles(), ['Invented cave']);
  });

  test('never goes to the installation', () async {
    final (cave, place) = await sharedCave('Invented cave');
    guard([cave, place], on: true);
    await syncOk();
    final before = server.requests.length;

    // A run with nothing of the caver's sends nothing: a mark is no edit.
    await syncOk();
    bool isUpload(FakeSilexgisRequest r) =>
        r.path == SilexgisContract.uploadPath('set-1');
    expect(server.requests.skip(before).where(isUpload), isEmpty);

    later();
    await phone.caves.updateCave(cave, 'Renamed cave');
    await phone.places.updateCavePlace(
      place,
      const CavePlacesCompanion(title: Value('Renamed sump')),
    );
    await syncOk();

    final uploads = server.requests.where(isUpload).toList();
    expect(server.feature('$cave')!['name'], 'Renamed cave');
    expect(uploads.last.body, contains('Renamed cave'));
    for (final upload in uploads) {
      expect(upload.body.toLowerCase(), isNot(contains('protect')));
    }
    expect(server.feature('$cave')!['protectedEffective'], isTrue);
  });

  test('a phone that synced before the app kept the mark learns it on its '
      'next sync', () async {
    final (cave, place) = await sharedCave('Invented cave');
    guard([cave, place], on: true);
    await syncOk();

    // The same phone as the version before left it: the caves, the cursor
    // past them, and no mark.
    final tmp = await Directory.systemTemp.createTemp('protection_v38_');
    addTearDown(() => tmp.delete(recursive: true));
    final file = File(p.join(tmp.path, 'speleo_loc.sqlite'));
    await phone.db.customStatement('VACUUM INTO ?', [file.path]);
    withRawDatabase(file, (d) {
      d
        ..execute('DROP TABLE location_protection')
        ..userVersion = 38;
    });

    // Without the fresh read an incremental one brings nothing: nothing on
    // the server has changed since.
    final upgraded = await SilexgisTestDevice.create(
      server,
      clock: clock,
      database: file,
    );
    addTearDown(upgraded.dispose);
    final service = ProtectedCavesService(upgraded.db);
    expect(await service.protectedCavesIn(const LeavingEverything()), isEmpty);

    await syncOk(upgraded);

    expect(
      (await service.protectedCavesIn(
        const LeavingEverything(),
      )).map((c) => c.title),
      ['Invented cave'],
    );
    final position = await upgraded.localState.readSetState(
      upgraded.profile.profileUuid,
      server.setId,
    );
    expect(position.cursor, isNotNull);
  });
}
