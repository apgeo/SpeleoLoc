import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_capabilities.dart';
import 'package:speleoloc/services/silexgis/model/silexgis_problem.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_batch.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_result.dart';
import 'package:speleoloc/services/silexgis/silexgis_contract.dart';
import 'package:speleoloc/services/silexgis/silexgis_exception.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_http.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_sync_api.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_builder.dart';
import 'package:speleoloc/services/silexgis/silexgis_upload_runner.dart';
import 'package:speleoloc/utils/clock.dart';

import 'scripted_client.dart';
import 'token_source.dart';

/// Choosing what to send, sending it, and storing what comes back.
void main() {
  const profile = 'profile-a';
  const setId = 'set-1';

  late AppDatabase db;
  late SilexgisLocalStateRepository localState;
  late SilexgisHeldRowRepository heldRows;
  late SilexgisUploadBuilder builder;
  final clock = FakeClock(DateTime.utc(2026, 9, 1, 12));

  final areaId = Uuid.v7();
  final caveId = Uuid.v7();
  final caveAreaId = Uuid.v7();
  final placeId = Uuid.v7();
  final entranceId = Uuid.v7();

  const capabilities = SilexgisCapabilities(
    contractVersion: 1,
    pageSizeMax: 500,
    uploadRowsMax: 500,
    features: <String>['download', 'upload'],
  );

  setUp(() {
    clock.set(DateTime.utc(2026, 9, 1, 12));
    db = AppDatabase.forTesting(NativeDatabase.memory());
    localState = SilexgisLocalStateRepository(db, clock: clock);
    heldRows = SilexgisHeldRowRepository(db, clock: clock);
    builder = SilexgisUploadBuilder(
      db: db,
      localState: localState,
      heldRows: heldRows,
      profileUuid: profile,
    );
  });
  tearDown(() => db.close());

  /// A row the two sides have already agreed about: the revision the device
  /// last saw, and the row's own stamp at that moment.
  Future<void> known(
    Uuid uuid, {
    required String table,
    String? kind,
    String revision = '2026-08-28T09:00:00.000Z',
    int? localUpdatedAt,
  }) => localState.writeRevision(
    profile,
    uuid,
    entityTable: table,
    revision: revision,
    wireKind: kind,
    localUpdatedAt: localUpdatedAt,
  );

  Future<void> insertArea({int? updatedAt}) => db
      .into(db.surfaceAreas)
      .insert(
        SurfaceArea(
          uuid: areaId,
          title: 'Bucegi',
          generalAreaIdentifier: 'BV',
          updatedAt: updatedAt,
        ),
      );

  Future<void> insertCave({int? updatedAt, Uuid? area}) => db
      .into(db.caves)
      .insert(
        Cave(
          uuid: caveId,
          title: 'Peștera Mică',
          surfaceAreaUuid: area ?? areaId,
          caveLocalIndex: 'C7',
          updatedAt: updatedAt,
        ),
      );

  Future<void> insertPlace(
    Uuid uuid, {
    required String title,
    bool entrance = false,
    Uuid? caveArea,
    int? updatedAt,
  }) => db
      .into(db.cavePlaces)
      .insert(
        CavePlace(
          uuid: uuid,
          title: title,
          caveUuid: caveId,
          caveAreaUuid: caveArea,
          placeCodeIdentifier: 'AB-0007',
          latitude: 45.531,
          longitude: 25.441,
          isEntrance: entrance ? 1 : 0,
          isMainEntrance: entrance ? 1 : 0,
          updatedAt: updatedAt,
        ),
      );

  group('what travels', () {
    test('nothing, on a device that has never synced', () async {
      // Every local row is outside anything this installation holds. A profile
      // being configured is not a reason to push a caver's whole dataset to
      // the club's server.
      await insertArea();
      await insertCave();
      await insertPlace(placeId, title: 'Sala Mare');

      expect(await builder.build(), isEmpty);
    });

    test('a new place inside a cave the server already holds', () async {
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
      clock.advance(const Duration(minutes: 5));
      await insertPlace(placeId, title: 'Sala Mare', updatedAt: clock.nowMs());

      final pending = await builder.build();
      expect(pending.map((p) => p.entityUuid), <Uuid>[placeId]);
      final row = pending.single.row;
      expect(row.isNew, isTrue);
      expect(row.baseRevision, isNull);
      expect(row.toJson()['parentId'], caveId.toString());
      expect(row.kind, SyncUploadKind.generic);
    });

    test('a new cave under a known area, and the places inside it', () async {
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      clock.advance(const Duration(minutes: 5));
      await insertCave(updatedAt: clock.nowMs());
      await insertPlace(placeId, title: 'Sala Mare', updatedAt: clock.nowMs());

      final pending = await builder.build();
      // Containment order: the cave before the place that hangs under it,
      // because a batch is applied in the order it is given.
      expect(pending.map((p) => p.entityUuid), <Uuid>[caveId, placeId]);
    });

    test('not a cave whose area the server has never seen', () async {
      // Putting a new root on the server is a deliberate act, made by adding
      // it to the sync set — not a side effect of surveying somewhere new.
      await insertArea();
      await insertCave();
      await insertPlace(placeId, title: 'Sala Mare');
      expect(await builder.build(), isEmpty);
    });

    test('a new cave and its area, once the caver asks for them', () async {
      // Off by default; on, this is the only way a genuinely new cave ever
      // reaches a server, because a selection can only name a root that is
      // already there.
      await insertArea(updatedAt: clock.nowMs());
      await insertCave(updatedAt: clock.nowMs());
      await insertPlace(placeId, title: 'Sala Mare', updatedAt: clock.nowMs());

      final pending = await SilexgisUploadBuilder(
        db: db,
        localState: localState,
        heldRows: heldRows,
        profileUuid: profile,
        uploadsNewRoots: true,
      ).build();

      expect(pending.map((p) => p.entityUuid), <Uuid>[areaId, caveId, placeId]);
      expect(pending.every((p) => p.row.isNew), isTrue);
    });

    test('an unchanged row is not re-sent', () async {
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      clock.advance(const Duration(minutes: 5));
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);

      expect(await builder.build(), isEmpty);
    });

    test(
      'a row edited since it was last sent goes with its base revision',
      () async {
        final t0 = clock.nowMs();
        await insertArea(updatedAt: t0);
        await insertCave(updatedAt: t0);
        await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
        await known(
          caveId,
          table: 'caves',
          kind: 'cave',
          revision: '2026-08-28T09:00:00.000Z',
          localUpdatedAt: t0,
        );
        clock.advance(const Duration(minutes: 5));
        await (db.update(
          db.caves,
        )..where((t) => t.uuid.equalsValue(caveId))).write(
          CavesCompanion(
            title: const Value('Peștera Mică (resurveyed)'),
            updatedAt: Value(clock.nowMs()),
          ),
        );

        final pending = await builder.build();
        expect(pending.map((p) => p.entityUuid), <Uuid>[caveId]);
        expect(pending.single.row.baseRevision, '2026-08-28T09:00:00.000Z');
        expect(pending.single.row.isNew, isFalse);
        expect(pending.single.row.name, 'Peștera Mică (resurveyed)');
      },
    );

    test('a place under a cave area hangs under the area', () async {
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
      clock.advance(const Duration(minutes: 5));
      await db
          .into(db.caveAreas)
          .insert(
            CaveArea(
              uuid: caveAreaId,
              title: 'Galeria',
              caveUuid: caveId,
              updatedAt: clock.nowMs(),
            ),
          );
      await insertPlace(
        placeId,
        title: 'Sala Mare',
        caveArea: caveAreaId,
        updatedAt: clock.nowMs(),
      );

      final pending = await builder.build();
      expect(pending.map((p) => p.entityUuid), <Uuid>[caveAreaId, placeId]);
      // That edge is what decides what guards the place: protection is
      // inherited along containment and along nothing else.
      expect(pending.last.row.toJson()['parentId'], caveAreaId.toString());
    });

    test('a place naming a cave area that does not travel hangs under its '
        'cave', () async {
      // An area of another cave, one this installation has never held: a
      // place sent under it would name a parent the server does not have.
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
      final otherCave = Uuid.v7();
      await db
          .into(db.caves)
          .insert(Cave(uuid: otherCave, title: 'Peștera Alta', updatedAt: t0));
      await db
          .into(db.caveAreas)
          .insert(
            CaveArea(
              uuid: caveAreaId,
              title: 'Galeria',
              caveUuid: otherCave,
              updatedAt: t0,
            ),
          );
      clock.advance(const Duration(minutes: 5));
      await insertPlace(
        placeId,
        title: 'Sala Mare',
        caveArea: caveAreaId,
        updatedAt: clock.nowMs(),
      );

      final pending = await builder.build();
      expect(pending.map((p) => p.entityUuid), <Uuid>[placeId]);
      expect(pending.single.row.toJson()['parentId'], caveId.toString());
    });
  });

  group('a row removed here', () {
    test(
      'becomes a tombstone carrying the revision the device holds',
      () async {
        await known(
          placeId,
          table: 'cave_places',
          kind: 'generic',
          revision: '2026-08-28T09:00:00.000Z',
        );

        final pending = await builder.build();
        expect(pending, hasLength(1));
        expect(pending.single.isDelete, isTrue);
        expect(pending.single.row.baseRevision, '2026-08-28T09:00:00.000Z');
        // Nothing else: the row is being removed, so none of its content is a
        // statement worth making.
        expect(
          pending.single.row.toJson().keys,
          unorderedEquals(<String>[
            'id',
            'kind',
            'baseRevision',
            'deleted',
            'isMain',
          ]),
        );
      },
    );

    test(
      'names the kind it travelled as, which a deleted row cannot say',
      () async {
        // A local delete is physical: once the row is gone nothing here
        // remembers whether it was an entrance, so the kind is kept beside the
        // revision rather than guessed from the table.
        await known(entranceId, table: 'cave_places', kind: 'caveEntrance');
        await known(placeId, table: 'cave_places', kind: 'generic');

        final byId = <Uuid, SyncUploadRow>{
          for (final p in await builder.build()) p.entityUuid: p.row,
        };
        expect(byId[entranceId]!.kind, SyncUploadKind.caveEntrance);
        expect(byId[placeId]!.kind, SyncUploadKind.generic);
      },
    );

    test(
      'falls back to what the table implies when no kind was recorded',
      () async {
        await known(caveId, table: 'caves');
        final pending = await builder.build();
        expect(pending.single.row.kind, SyncUploadKind.cave);
      },
    );

    test(
      'goes child-first, because a removal takes the subtree with it',
      () async {
        await known(caveId, table: 'caves', kind: 'cave');
        await known(placeId, table: 'cave_places', kind: 'generic');

        final pending = await builder.build();
        expect(pending.map((p) => p.entityUuid), <Uuid>[placeId, caveId]);
      },
    );
  });

  group('sending, and what comes back', () {
    late ScriptedClient client;
    late SilexgisUploadRunner runner;

    void arm(List<ScriptedResponse> script) {
      client = ScriptedClient(script);
      runner = SilexgisUploadRunner(
        api: SilexgisSyncApi(
          SilexgisHttp(
            baseUri: Uri.parse('https://club.example.org'),
            tokens: FixedTokenSource(),
            client: client,
          ),
        ),
        builder: builder,
        localState: localState,
        heldRows: heldRows,
        profileUuid: profile,
      );
    }

    ScriptedResponse answer(
      List<Map<String, Object?>> rows, {
      List<Map<String, Object?>> conflicts = const <Map<String, Object?>>[],
      List<Map<String, Object?>> duplicates = const <Map<String, Object?>>[],
      bool replayed = false,
    }) => ScriptedResponse.json(
      path: SilexgisContract.uploadPath(setId),
      json: <String, Object?>{
        'batchId': '<batch>',
        'importBatchId': '<import>',
        'replayed': replayed,
        'written': rows.where((r) => r['status'] != 'conflict').length,
        'refused': rows.where((r) => r['status'] == 'conflict').length,
        'rows': rows,
        'conflicts': conflicts,
        'duplicates': duplicates,
      },
    );

    test('nothing is sent when there is nothing to send', () async {
      arm(<ScriptedResponse>[]);
      final report = await runner.run(setId, capabilities: capabilities);
      expect(report.isEmpty, isTrue);
      expect(client.sent, isEmpty);
    });

    test('a created row stores the revision to send back next time', () async {
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
      clock.advance(const Duration(minutes: 5));
      await insertPlace(placeId, title: 'Sala Mare', updatedAt: clock.nowMs());

      arm(<ScriptedResponse>[
        answer(<Map<String, Object?>>[
          <String, Object?>{
            'id': placeId.toString(),
            'status': 'created',
            'revision': '2026-09-01T12:05:00.000Z',
            'code': null,
            'detail': null,
          },
        ]),
      ]);

      final report = await runner.run(setId, capabilities: capabilities);
      expect(report.written, 1);
      expect(report.refusals, isEmpty);
      expect(
        await localState.readRevision(profile, placeId),
        '2026-09-01T12:05:00.000Z',
      );
      // And a second run has nothing left to say about it.
      expect(await builder.build(), isEmpty);
    });

    test('a row that never carried a stamp goes once, not every run', () async {
      // Rows brought over from an older archive may have no stamp at all.
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
      await insertPlace(placeId, title: 'Sala Mare');

      arm(<ScriptedResponse>[
        answer(<Map<String, Object?>>[
          <String, Object?>{
            'id': placeId.toString(),
            'status': 'created',
            'revision': '2026-09-01T12:05:00.000Z',
            'code': null,
            'detail': null,
          },
        ]),
      ]);
      await runner.run(setId, capabilities: capabilities);

      expect(await builder.build(), isEmpty);
    });

    test(
      'a deleted row forgets its revision, so the tombstone stops',
      () async {
        await known(placeId, table: 'cave_places', kind: 'generic');
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[
            <String, Object?>{
              'id': placeId.toString(),
              'status': 'deleted',
              'revision': '2026-09-01T12:05:00.000Z',
              'code': null,
              'detail': null,
            },
          ]),
        ]);

        await runner.run(setId, capabilities: capabilities);
        expect(await localState.readRevision(profile, placeId), isNull);
        expect(await builder.build(), isEmpty);
      },
    );

    test(
      'a removal of a row already gone there forgets its revision too',
      () async {
        // A row already gone answers `unchanged`. Kept, the revision would
        // send the same removal again on every run.
        await known(placeId, table: 'cave_places', kind: 'generic');
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[
            <String, Object?>{
              'id': placeId.toString(),
              'status': 'unchanged',
              'revision': null,
              'code': null,
              'detail': null,
            },
          ]),
        ]);

        await runner.run(setId, capabilities: capabilities);
        expect(await localState.readRevision(profile, placeId), isNull);
        expect(await builder.build(), isEmpty);
      },
    );

    test('a conflict is kept with the server\'s own row beside it', () async {
      await known(placeId, table: 'cave_places', kind: 'generic');
      arm(<ScriptedResponse>[
        answer(
          <Map<String, Object?>>[
            <String, Object?>{
              'id': placeId.toString(),
              'status': 'conflict',
              'revision': '2026-08-30T09:00:00.000Z',
              'code': 'sync.conflict',
              'detail':
                  'This row changed on the server after you last read it.',
            },
          ],
          conflicts: <Map<String, Object?>>[
            <String, Object?>{
              'id': placeId.toString(),
              'kind': 'generic',
              'featureTypeCode': 'cave_place',
              'name': 'Sala Mare (club)',
              'updatedAt': '2026-08-30T09:00:00.000Z',
              'properties': const <String, Object?>{},
              'parents': const <Object?>[],
            },
          ],
        ),
      ]);

      final report = await runner.run(setId, capabilities: capabilities);
      final refusal = report.refusals.single;
      expect(refusal.isConflict, isTrue);
      expect(refusal.action, SilexgisAction.applyAndResubmit);
      expect(refusal.serverRow?.name, 'Sala Mare (club)');
      expect(refusal.needsReread, isFalse);
      // The revision is not advanced: the device's version was not applied.
      expect(
        await localState.readRevision(profile, placeId),
        '2026-08-28T09:00:00.000Z',
      );
      // The caver decides, with the server's row kept for "use the server's
      // version"; until then the row is not sent again into the same
      // conflict.
      final kept = (await heldRows.readSection(
        profile,
        SyncUploadSection.rows,
      ))[placeId]!;
      expect(kept.isConflict, isTrue);
      expect(kept.awaitsCaver, isTrue);
      expect(kept.isWaiting, isFalse);
      expect(kept.current?['name'], 'Sala Mare (club)');
      expect(await builder.build(), isEmpty);
    });

    test('a conflict with no echo is a row to re-read, not an error', () async {
      // A row that lost and is missing from `conflicts` is one whose position
      // this account may not have — absence, never a blurred stand-in.
      await known(placeId, table: 'cave_places', kind: 'generic');
      arm(<ScriptedResponse>[
        answer(<Map<String, Object?>>[
          <String, Object?>{
            'id': placeId.toString(),
            'status': 'conflict',
            'revision': '2026-08-30T09:00:00.000Z',
            'code': 'sync.conflict',
            'detail': null,
          },
        ]),
      ]);

      final refusal = (await runner.run(
        setId,
        capabilities: capabilities,
      )).refusals.single;
      expect(refusal.serverRow, isNull);
      expect(refusal.needsReread, isTrue);
      final kept = (await heldRows.readSection(
        profile,
        SyncUploadSection.rows,
      ))[placeId]!;
      expect(kept.isConflict, isTrue);
      expect(kept.current, isNull);
      expect(kept.code, 'sync.conflict');
      expect(await builder.build(), isEmpty);
    });

    test('a refusal names the one action that moves it forward', () async {
      await known(placeId, table: 'cave_places', kind: 'generic');
      arm(<ScriptedResponse>[
        answer(<Map<String, Object?>>[
          <String, Object?>{
            'id': placeId.toString(),
            'status': 'rejected',
            'revision': null,
            'code': 'sync.set_unbound',
            'detail': 'This selection names no caving group.',
          },
        ]),
      ]);

      final refusal = (await runner.run(
        setId,
        capabilities: capabilities,
      )).refusals.single;
      // The caver picks a club for the selection and the batch is resent.
      expect(refusal.action, SilexgisAction.surfaceToUser);
      expect(refusal.result.code, SilexgisCodes.setUnbound);
    });

    group('a row refused outright', () {
      /// A cave and a place both sides agreed on, with the place edited here
      /// since.
      Future<void> editedPlace() async {
        final t0 = clock.nowMs();
        await insertArea(updatedAt: t0);
        await insertCave(updatedAt: t0);
        await insertPlace(placeId, title: 'Sala Mare', updatedAt: t0);
        await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
        await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
        await known(placeId, table: 'cave_places', localUpdatedAt: t0);
        clock.advance(const Duration(minutes: 5));
        await (db.update(
          db.cavePlaces,
        )..where((t) => t.uuid.equalsValue(placeId))).write(
          CavePlacesCompanion(
            title: const Value('Sala Mare, renamed'),
            updatedAt: Value(clock.nowMs()),
          ),
        );
      }

      Map<String, Object?> rejected(String code) => <String, Object?>{
        'id': placeId.toString(),
        'status': 'rejected',
        'revision': null,
        'code': code,
        'detail': 'Invented refusal.',
      };

      test('is not sent again when sending it again cannot help', () async {
        await editedPlace();
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[rejected(SilexgisCodes.rowForbidden)]),
        ]);
        final report = await runner.run(setId, capabilities: capabilities);
        expect(report.refusals.single.action, SilexgisAction.stop);

        expect(await builder.build(), isEmpty);
        final held = (await heldRows.readSection(
          profile,
          SyncUploadSection.rows,
        ))[placeId]!;
        expect(held.isRefused, isTrue);
        expect(held.awaitsCaver, isTrue);
        expect(held.code, SilexgisCodes.rowForbidden);
      });

      test('is sent again once the caver edits it', () async {
        await editedPlace();
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[rejected(SilexgisCodes.rowForbidden)]),
        ]);
        await runner.run(setId, capabilities: capabilities);
        clock.advance(const Duration(minutes: 5));
        await (db.update(db.cavePlaces)
              ..where((t) => t.uuid.equalsValue(placeId)))
            .write(CavePlacesCompanion(updatedAt: Value(clock.nowMs())));

        expect((await builder.build()).map((p) => p.entityUuid), <Uuid>[
          placeId,
        ]);
      });

      // Each asks for something this client cannot do for a feature row: a
      // human to tell two rows apart, an administrator to add a kind, or a
      // shape the caver has to change.
      for (final code in <String>[
        SilexgisCodes.idConflict,
        SilexgisCodes.typeUnknown,
        SilexgisCodes.parentNotFound,
        SilexgisCodes.parentRequired,
        SilexgisCodes.geometryInvalid,
      ]) {
        test(
          'is put to the caver, not sent again as it is, after $code',
          () async {
            await editedPlace();
            arm(<ScriptedResponse>[
              answer(<Map<String, Object?>>[rejected(code)]),
            ]);
            final report = await runner.run(setId, capabilities: capabilities);
            final refusal = report.refusals.single;
            expect(refusal.result.code, code);
            // Never "sent again on the next sync": it is not.
            expect(refusal.action, isNot(SilexgisAction.applyAndResubmit));

            expect(await builder.build(), isEmpty);
            final held = (await heldRows.readSection(
              profile,
              SyncUploadSection.rows,
            ))[placeId]!;
            expect(held.isRefused, isTrue);
            expect(held.awaitsCaver, isTrue);
            expect(held.code, code);

            clock.advance(const Duration(minutes: 5));
            await (db.update(db.cavePlaces)
                  ..where((t) => t.uuid.equalsValue(placeId)))
                .write(CavePlacesCompanion(updatedAt: Value(clock.nowMs())));
            expect((await builder.build()).map((p) => p.entityUuid), <Uuid>[
              placeId,
            ]);
          },
        );
      }

      test('a selection with no caving group does not hold the row', () async {
        // The caver mends it on the selection, and the same row then goes.
        await editedPlace();
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[rejected(SilexgisCodes.setUnbound)]),
        ]);
        await runner.run(setId, capabilities: capabilities);

        expect((await builder.build()).map((p) => p.entityUuid), <Uuid>[
          placeId,
        ]);
      });

      for (final code in <String>[
        SilexgisCodes.rowDeleteForbidden,
        SilexgisCodes.rowForbidden,
      ]) {
        test(
          'a removal refused $code gives way to the server\'s row',
          () async {
            await known(placeId, table: 'cave_places', kind: 'generic');
            await localState.writeSetState(
              profile,
              setId,
              cursor: 'c-9',
              setRevision: 1,
            );
            arm(<ScriptedResponse>[
              answer(<Map<String, Object?>>[rejected(code)]),
            ]);
            final report = await runner.run(setId, capabilities: capabilities);
            expect(report.refusals.single.result.code, code);

            expect(await builder.build(), isEmpty);
            expect(await localState.readRevision(profile, placeId), isNull);
            // The row did not change there, so only a read from the beginning
            // brings it back.
            expect(
              (await localState.readSetState(profile, setId)).cursor,
              isNull,
            );
          },
        );
      }

      test('an edit of a row the server does not have goes as new', () async {
        await editedPlace();
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[rejected(SilexgisCodes.rowNotFound)]),
        ]);
        await runner.run(setId, capabilities: capabilities);

        final pending = await builder.build();
        expect(pending.map((p) => p.entityUuid), <Uuid>[placeId]);
        expect(pending.single.row.baseRevision, isNull);
      });

      test(
        'an edit of a row removed there is kept and put to the caver',
        () async {
          await editedPlace();
          arm(<ScriptedResponse>[
            answer(<Map<String, Object?>>[rejected(SilexgisCodes.rowDeleted)]),
          ]);
          await runner.run(setId, capabilities: capabilities);

          expect(await builder.build(), isEmpty);
          expect(await localState.readRevision(profile, placeId), isNull);
          final held = (await heldRows.readSection(
            profile,
            SyncUploadSection.rows,
          ))[placeId]!;
          expect(held.isDeletedOnServer, isTrue);
          expect(await db.select(db.cavePlaces).get(), hasLength(1));
        },
      );

      test('a removal of a row already gone there is done with', () async {
        await known(placeId, table: 'cave_places', kind: 'generic');
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[rejected(SilexgisCodes.rowDeleted)]),
        ]);
        final report = await runner.run(setId, capabilities: capabilities);
        expect(report.refusals, isEmpty);
        expect(await localState.readRevision(profile, placeId), isNull);
        expect(await builder.build(), isEmpty);
      });
    });

    test(
      'a batch over the ceiling is split, each part its own attempt',
      () async {
        final t0 = clock.nowMs();
        await insertArea(updatedAt: t0);
        await insertCave(updatedAt: t0);
        await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
        await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
        clock.advance(const Duration(minutes: 5));
        final ids = <Uuid>[];
        for (var i = 0; i < 5; i++) {
          final id = Uuid.v7();
          ids.add(id);
          await insertPlace(id, title: 'Place $i', updatedAt: clock.nowMs());
        }

        Map<String, Object?> created(Uuid id) => <String, Object?>{
          'id': id.toString(),
          'status': 'created',
          'revision': '2026-09-01T12:05:00.000Z',
          'code': null,
          'detail': null,
        };
        arm(<ScriptedResponse>[
          answer(ids.take(2).map(created).toList()),
          answer(ids.skip(2).take(2).map(created).toList()),
          answer(ids.skip(4).map(created).toList()),
        ]);

        final report = await runner.run(
          setId,
          capabilities: const SilexgisCapabilities(
            contractVersion: 1,
            pageSizeMax: 500,
            uploadRowsMax: 2,
            features: <String>['download', 'upload'],
          ),
        );

        expect(report.batches, 3);
        expect(client.sent, hasLength(3));
        // A batch identifier stands for one attempt: reusing one for different
        // rows would have the server answer with the wrong stored result.
        final batchIds = client.sent
            .map((r) => r.jsonBody['batchId'] as String)
            .toSet();
        expect(batchIds, hasLength(3));
        // And every part states the contract version this build is pinned to.
        for (final sent in client.sent) {
          expect(sent.jsonBody['contractVersion'], SilexgisContract.version);
        }
      },
    );

    test('a duplicate report is carried, and changes no verdict', () async {
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
      clock.advance(const Duration(minutes: 5));
      await insertPlace(placeId, title: 'Sala Mare', updatedAt: clock.nowMs());

      arm(<ScriptedResponse>[
        answer(
          <Map<String, Object?>>[
            <String, Object?>{
              'id': placeId.toString(),
              'status': 'created',
              'revision': '2026-09-01T12:05:00.000Z',
              'code': null,
              'detail': null,
            },
          ],
          duplicates: <Map<String, Object?>>[
            <String, Object?>{
              'id': placeId.toString(),
              'nearby': <Object?>[
                <String, Object?>{
                  'id': Uuid.v7().toString(),
                  'name': 'Avenul Mare',
                  'kind': 'caveEntrance',
                  'distanceMeters': 41.2,
                },
              ],
            },
          ],
        ),
      ]);

      final report = await runner.run(setId, capabilities: capabilities);
      // Every row listed was written and its entry in `rows` says so. Deciding
      // whether the two are the same cave is the caver's, not the server's.
      expect(report.written, 1);
      expect(report.refusals, isEmpty);
      expect(report.duplicates.single.nearby.single.distanceMeters, 41.2);
      expect(
        await localState.readRevision(profile, placeId),
        '2026-09-01T12:05:00.000Z',
      );
    });

    group('an account under review', () {
      Map<String, Object?> heldAnswer(Uuid id, String reviewId) =>
          <String, Object?>{
            'id': id.toString(),
            'status': 'held',
            'revision': null,
            'code': null,
            'detail': null,
            'reviewId': reviewId,
          };

      Future<void> newPlaceUnderKnownCave() async {
        final t0 = clock.nowMs();
        await insertArea(updatedAt: t0);
        await insertCave(updatedAt: t0);
        await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
        await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
        clock.advance(const Duration(minutes: 5));
        await insertPlace(
          placeId,
          title: 'Sala Mare',
          updatedAt: clock.nowMs(),
        );
      }

      test('every upload says the device understands held', () async {
        await newPlaceUnderKnownCave();
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[heldAnswer(placeId, 'review-1')]),
        ]);

        await runner.run(setId, capabilities: capabilities);
        expect(client.sent.single.jsonBody['clientFeatures'], <String>['held']);
      });

      test(
        'a held row keeps no revision, and waits under its review',
        () async {
          await newPlaceUnderKnownCave();
          arm(<ScriptedResponse>[
            answer(<Map<String, Object?>>[heldAnswer(placeId, 'review-1')]),
          ]);

          final report = await runner.run(setId, capabilities: capabilities);
          expect(report.held, 1);
          expect(report.refusals, isEmpty);
          expect(await localState.readRevision(profile, placeId), isNull);

          final held = (await heldRows.readSection(
            profile,
            SyncUploadSection.rows,
          ))[placeId]!;
          expect(held.reviewId, 'review-1');
          expect(held.entityTable, 'cave_places');
          expect(held.isWaiting, isTrue);
        },
      );

      test('an unchanged held row is not sent again', () async {
        await newPlaceUnderKnownCave();
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[heldAnswer(placeId, 'review-1')]),
        ]);
        await runner.run(setId, capabilities: capabilities);

        expect(await builder.build(), isEmpty);
      });

      test(
        'an edited held row is sent, and waits under its new review',
        () async {
          await newPlaceUnderKnownCave();
          arm(<ScriptedResponse>[
            answer(<Map<String, Object?>>[heldAnswer(placeId, 'review-1')]),
          ]);
          await runner.run(setId, capabilities: capabilities);

          clock.advance(const Duration(minutes: 5));
          await (db.update(db.cavePlaces)
                ..where((t) => t.uuid.equalsValue(placeId)))
              .write(CavePlacesCompanion(updatedAt: Value(clock.nowMs())));
          final pending = await builder.build();
          expect(pending.map((p) => p.entityUuid), <Uuid>[placeId]);

          arm(<ScriptedResponse>[
            answer(<Map<String, Object?>>[heldAnswer(placeId, 'review-2')]),
          ]);
          await runner.run(setId, capabilities: capabilities);
          final held = (await heldRows.readSection(
            profile,
            SyncUploadSection.rows,
          ))[placeId]!;
          expect(held.reviewId, 'review-2');
        },
      );

      test('a held removal is not sent again', () async {
        await known(placeId, table: 'cave_places', kind: 'generic');
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[heldAnswer(placeId, 'review-1')]),
        ]);
        await runner.run(setId, capabilities: capabilities);

        expect(
          (await heldRows.readSection(
            profile,
            SyncUploadSection.rows,
          ))[placeId]!.isDelete,
          isTrue,
        );
        expect(await builder.build(), isEmpty);
        // The removal waits on the server, so the revision stays.
        expect(await localState.readRevision(profile, placeId), isNotNull);
      });

      test('any other answer ends the wait', () async {
        await newPlaceUnderKnownCave();
        await heldRows.recordHeld(profile, <SilexgisHeldEntry>[
          SilexgisHeldEntry(
            section: SyncUploadSection.rows,
            entityUuid: placeId,
            entityTable: 'cave_places',
            reviewId: 'review-0',
            // Sent at an older stamp, so the edit since is due.
            sentLocalUpdatedAt: clock.nowMs() - 1,
          ),
        ]);
        arm(<ScriptedResponse>[
          answer(<Map<String, Object?>>[
            <String, Object?>{
              'id': placeId.toString(),
              'status': 'created',
              'revision': '2026-09-01T12:05:00.000Z',
              'code': null,
              'detail': null,
            },
          ]),
        ]);

        await runner.run(setId, capabilities: capabilities);
        expect(
          await heldRows.readSection(profile, SyncUploadSection.rows),
          isEmpty,
        );
      });
    });
  });

  group('an answer lost on the way back', () {
    late _ContractServer server;
    late SilexgisUploadRunner runner;

    // Every row was exchanged earlier; the caver has since renamed the place
    // offline. Edits are the case that breaks: a create sent again is
    // answered `unchanged`, but an edit sent again under a new identifier
    // meets the revision it wrote itself.
    setUp(() async {
      final t0 = clock.nowMs();
      await insertArea(updatedAt: t0);
      await insertCave(updatedAt: t0);
      await insertPlace(placeId, title: 'Sala Mare', updatedAt: t0);
      await known(areaId, table: 'surface_areas', localUpdatedAt: t0);
      await known(caveId, table: 'caves', kind: 'cave', localUpdatedAt: t0);
      await known(
        placeId,
        table: 'cave_places',
        kind: 'generic',
        localUpdatedAt: t0,
      );
      clock.advance(const Duration(minutes: 5));
      await (db.update(
        db.cavePlaces,
      )..where((t) => t.uuid.equalsValue(placeId))).write(
        CavePlacesCompanion(
          title: const Value('Sala Mare, renamed'),
          updatedAt: Value(clock.nowMs()),
        ),
      );

      server = _ContractServer(<String, String>{
        areaId.toString(): '2026-08-28T09:00:00.000Z',
        caveId.toString(): '2026-08-28T09:00:00.000Z',
        placeId.toString(): '2026-08-28T09:00:00.000Z',
      });
      runner = SilexgisUploadRunner(
        api: server,
        builder: builder,
        localState: localState,
        heldRows: heldRows,
        profileUuid: profile,
      );
    });

    Future<int> recordedConflicts() async => (await heldRows.readSection(
      profile,
      SyncUploadSection.rows,
    )).values.where((h) => h.isConflict).length;

    test('is asked for again under the same identifier, and the caver\'s '
        'edit is no conflict', () async {
      server.loseAnswers = 1;
      await expectLater(
        runner.run(setId, capabilities: capabilities),
        throwsA(isA<SilexgisTransportException>()),
      );

      final report = await runner.run(setId, capabilities: capabilities);

      expect(server.sent, hasLength(2));
      expect(server.sent[1].batchId, server.sent[0].batchId);
      expect(server.sent[1].toJson(), server.sent[0].toJson());
      expect(report.replayed, 1);
      expect(report.refusals, isEmpty);
      expect(await recordedConflicts(), 0);
      expect(
        await localState.readRevision(profile, placeId),
        server.revisions[placeId.toString()],
      );
      expect(await builder.build(), isEmpty);
      expect(await localState.readUploadAttempts(profile, setId), isEmpty);
    });

    test('is asked for again from the set it went to, after the caver chose '
        'another', () async {
      server.loseAnswers = 1;
      await expectLater(
        runner.run(setId, capabilities: capabilities),
        throwsA(isA<SilexgisTransportException>()),
      );

      final report = await runner.run('set-2', capabilities: capabilities);

      expect(server.sentTo, <String>[setId, setId]);
      expect(server.sent[1].batchId, server.sent[0].batchId);
      expect(report.replayed, 1);
      expect(await recordedConflicts(), 0);
      expect(await localState.readUploadAttempts(profile, setId), isEmpty);
    });

    test(
      'one this build cannot read is dropped, not met on every run',
      () async {
        await localState.writeUploadAttempt(
          profile,
          setId,
          batchId: 'from-another-version',
          attempt: <String, Object?>{
            'batchId': 'from-another-version',
            'rows': <Object?>[
              <String, Object?>{
                'row': <String, Object?>{'id': placeId.toString(), 'kind': 'x'},
                'entityTable': 'cave_places',
                'entityUuid': placeId.toString(),
              },
            ],
          },
        );

        final report = await runner.run(setId, capabilities: capabilities);

        expect(report.replayed, 0);
        expect(report.written, 1);
        expect(server.sent.single.batchId, isNot('from-another-version'));
        expect(await localState.readUploadAttempts(profile, setId), isEmpty);
      },
    );

    test(
      'one whose rows carry a value of the wrong type is dropped as well',
      () async {
        await localState.writeUploadAttempt(
          profile,
          setId,
          batchId: 'from-another-version',
          attempt: <String, Object?>{
            'batchId': 'from-another-version',
            'clientFeatures': <Object?>['documents'],
            'rows': <Object?>[
              <String, Object?>{
                'row': <String, Object?>{
                  'id': placeId.toString(),
                  'kind': 'generic',
                  'name': 7,
                },
                'entityTable': 'cave_places',
                'entityUuid': placeId.toString(),
                'localUpdatedAt': 'yesterday',
              },
            ],
          },
        );

        final report = await runner.run(setId, capabilities: capabilities);

        expect(report.replayed, 0);
        expect(report.written, 1);
        expect(await localState.readUploadAttempts(profile, setId), isEmpty);
      },
    );

    test('is applied then, when the first one never arrived', () async {
      server.dropRequests = 1;
      await expectLater(
        runner.run(setId, capabilities: capabilities),
        throwsA(isA<SilexgisTransportException>()),
      );

      final report = await runner.run(setId, capabilities: capabilities);

      expect(server.sent.map((b) => b.batchId).toSet(), hasLength(1));
      expect(report.replayed, 0);
      expect(report.written, 1);
      expect(await recordedConflicts(), 0);
      expect(await builder.build(), isEmpty);
    });

    test(
      'is kept for the next run while the server cannot be reached',
      () async {
        server.loseAnswers = 1;
        server.dropRequests = 0;
        await expectLater(
          runner.run(setId, capabilities: capabilities),
          throwsA(isA<SilexgisTransportException>()),
        );
        server.dropRequests = 1;
        await expectLater(
          runner.run(setId, capabilities: capabilities),
          throwsA(isA<SilexgisTransportException>()),
        );
        expect(
          (await localState.readUploadAttempts(
            profile,
            setId,
          )).single['batchId'],
          server.sent.first.batchId,
        );

        await runner.run(setId, capabilities: capabilities);

        expect(server.sent.map((b) => b.batchId).toSet(), hasLength(1));
        expect(await recordedConflicts(), 0);
        expect(await localState.readUploadAttempts(profile, setId), isEmpty);
      },
    );

    test('is let go of once refused whole, and its rows go as new', () async {
      // Nothing of a batch refused whole was written, and sending it again
      // cannot change that, so it is not sent a third time.
      server.dropRequests = 1;
      await expectLater(
        runner.run(setId, capabilities: capabilities),
        throwsA(isA<SilexgisTransportException>()),
      );
      server.refuseNext = const SilexgisProblem(
        status: 400,
        code: SilexgisCodes.validationFailed,
      );

      final report = await runner.run(setId, capabilities: capabilities);

      expect(server.sent, hasLength(3));
      expect(server.sent[2].batchId, isNot(server.sent[0].batchId));
      expect(report.written, 1);
      expect(await localState.readUploadAttempts(profile, setId), isEmpty);
      expect(await builder.build(), isEmpty);
    });

    test('an answer that arrives leaves nothing waiting', () async {
      await runner.run(setId, capabilities: capabilities);
      expect(server.sent, hasLength(1));
      expect(await localState.readUploadAttempts(profile, setId), isEmpty);
    });

    group('stored only in part', () {
      // The place's edit is written there; the cave's meets a later version.
      // Storing the verdicts stops after some of them, as when the app is
      // closed in the middle: the attempt has to stay, so that the next run
      // asks for the same answer and stores the rest of it.
      setUp(() async {
        server.revisions[caveId.toString()] = '2026-08-30T09:00:00.000Z';
        await (db.update(db.caves)..where((t) => t.uuid.equalsValue(caveId)))
            .write(CavesCompanion(updatedAt: Value(clock.nowMs())));
      });

      for (final step in _BrokenHeldRows.steps) {
        test('when storing stops at $step', () async {
          final broken = _BrokenHeldRows(db, clock: clock, failAt: step);
          final firstRunner = SilexgisUploadRunner(
            api: server,
            builder: builder,
            localState: localState,
            heldRows: broken,
            profileUuid: profile,
          );
          await expectLater(
            firstRunner.run(setId, capabilities: capabilities),
            throwsA(isA<_StorageStopped>()),
          );
          expect(broken.failed, isTrue);
          expect(
            await localState.readUploadAttempts(profile, setId),
            hasLength(1),
          );

          final report = await runner.run(setId, capabilities: capabilities);

          expect(server.sent, hasLength(2));
          expect(server.sent[1].batchId, server.sent[0].batchId);
          expect(report.replayed, 1);
          expect(
            await localState.readRevision(profile, placeId),
            server.revisions[placeId.toString()],
          );
          expect(await recordedConflicts(), 1);
          expect(await builder.build(), isEmpty);
          expect(await localState.readUploadAttempts(profile, setId), isEmpty);
        });
      }
    });
  });
}

