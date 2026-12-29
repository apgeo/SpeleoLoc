import 'package:speleoloc/data/source/database/database_file_version.dart'
    show DatabaseTooNewException;
import 'package:speleoloc/data/source/database/test_database_loader.dart'
    show TestDatabaseUnavailableException;
import 'package:speleoloc/services/archive/archive_models.dart'
    show SelectedCavesArchiveException;
import 'package:speleoloc/services/database_swap/database_file_validator.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';
import 'package:speleoloc/utils/localization.dart';

/// What to tell the user when a picked database file or archive could not
/// replace the live database: the [headlineKey] message, followed by the cause
/// when it is one the app knows how to explain. Any other error stays out of
/// the message; the caller logs it.
String databaseFileFailureText(String headlineKey, Object error) {
  final headline = LocServ.inst.t(headlineKey);
  final cause = _knownCauseText(error);
  return cause == null ? headline : '$headline: $cause';
}

String? _knownCauseText(Object error) => switch (error) {
  DatabaseTooNewException() => LocServ.inst.t('database_file_too_new', {
    'file': '${error.fileVersion}',
    'app': '${error.supportedVersion}',
  }),
  InvalidDatabaseFileException(
    reason: InvalidDatabaseFileReason.notADatabase,
  ) =>
    LocServ.inst.t('database_file_not_a_database'),
  InvalidDatabaseFileException(reason: InvalidDatabaseFileReason.notThisApp) =>
    LocServ.inst.t('database_file_not_this_app'),
  InvalidDatabaseFileException(reason: InvalidDatabaseFileReason.damaged) =>
    LocServ.inst.t('database_file_damaged'),
  InvalidDatabaseFileException(
    reason: InvalidDatabaseFileReason.selectedCavesOnly,
  ) ||
  SelectedCavesArchiveException() => LocServ.inst.t(
    'database_file_selected_caves_only',
  ),
  SyncRunActiveException() => LocServ.inst.t('database_swap_sync_running'),
  DatabaseRestorePendingException() => LocServ.inst.t(
    'database_swap_restore_pending',
  ),
  TestDatabaseUnavailableException() => LocServ.inst.t(
    'test_database_not_bundled',
  ),
  _ => null,
};
