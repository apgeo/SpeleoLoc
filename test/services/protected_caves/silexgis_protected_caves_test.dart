import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/protected_caves/protection_marks_coverage.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_protected_caves_consent.dart';
import 'package:speleoloc/services/silexgis/silexgis_protected_caves_gate.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_progress.dart';
import 'package:speleoloc/utils/clock.dart';

import '../../support/fake_silexgis_server.dart';
import '../../support/protection_marks.dart';
import '../../support/silexgis_test_device.dart';

/// A cave one installation protects, on its way to another one. Every cave
/// is invented.
void main() {
  final clock = FakeClock(DateTime.utc(2026, 11, 1, 9));

  late FakeSilexgisServer server;
  late SilexgisTestDevice phone;
  late Uuid guarded;
  late Uuid open;

  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);

  setUp(() async {
    server = FakeSilexgisServer(
      clock: clock,
      features: const [
        SilexgisContract.featureDownload,
        SilexgisContract.featureUpload,
        SilexgisContract.featureDocumentUpload,
        SilexgisContract.featureTrips,
      ],
    );
    phone = await SilexgisTestDevice.create(server, clock: clock);
    guarded = await phone.caves.addCave('Guarded cave');
    open = await phone.caves.addCave('Open cave');
    await markProtection(phone.db, guarded);
  });
  tearDown(() async {
    expect(server.faults, isEmpty);
    await phone.dispose();
  });

  SilexgisSyncProgress progress() => phone.controller.progress;

  Future<void> syncOk([_Decider? decider]) async {
    clock.advance(const Duration(minutes: 1));
    // The fake takes trips in and does not serve them.
    server.refuseNext(
      SilexgisContract.tripsPath(server.setId),
      status: 404,
      code: SilexgisCodes.featureDisabled,
    );
    await phone.sync(protectedCaves: decider);
    expect(
      progress().phase,
      SilexgisSyncPhase.completed,
      reason: progress().message,
    );
  }

  Future<Uuid> entrance(Uuid cave, String title, {bool placed = true}) =>
      phone.places.addCavePlaceFromCompanion(
        CavePlacesCompanion.insert(
          uuid: Uuid.v7(),
          title: title,
          caveUuid: cave,
          isEntrance: const Value(1),
          latitude: Value(placed ? 45.5 : null),
          longitude: Value(placed ? 22.5 : null),
        ),
      );

  bool there(Uuid id) => server.feature('$id') != null;

  Future<Uuid> trip(Uuid cave) async {
    final id = Uuid.v7();
    await phone.db
        .into(phone.db.caveTrips)
        .insert(
          CaveTripsCompanion.insert(
            uuid: id,
            caveUuid: cave,
            title: 'Trip $id',
            tripStartedAt: clock.nowMs(),
            createdAt: Value(clock.nowMs()),
            updatedAt: Value(clock.nowMs()),
          ),
        );
    return id;
  }

  /// A document with invented bytes, hung on each of [caves].
  Future<Uuid> survey(List<Uuid> caves) async {
    final id = Uuid.v7();
    final bytes = utf8.encode('invented survey $id');
    final name = 'documentation_files/$id.txt';
    final file = File('${phone.documentsDir.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    await phone.db
        .into(phone.db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: id,
            title: 'Survey $id',
            fileName: name,
            fileSize: bytes.length,
            fileType: 'document',
          ).copyWith(
            fileHash: Value(sha256.convert(bytes).toString()),
            createdAt: Value(clock.nowMs()),
            updatedAt: Value(clock.nowMs()),
          ),
        );
    for (final cave in caves) {
      await phone.db
          .into(phone.db.documentationFilesToGeofeatures)
          .insert(
            DocumentationFilesToGeofeaturesCompanion.insert(
              uuid: Uuid.v7(),
              geofeatureType: 'cave',
              documentationFileUuid: id,
              geofeatureUuid: Value(cave),
            ),
          );
    }
    return id;
  }

  test('asks before the cave goes, and remembers the yes', () async {
    final way = await entrance(guarded, 'Way in');
    final decider = _Decider((send: true, takeMarksAsComplete: false))
      ..onAsked = () => expect(server.liveFeatures, isEmpty);
    await syncOk(decider);

    expect(decider.asked.single.titles, ['Guarded cave']);
    expect(decider.asked.single.serverName, phone.profile.displayName);
    expect(decider.asked.single.marksMissing, isFalse);
    expect(there(guarded) && there(way) && there(open), isTrue);
    expect(progress().needsAttention, isFalse);

    final another = await phone.caves.addCave('Another guarded cave');
    await markProtection(phone.db, another);
    await syncOk(decider);
    expect(decider.asked, hasLength(1));
    expect(there(another), isTrue);
  });

  test('a no keeps the cave with all that is in it, sends the rest, and is '
      'remembered', () async {
    final way = await entrance(guarded, 'Way in');
    final openWay = await entrance(open, 'Open way in');
    final guardedTrip = await trip(guarded);
    final openTrip = await trip(open);
    final guardedSurvey = await survey([guarded]);
    final sharedSurvey = await survey([guarded, open]);
    final openSurvey = await survey([open]);

    final decider = _Decider((send: false, takeMarksAsComplete: false));
    Future<void> expectOnlyTheRest() async {
      expect(there(guarded) || there(way), isFalse);
      expect(there(open) && there(openWay), isTrue);
      expect(server.items(SyncUploadSection.tripRecordings).keys, [
        '$openTrip',
      ]);
      expect(server.items(SyncUploadSection.documents).keys, ['$openSurvey']);
      expect(progress().refusals, isEmpty);
      expect(progress().needsAttention, isFalse);
    }

    await syncOk(decider);
    await expectOnlyTheRest();

    await phone.caves.addCave('Later cave');
    await syncOk(decider);
    expect(decider.asked, hasLength(1));
    await expectOnlyTheRest();
    expect(
      (await phone.caves.getCaves()).map((c) => c.uuid),
      containsAll([guarded, open]),
    );

    // Changed in the settings, what stayed goes by itself.
    await SilexgisProtectedCavesConsent(
      phone.db,
    ).remember(phone.profile.profileUuid, send: true);
    await syncOk();
    expect(there(guarded) && there(way), isTrue);
    expect(
      server.items(SyncUploadSection.tripRecordings).keys,
      contains('$guardedTrip'),
    );
    expect(
      server.items(SyncUploadSection.documents).keys,
      containsAll(['$guardedSurvey', '$sharedSurvey']),
    );
  });

  test('with nobody to answer the cave stays for this run, and the report '
      'says so', () async {
    await syncOk();
    expect(there(guarded), isFalse);
    expect(there(open), isTrue);
    expect(progress().protectedUndecided, 1);
    expect(progress().needsAttention, isTrue);

    final leftOpen = _Decider(null);
    await syncOk(leftOpen);
    expect(leftOpen.asked, hasLength(1));
    expect(there(guarded), isFalse);

    await syncOk(_Decider((send: true, takeMarksAsComplete: false)));
    expect(there(guarded), isTrue);
    expect(progress().protectedUndecided, 0);
  });

  test('a cave the server has is not asked about, a new entrance in it '
      'is', () async {
    await markProtection(phone.db, guarded, on: false);
    await syncOk();
    await markProtection(phone.db, guarded);
    clock.advance(const Duration(minutes: 1));
    await phone.caves.updateCave(
      guarded,
      'Guarded cave',
      description: 'Edited',
    );
    final decider = _Decider((send: false, takeMarksAsComplete: false));
    final unplaced = await entrance(guarded, 'Unplaced', placed: false);
    await syncOk(decider);
    expect(decider.asked, isEmpty);
    expect(server.feature('$guarded')!['description'], 'Edited');
    expect(there(unplaced), isTrue);

    final second = await entrance(guarded, 'Second way in');
    await syncOk(decider);
    expect(decider.asked.single.titles, ['Guarded cave']);
    expect(there(second), isFalse);
    expect(there(guarded), isTrue);
  });

  test('what this server protects itself goes back to it unasked', () async {
    await markProtection(phone.db, guarded, on: false);
    await syncOk();
    server.putFeature({'id': '$guarded', 'protectedEffective': true});
    await syncOk();
    final way = await entrance(guarded, 'Way in');
    final decider = _Decider((send: false, takeMarksAsComplete: false));
    await syncOk(decider);
    expect(decider.asked, isEmpty);
    expect(there(way), isTrue);
  });

  test('a cave that would not go anyway is not asked about', () async {
    await phone.profiles.save(phone.profile.copyWith(uploadsNewRoots: false));
    final decider = _Decider((send: true, takeMarksAsComplete: false));
    await syncOk(decider);
    expect(decider.asked, isEmpty);
    expect(there(guarded) || there(open), isFalse);
  });

  group('while marks of another installation are missing', () {
    setUp(() async {
      await markProtection(phone.db, guarded, on: false);
      await leaveMarksMissing(phone.db, open);
    });

    test('asks each time, and a no keeps every new cave', () async {
      final no = _Decider((send: false, takeMarksAsComplete: false));
      await syncOk(no);
      expect(no.asked.single.marksMissing, isTrue);
      expect(no.asked.single.titles, isEmpty);
      expect(there(guarded) || there(open), isFalse);
      expect(progress().protectedUndecided, 2);

      final yes = _Decider((send: true, takeMarksAsComplete: false));
      await syncOk(yes);
      expect(there(guarded) && there(open), isTrue);

      await phone.caves.addCave('Later cave');
      await syncOk(yes);
      expect(yes.asked, hasLength(2));
    });

    test('an earlier no stands for the marked cave, and only the others are '
        'asked about', () async {
      await markProtection(phone.db, guarded);
      await SilexgisProtectedCavesConsent(
        phone.db,
      ).remember(phone.profile.profileUuid, send: false);

      await syncOk();
      expect(there(guarded) || there(open), isFalse);
      expect(progress().protectedUndecided, 1);

      final yes = _Decider((send: true, takeMarksAsComplete: false));
      await syncOk(yes);
      expect(yes.asked.single.titles, isEmpty);
      expect(yes.asked.single.marksMissing, isTrue);
      expect(there(guarded), isFalse);
      expect(there(open), isTrue);
      expect(progress().protectedUndecided, 0);
    });

    test('are not asked about again once the caver put them away', () async {
      final decider = _Decider((send: true, takeMarksAsComplete: true));
      await syncOk(decider);
      expect(await ProtectionMarksCoverage(phone.db).isComplete(), isTrue);
      await phone.caves.addCave('Later cave');
      await syncOk(decider);
      expect(decider.asked, hasLength(1));
    });
  });

  test('marks missing from this very server ask nothing', () async {
    await markProtection(phone.db, guarded, on: false);
    await phone.db
        .into(phone.db.silexgisRowRevision)
        .insert(
          SilexgisRowRevisionCompanion.insert(
            profileUuid: phone.profile.profileUuid,
            entityUuid: open,
            entityTable: 'caves',
            revision: server.putFeature({
              'id': '$open',
              'kind': 'cave',
              'name': 'Open cave',
            }),
          ),
        );
    expect(await ProtectionMarksCoverage(phone.db).isComplete(), isFalse);
    final decider = _Decider((send: false, takeMarksAsComplete: false));
    await syncOk(decider);
    expect(decider.asked, isEmpty);
    expect(there(guarded), isTrue);
  });
}

class _Decider implements SilexgisProtectedCavesDecider {
  _Decider(this.answer);

  final SilexgisProtectedCavesAnswer? answer;
  final asked = <SilexgisProtectedCavesQuestion>[];
  void Function()? onAsked;

  @override
  Future<SilexgisProtectedCavesAnswer?> askToSendProtectedCaves(
    SilexgisProtectedCavesQuestion question,
  ) async {
    asked.add(question);
    onAsked?.call();
    return answer;
  }
}