class _StorageStopped implements Exception {
  const _StorageStopped();
}

/// Held-row storage that stops once, at [failAt], as an app closed in the
/// middle of storing an answer does.
class _BrokenHeldRows extends SilexgisHeldRowRepository {
  _BrokenHeldRows(super.db, {super.clock, required this.failAt});

  static const List<String> steps = <String>[
    'clear',
    'recordHeld',
    'recordConflicts',
    'recordRefused',
  ];

  final String failAt;
  bool failed = false;

  Future<void> _maybeStop(String step) async {
    if (step != failAt || failed) return;
    failed = true;
    throw const _StorageStopped();
  }

  @override
  Future<void> clear(
    String profileUuid,
    SyncUploadSection section,
    Iterable<Uuid> entityUuids,
  ) async {
    await _maybeStop('clear');
    await super.clear(profileUuid, section, entityUuids);
  }

  @override
  Future<void> recordHeld(
    String profileUuid,
    Iterable<SilexgisHeldEntry> entries,
  ) async {
    await _maybeStop('recordHeld');
    await super.recordHeld(profileUuid, entries);
  }

  @override
  Future<void> recordConflicts(
    String profileUuid,
    Iterable<SilexgisConflictEntry> entries,
  ) async {
    await _maybeStop('recordConflicts');
    await super.recordConflicts(profileUuid, entries);
  }

