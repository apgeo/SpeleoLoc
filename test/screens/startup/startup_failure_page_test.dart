import 'dart:async';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/database_file_version.dart';
import 'package:speleoloc/screens/startup/startup_failure_page.dart';
import 'package:speleoloc/services/startup/startup_recovery.dart';
import 'package:speleoloc/services/storage/database_file_export_service.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;

/// The page shown when the app could not start, on its own: what each of its
/// buttons does with the recovery it was given, beyond what the bootstrap
/// tests cover. Nothing here opens a real database.
void main() {
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late _Recovery recovery;
  late int retries;
  Object? retryError;

  String t(String key) => LocServ.inst.t(key);

  final unreadable = SqliteException(
    extendedResultCode: 26,
    message: 'invented: not a database',
  );

  setUp(() {
    recovery = _Recovery();
    retries = 0;
    retryError = null;
  });

  Future<void> show(WidgetTester tester, Object error) async {
    await tester.pumpWidget(
      MaterialApp(
        home: StartupFailurePage(
          error: error,
          recovery: recovery,
          onRetry: () async {
            retries++;
            if (retryError case final failure?) throw failure;
          },
        ),
      ),
    );
  }

  testWidgets('a database an upgrade step could not change names that, and '
      'offers no reset', (tester) async {
    await show(
      tester,
      SqliteException(extendedResultCode: 5, message: 'invented: busy'),
    );

    expect(find.text(t('startup_failed_database_error')), findsOneWidget);
    expect(find.text(t('startup_export_database')), findsOneWidget);
    expect(find.text(t('startup_retry')), findsOneWidget);
    expect(find.text(t('startup_reset_app_data')), findsNothing);
  });

  testWidgets('the details are folded away until asked for', (tester) async {
    await show(tester, StateError('invented: detail text'));

    expect(find.textContaining('invented: detail text'), findsNothing);
    await tester.tap(find.text(t('startup_failed_details')));
    await tester.pumpAndSettle();

    expect(find.textContaining('invented: detail text'), findsOneWidget);
  });

  testWidgets('an export the caver cancels says nothing', (tester) async {
    recovery.exportAnswer = null;
    await show(tester, unreadable);

    await tester.tap(find.text(t('startup_export_database')));
    await tester.pumpAndSettle();

    expect(recovery.exports, 1);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('an export that finds no database file says so', (tester) async {
    recovery.exportError = const DatabaseFileMissingException();
    await show(tester, unreadable);

    await tester.tap(find.text(t('startup_export_database')));
    await tester.pumpAndSettle();

    expect(find.text(t('database_file_not_found')), findsOneWidget);
  });

  testWidgets('an export that fails says so without the exception text', (
    tester,
  ) async {
    recovery.exportError = StateError('invented: secret detail');
    await show(tester, unreadable);

    await tester.tap(find.text(t('startup_export_database')));
    await tester.pumpAndSettle();

    expect(find.text(t('database_export_failed')), findsOneWidget);
    expect(find.textContaining('secret detail'), findsNothing);
    // The page stays usable.
    expect(
      tester
          .widget<FilledButton>(
            find.ancestor(
              of: find.text(t('startup_export_database')),
              matching: find.bySubtype<FilledButton>(),
            ),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('while an export runs nothing else can be started', (
    tester,
  ) async {
    final gate = recovery.exportGate = Completer<void>();
    await show(tester, unreadable);

    await tester.tap(find.text(t('startup_export_database')));
    await tester.pump();

    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    for (final label in [
      'startup_export_database',
      'startup_retry',
      'startup_reset_app_data',
    ]) {
      final button = find.ancestor(
        of: find.text(t(label)),
        matching: find.bySubtype<ButtonStyleButton>(),
      );
      expect(
        tester.widget<ButtonStyleButton>(button).onPressed,
        isNull,
        reason: label,
      );
    }

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('Retry calls the start-up again', (tester) async {
    retryError = const DatabaseTooNewException(
      fileVersion: 99,
      supportedVersion: 37,
    );
    await show(tester, const FormatException('invented'));

    await tester.tap(find.text(t('startup_retry')));
    await tester.pumpAndSettle();

    expect(retries, 1);
    expect(find.text(t('startup_failed_database_too_new')), findsOneWidget);
  });

  testWidgets('a reset that fails keeps the page, shows the new error and '
      'does not start again', (tester) async {
    recovery.resetError = StateError('invented: cannot delete');
    await show(tester, unreadable);

    await tester.tap(find.text(t('startup_reset_app_data')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('startup_reset_delete')));
    await tester.pumpAndSettle();

    expect(recovery.resets, 1);
    expect(retries, 0);
    expect(find.text(t('startup_failed_unknown')), findsOneWidget);
    // Not a damaged database any more, so no offer to delete it again.
    expect(find.text(t('startup_reset_app_data')), findsNothing);
  });

  testWidgets('an export before the reset that fails still asks again', (
    tester,
  ) async {
    recovery.exportError = StateError('invented: no room');
    await show(tester, unreadable);

    await tester.tap(find.text(t('startup_reset_app_data')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t('startup_reset_export_first')));
    await tester.pumpAndSettle();

    expect(find.text(t('startup_reset_confirm')), findsOneWidget);
    expect(recovery.resets, 0);
  });
}

class _Recovery implements StartupRecovery {
  int exports = 0;
  int resets = 0;
  String? exportAnswer = '/invented/export.sqlite';
  Object? exportError;
  Object? resetError;
  Completer<void>? exportGate;

  @override
  Future<String?> exportDatabase() async {
    exports++;
    await exportGate?.future;
    if (exportError case final error?) throw error;
    return exportAnswer;
  }

  @override
  Future<void> resetAppData() async {
    resets++;
    if (resetError case final error?) throw error;
  }
}
