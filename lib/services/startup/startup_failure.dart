import 'dart:io';

import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:speleoloc/data/source/database/database_file_version.dart';
import 'package:speleoloc/data/source/database/sqlite_failure.dart';
import 'package:speleoloc/services/database_swap/database_file_validator.dart';
import 'package:sqlite3/sqlite3.dart' show SqlError;

/// What kind of failure stopped the app from starting, for a message the
/// caver can act on.
enum StartupFailureKind {
  /// The database was written by a newer app; updating the app opens it.
  databaseTooNew,

  /// The database file is damaged or is not a database at all.
  databaseUnreadable,

  /// SQLite refused something on a file that is not known to be damaged: an
  /// upgrade step that failed, a lock held elsewhere. The upgrade runs in one
  /// transaction, so the file is as it was and a later build can open it.
  databaseError,

  /// The app's files could not be read or written; often a full disk.
  storage,

  /// Anything else.
  unknown,
}

StartupFailureKind classifyStartupFailure(Object error) {
  final cause = error is DriftRemoteException ? error.remoteCause : error;
  final sqlite = sqliteFailureOf(cause);
  if (sqlite != null) return _classifySqlite(sqlite.resultCode);
  return switch (cause) {
    DatabaseTooNewException() => StartupFailureKind.databaseTooNew,
    InvalidDatabaseFileException() => StartupFailureKind.databaseUnreadable,
    FileSystemException() => StartupFailureKind.storage,
    _ => StartupFailureKind.unknown,
  };
}

/// Only damage counts as unreadable, because that kind offers to delete the
/// database. A full disk (the upgrade's journal can take as much room again
/// as the tables it rebuilds) or a refused upgrade step leaves the data
/// intact, and it opens once there is room or the step is mended.
StartupFailureKind _classifySqlite(int resultCode) => switch (resultCode) {
  SqlError.SQLITE_CORRUPT ||
  SqlError.SQLITE_NOTADB => StartupFailureKind.databaseUnreadable,
  SqlError.SQLITE_FULL ||
  SqlError.SQLITE_IOERR ||
  SqlError.SQLITE_CANTOPEN ||
  SqlError.SQLITE_READONLY => StartupFailureKind.storage,
  _ => StartupFailureKind.databaseError,
};
