import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';

import 'schema_snapshots.dart';

/// An invented installation, by the key its marks are kept under.
const inventedInstallation = 'invented-installation';

/// Marks [uuid] on this phone as an installation's download would: its exact
/// location is guarded, or no longer is.
Future<void> markProtection(
  AppDatabase db,
  Uuid uuid, {
  bool on = true,
  DateTime? at,
  String serverKey = inventedInstallation,
}) => db
    .into(db.locationProtection)
    .insertOnConflictUpdate(
      LocationProtectionCompanion.insert(
        entityUuid: uuid,
        serverKey: serverKey,
        isProtected: on,
        serverUpdatedAt: (at ?? DateTime.utc(2026, 10)).microsecondsSinceEpoch,
      ),
    );

/// Leaves this phone as the update that brought the marks does when it had
/// synced with an installation before: caves from there, and no word yet on
/// which are guarded.
Future<void> leaveMarksMissing(AppDatabase db, Uuid cave) => db
    .into(db.silexgisRowRevision)
    .insert(
      SilexgisRowRevisionCompanion.insert(
        profileUuid: inventedInstallation,
        entityUuid: cave,
        entityTable: 'caves',
        revision: '2026-08-20T09:00:00.000Z',
      ),
    );

/// A copy of [db] as the version before the marks left it: the caves, the
/// cursor past them, and no mark.
Future<File> copyFromBeforeTheMarks(AppDatabase db) async {
  final tmp = await Directory.systemTemp.createTemp('protection_v38_');
  addTearDown(() => tmp.delete(recursive: true));
  final file = File(p.join(tmp.path, 'speleo_loc.sqlite'));
  await db.customStatement('VACUUM INTO ?', [file.path]);
  withRawDatabase(file, (d) {
    d
      ..execute('DROP TABLE location_protection')
      ..execute(
        "DELETE FROM configurations WHERE title = 'protection_marks_read'",
      )
      ..userVersion = 38;
  });
  return file;
}
