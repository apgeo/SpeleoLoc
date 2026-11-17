import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:sqlite3/sqlite3.dart' show SqlExtendedError, SqliteException;

/// The SQLite error behind [error], or null when [error] did not come from
/// SQLite. The app's database runs on a background isolate, which hands its
/// errors over wrapped, so the type alone does not tell.
SqliteException? sqliteFailureOf(Object error) {
  final cause = error is DriftRemoteException ? error.remoteCause : error;
  return cause is SqliteException ? cause : null;
}

/// Whether [error] is a write refused because a different row already holds
/// a unique key (or the primary key) it would claim.
///
/// Other constraint failures share the primary result code but are not a
/// clash between two rows: a trigger's RAISE, for one, can stand for anything.
bool isUniqueKeyCollision(Object error) =>
    switch (sqliteFailureOf(error)?.extendedResultCode) {
      SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE ||
      SqlExtendedError.SQLITE_CONSTRAINT_PRIMARYKEY => true,
      _ => false,
    };
