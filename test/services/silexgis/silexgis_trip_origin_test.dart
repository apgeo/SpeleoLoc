import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/auth/silexgis_secure_token_store.dart';
import 'package:speleoloc/services/silexgis/model/sync_people.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_people_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_origin_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_trip_state_repository.dart';

/// Another phone's recordings, as the trips list is told of them: which they
/// are, and who recorded them — named only through the people directory as
/// last read.
void main() {
  const profile = 'p-1';
  late AppDatabase db;
  late SilexgisProfileRepository profiles;
  late SilexgisTripStateRepository trips;
  late SilexgisPeopleRepository people;
  late SilexgisTripOriginService origin;

  final named = Uuid.v7();
  final unlisted = Uuid.v7();
  final unnamed = Uuid.v7();

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    profiles = SilexgisProfileRepository(
      ConfigurationRepository(db),
      InMemoryRefreshTokenStore(),
      SilexgisLocalStateRepository(db),
    );
    trips = SilexgisTripStateRepository(db);
    people = SilexgisPeopleRepository(db);
    origin = SilexgisTripOriginService(
      profiles: profiles,
      trips: trips,
      people: people,
    );
    await profiles.save(
      const SilexgisProfile(
        profileUuid: profile,
        displayName: 'Club server',
        baseUrl: 'https://club.example.org',
        accountEmail: 'caver@example.org',
      ),
    );
    for (final (recording, caver) in <(Uuid, String?)>[
      (named, 'caver-1'),
      (unlisted, 'caver-gone'),
      (unnamed, null),
    ]) {
      await trips.recordDownloaded(
        profile,
        SilexgisTripState(
          entityUuid: recording,
          recordingUuid: recording,
          received: true,
          authorDeviceUserId: 'u-1',
          authorCaverId: caver,
        ),
      );
    }
  });
  tearDown(() => db.close());

  test('names the caver the directory lists, and no other', () async {
    await people.replaceDirectory(profile, const <SyncPerson>[
      SyncPerson(id: 'caver-1', fullName: 'Invented Caver'),
    ]);

    final received = (await origin.received())!;
    expect(received.recordings, <Uuid>{named, unlisted, unnamed});
    expect(received.recordedBy, <Uuid, String>{named: 'Invented Caver'});
  });

  test('names nobody once the directory is no longer offered', () async {
    await people.replaceDirectory(profile, const <SyncPerson>[
      SyncPerson(id: 'caver-1', fullName: 'Invented Caver'),
    ]);
    await people.clearDirectory(profile);

    final received = (await origin.received())!;
    expect(received.recordings, hasLength(3));
    expect(received.recordedBy, isEmpty);
  });

  test('tells a received recording from this device\'s own, on any '
      'installation', () async {
    final sentOnly = Uuid.v7();
    final elsewhere = Uuid.v7();
    final scan = Uuid.v7();
    await trips.recordSent(profile, <SilexgisTripState>[
      SilexgisTripState(entityUuid: sentOnly, recordingUuid: sentOnly),
    ]);
    await trips.recordDownloaded(
      'p-other',
      SilexgisTripState(
        entityUuid: elsewhere,
        recordingUuid: elsewhere,
        received: true,
      ),
    );
    await trips.recordDownloaded(
      profile,
      SilexgisTripState(
        entityUuid: scan,
        recordingUuid: sentOnly,
        isScan: true,
        received: true,
      ),
    );

    expect(await origin.isReceived(named), isTrue);
    expect(await origin.isReceived(elsewhere), isTrue);
    expect(await origin.isReceived(sentOnly), isFalse);
    expect(await origin.isReceived(scan), isFalse);
    expect(await origin.isReceived(Uuid.v7()), isFalse);
  });

  group('who scanned a received recording', () {
    // [named] was recorded by caver-1; its scans are by that caver, by
    // another the directory lists, by one it does not, and by nobody named.
    final sameCaver = Uuid.v7();
    final otherCaver = Uuid.v7();
    final unlistedCaver = Uuid.v7();
    final noCaver = Uuid.v7();

    setUp(() async {
      for (final (scan, caver) in <(Uuid, String?)>[
        (sameCaver, 'caver-1'),
        (otherCaver, 'caver-2'),
        (unlistedCaver, 'caver-gone'),
        (noCaver, null),
      ]) {
        await trips.recordDownloaded(
          profile,
          SilexgisTripState(
            entityUuid: scan,
            recordingUuid: named,
            isScan: true,
            received: true,
            authorDeviceUserId: caver == null ? null : 'u-$caver',
            authorCaverId: caver,
          ),
        );
      }
      await people.replaceDirectory(profile, const <SyncPerson>[
        SyncPerson(id: 'caver-1', fullName: 'Invented Caver'),
        SyncPerson(id: 'caver-2', fullName: 'Second Invented'),
      ]);
    });

    test('the repository reads the recording\'s and its scans\' authors '
        'together', () async {
      final authors = await trips.authorsOf(profile, named);
      expect(authors.received, isTrue);
      expect(authors.recordedBy, 'caver-1');
      expect(authors.scannedBy, <Uuid, String>{
        sameCaver: 'caver-1',
        otherCaver: 'caver-2',
        unlistedCaver: 'caver-gone',
      });

      final none = await trips.authorsOf(profile, Uuid.v7());
      expect(none.received, isFalse);
      expect(none.scannedBy, isEmpty);
    });

    test('names only a listed caver who is not the recording\'s', () async {
      expect(await origin.scannedBy(named), <Uuid, String>{
        otherCaver: 'Second Invented',
      });
    });

    test(
      'names every listed scan caver when the recording names none',
      () async {
        final scan = Uuid.v7();
        await trips.recordDownloaded(
          profile,
          SilexgisTripState(
            entityUuid: scan,
            recordingUuid: unnamed,
            isScan: true,
            received: true,
            authorCaverId: 'caver-1',
          ),
        );
        expect(await origin.scannedBy(unnamed), <Uuid, String>{
          scan: 'Invented Caver',
        });
      },
    );

    test('names nobody on a recording this device made', () async {
      final mine = Uuid.v7();
      final scan = Uuid.v7();
      await trips.recordSent(profile, <SilexgisTripState>[
        SilexgisTripState(entityUuid: mine, recordingUuid: mine),
      ]);
      await trips.recordDownloaded(
        profile,
        SilexgisTripState(
          entityUuid: scan,
          recordingUuid: mine,
          isScan: true,
          received: true,
          authorCaverId: 'caver-2',
        ),
      );
      expect(await origin.scannedBy(mine), isEmpty);
    });

    test('names nobody once the directory is no longer offered', () async {
      await people.clearDirectory(profile);
      expect(await origin.scannedBy(named), isEmpty);
    });
  });
}
