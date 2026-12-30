import 'package:drift/drift.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/data/source/database/database_file_version.dart';
import 'package:speleoloc/data/source/database/migrations/migrations.dart';
import 'package:speleoloc/data/source/database/migrations/schema_migration.dart';

/// Brings a database stamped [from] up to [to] by applying every step of
/// [schemaMigrations] that [SchemaMigration.shouldApply] selects.
///
/// The steps and the new `user_version` are written in one transaction.
/// Drift wraps nothing and stamps the version only after `beforeOpen` has
/// run too, so an upgrade cut short by a kill or a throwing step used to
/// leave a half-upgraded file still stamped [from], and the next open re-ran
/// steps that cannot run twice. Cut short now, the file stays exactly as it
/// was and the next open starts over.
///
/// Foreign keys are off for the whole run, set before the transaction
/// because the pragma does nothing inside one: steps drop and recreate
/// tables other tables point at, and `beforeOpen` turns the checks back on.
///
/// Drift calls this for a file stamped above [to] as well; such a file comes
/// from a newer app and is refused with [DatabaseTooNewException] before
/// anything is written, so drift does not stamp it down.
///
/// Drift does not call it for a file already stamped [to]; the app calls it
/// then too, for the few such files that still need steps, and nothing is
/// written for any other.
Future<void> upgradeSchema(
  AppDatabase db,
  Migrator migrator, {
  required int from,
  required int to,
}) async {
  if (from > to) {
    throw DatabaseTooNewException(fileVersion: from, supportedVersion: to);
  }
  final start = await _versionToUpgradeFrom(db, from);
  if (start == to) return;
  await db.customStatement('PRAGMA foreign_keys = OFF');
  await db.transaction(() async {
    for (final m in schemaMigrations) {
      if (m.shouldApply(start)) {
        await m.apply(db, migrator);
      }
    }
    await db.customStatement('PRAGMA user_version = $to');
  });
}

/// Development builds stamped 37, and then 38, for a few hours before the
/// steps from 35 to 38 were folded into the one step to 37. So a file can
/// carry 37 without the table of archive rows held for a decision, which only
/// the last of those steps made, and without other parts of the folded step;
/// or carry 38 without the table the present step to 38 makes. Such a file is
/// upgraded as one at 36: the steps from there do nothing a second time, so
/// running them again completes the file.
Future<int> _versionToUpgradeFrom(AppDatabase db, int stamped) async {
  final madeByStep = switch (stamped) {
    37 => 'archive_held_row',
    38 => 'cave_model_placement',
    _ => null,
  };
  if (madeByStep == null) return stamped;
  final found = await db
      .customSelect(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
        variables: [Variable.withString(madeByStep)],
      )
      .get();
  return found.isEmpty ? 36 : stamped;
}
