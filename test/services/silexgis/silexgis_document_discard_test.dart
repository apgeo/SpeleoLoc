import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/change_logger.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/silexgis/model/sync_upload_section.dart';
import 'package:speleoloc/services/silexgis/silexgis_decisions_service.dart';
import 'package:speleoloc/services/silexgis/silexgis_file_copy_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_held_row_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_local_state_repository.dart';
import 'package:speleoloc/services/silexgis/silexgis_profile.dart';
import 'package:speleoloc/services/silexgis/silexgis_staged_upload_repository.dart';
import 'package:speleoloc/services/user_repository.dart';
import 'package:speleoloc/utils/clock.dart';

import 'decisions_fixture.dart';

/// A photo or document the caver throws away from the decisions page: what
/// goes with its rows, and what stays.
void main() {
  const profile = SilexgisProfile(
    profileUuid: 'p-1',
    displayName: 'Clubul Speo Example',
    baseUrl: 'https://club.example.org',
    syncSetId: 'set-1',
  );
  final clock = FakeClock(DateTime.utc(2026, 10, 28, 8));

  late Directory base;
  late AppDatabase db;
  late SilexgisHeldRowRepository heldRows;
  late SilexgisFileCopyRepository copies;
  late SilexgisStagedUploadRepository staged;
  late SilexgisDecisionsService decisions;

  setUp(() async {
    base = await Directory.systemTemp.createTemp('silexgis_discard_');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    late ChangeLogger loggerRef;
    final users = UserRepository(db, () => loggerRef);
    final currentUser = CurrentUserService(
      db,
      users,
      ConfigurationRepository(db),
    );
    await currentUser.initialize();
    final logger = loggerRef = ChangeLogger(db, currentUser, clock: clock);
    heldRows = SilexgisHeldRowRepository(db, clock: clock);
    copies = SilexgisFileCopyRepository(db, clock: clock);
    staged = SilexgisStagedUploadRepository(db, clock: clock);
    decisions = buildDecisionsService(
      db: db,
      logger: logger,
      currentUser: currentUser,
      localState: SilexgisLocalStateRepository(db, clock: clock),
      heldRows: heldRows,
      clock: clock,
      documentsDir: () async => base,
    );
  });
  tearDown(() async {
    await db.close();
    await base.delete(recursive: true);
  });

  /// A document stored as [fileName], with invented bytes, that the
  /// installation refused and the caver now decides about.
  Future<(Uuid, File)> refused(String fileName) async {
    final id = Uuid.v7();
    final file = File('${base.path}/$fileName');
    if (!await file.exists()) {
      await file.parent.create(recursive: true);
      await file.writeAsString('invented bytes of $fileName');
    }
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: id,
            title: 'Invented $id',
            fileName: fileName,
            fileSize: 1,
            fileType: 'photo',
          ).copyWith(updatedAt: Value(clock.nowMs())),
        );
    await heldRows.recordRefused(profile.profileUuid, <SilexgisRefusedEntry>[
      SilexgisRefusedEntry(
        section: SyncUploadSection.documents,
        entityUuid: id,
        entityTable: 'documentation_files',
        wireKind: 'document',
        code: 'validation.invalid',
      ),
    ]);
    return (id, file);
  }

  Future<void> fetched(Uuid id) => copies.register(
    SilexgisFileCopyEntry(
      documentUuid: id,
      heldAs: SilexgisHeldAs.original,
      origin: SilexgisCopyOrigin.server,
      versionId: 'v1',
    ),
  );

  Future<void> stagedFor(Uuid id, SilexgisStagedState state) => staged.write(
    profile.profileUuid,
    SilexgisStagedFile(
      documentUuid: id,
      sha256: 'a' * 64,
      sizeBytes: 1,
      state: state,
      transferId: 'transfer-of-$id',
      expiresAt: '2026-11-04T08:00:00Z',
    ),
  );

  Future<void> throwAway(Uuid id) async {
    final decision = (await decisions.decisions(
      profile.profileUuid,
    )).singleWhere((d) => d.held.entityUuid == id);
    expect(decision.canDelete, isTrue);
    await decisions.delete(profile, decision);
    expect(
      await (db.select(
        db.documentationFiles,
      )..where((t) => t.uuid.equalsValue(id))).getSingleOrNull(),
      isNull,
    );
  }

  test('a fetched copy goes with its file and its register entry', () async {
    final (id, file) = await refused('documentation_files/srv_1_a.jpg');
    await fetched(id);

    await throwAway(id);

    expect(await file.exists(), isFalse);
    expect(await copies.read(id), isNull);
  });

  test('the caver\'s own file goes too, as the question says', () async {
    final (id, file) = await refused('documentation_files/doc_1_own.jpg');

    await throwAway(id);

    expect(await file.exists(), isFalse);
  });

  test('the caver\'s own file another document still names is kept', () async {
    const shared = 'documentation_files/doc_1_shared.jpg';
    final (id, file) = await refused(shared);
    await refused(shared);

    await throwAway(id);

    expect(await file.exists(), isTrue);
  });

  test('a fetched file another document still names is kept', () async {
    const shared = 'documentation_files/srv_1_shared.jpg';
    final (id, file) = await refused(shared);
    await fetched(id);
    await refused(shared);

    await throwAway(id);

    expect(await file.exists(), isTrue);
  });

  test('a fetched copy whose row names a file outside the documentation '
      'folder deletes nothing', () async {
    final (id, file) = await refused('outside.jpg');
    await fetched(id);

    await throwAway(id);

    expect(await file.exists(), isTrue);
  });

  test('bytes still waiting on the server are kept to be withdrawn', () async {
    final (id, _) = await refused('documentation_files/doc_1_staged.jpg');
    await stagedFor(id, SilexgisStagedState.staged);

    await throwAway(id);

    expect(
      (await staged.read(profile.profileUuid, id))!.state,
      SilexgisStagedState.abandoned,
    );
    expect(await staged.abandoned(profile.profileUuid), hasLength(1));
  });

  test('bytes the installation adopted are only forgotten', () async {
    final (id, _) = await refused('documentation_files/doc_1_adopted.jpg');
    await stagedFor(id, SilexgisStagedState.adopted);

    await throwAway(id);

    expect(await staged.read(profile.profileUuid, id), isNull);
  });
}