  @override
  Future<void> recordRefused(
    String profileUuid,
    Iterable<SilexgisRefusedEntry> entries,
  ) async {
    await _maybeStop('recordRefused');
    await super.recordRefused(profileUuid, entries);
  }
}

/// An invented installation that keeps the rules a resend depends on: a batch
/// identifier it has applied is answered with its first decisions and writes
/// nothing, and an edit or a removal is arbitrated on its base revision alone.
class _ContractServer extends SilexgisSyncApi {
  _ContractServer(this.revisions)
    : super(
        SilexgisHttp(
          baseUri: Uri.parse('https://club.example.org'),
          tokens: FixedTokenSource(),
        ),
      );

  /// The revision each row has on the server now.
  final Map<String, String> revisions;

  final List<SyncUploadBatch> sent = <SyncUploadBatch>[];

  /// The set each of [sent] went to.
  final List<String> sentTo = <String>[];
  final Map<String, Map<String, Object?>> _answered =
      <String, Map<String, Object?>>{};

  /// Requests that are lost before they arrive.
  int dropRequests = 0;

  /// Batches that are applied and whose answer is lost on the way back.
  int loseAnswers = 0;

  /// A whole-batch refusal for the next request that arrives.
  SilexgisProblem? refuseNext;

  var _writes = 0;

  @override
  Future<SyncUploadResult> upload(String setId, SyncUploadBatch batch) async {
    sent.add(batch);
    sentTo.add(setId);
    if (dropRequests > 0) {
      dropRequests--;
      throw const SilexgisTransportException('connection reset');
    }
    final refusal = refuseNext;
    if (refusal != null) {
      refuseNext = null;
      throw SilexgisProblemException(refusal);
    }
    final stored = _answered[batch.batchId];
    if (stored != null) {
      return SyncUploadResult.fromJson(<String, Object?>{
        ...stored,
        'replayed': true,
      });
    }

    final rows = <Map<String, Object?>>[
      for (final row in batch.rows) _arbitrate(row),
    ];
    final answer = <String, Object?>{
      'batchId': batch.batchId,
      'importBatchId': 'import-${_answered.length}',
      'replayed': false,
      'written': rows.where((r) => r['status'] != 'conflict').length,
      'refused': rows.where((r) => r['status'] == 'conflict').length,
      'rows': rows,
      'conflicts': const <Object?>[],
      'duplicates': const <Object?>[],
    };
    _answered[batch.batchId] = answer;
    if (loseAnswers > 0) {
      loseAnswers--;
      throw const SilexgisTransportException('timed out reading the answer');
    }
    return SyncUploadResult.fromJson(answer);
  }

  Map<String, Object?> _arbitrate(SyncUploadRow row) {
    final current = revisions[row.id];
    final String status;
    if (row.isNew) {
      status = current == null ? 'created' : 'unchanged';
    } else if (row.baseRevision != current) {
      status = 'conflict';
    } else {
      status = row.deleted ? 'deleted' : 'updated';
    }
    if (status == 'created' || status == 'updated') {
      revisions[row.id] = '2026-09-01T12:00:0${_writes++}.000Z';
    } else if (status == 'deleted') {
      revisions.remove(row.id);
    }
    return <String, Object?>{
      'id': row.id,
      'status': status,
      'revision': revisions[row.id],
      'code': status == 'conflict' ? SilexgisCodes.conflict : null,
      'detail': null,
    };
  }
}
