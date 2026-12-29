import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/database_swap_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/settings_database_page.dart';
import 'package:speleoloc/services/database_swap/database_file_restore.dart';
import 'package:speleoloc/services/database_swap/database_file_validator.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/storage/database_file_export_service.dart';
import 'package:speleoloc/services/storage/database_snapshot_exporter.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/fake_file_picker.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The page that can replace everything on the device: a declined question or
/// a cancelled picker changes nothing, a sync run blocks it, a failed restore
/// leaves the page standing, and the copy says where it went. The restore and
/// the export are stand-ins, so nothing is replaced and no app restarts.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FakeRestore restore;
  late _FakeExporter exporter;
  late FakeFilePicker picker;
  late bool syncRunning;

  setUp(() {
    syncRunning = false;
    restore = _FakeRestore();
    exporter = _FakeExporter();
    picker = FakeFilePicker();
    FilePicker.platform = picker;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        liveDatabaseSwapProvider.overrideWithValue(
          LiveDatabaseSwap(isSyncRunning: () => syncRunning),
        ),
        databaseFileRestoreProvider.overrideWithValue(restore),
        databaseSnapshotExporterProvider.overrideWithValue(exporter),
      ],
    );
    initRootContainer(container);
    // Built outside the test's fake clock, which its database work must not
    // be tied to.
    container.read(caveRepositoryProvider);
  });

  tearDown(() async {
    await LocServ.inst.setLocale('en');
    container.dispose();
    await db.close();
  });

  String t(String key) => LocServ.inst.t(key);

  Future<void> wait(WidgetTester tester) async {
    await settleWithRealTime(tester, rounds: 4);
    await tester.pumpAndSettle();
  }

  Future<void> tapAndWait(WidgetTester tester, String key) async {
    await tester.tap(find.text(t(key)));
    await wait(tester);
  }

  Future<void> open(WidgetTester tester) async {
    await pumpScreenWithToasts(tester, container, const SettingsDatabasePage());
  }

  group('a copy of the database', () {
    testWidgets('says where it was saved', (tester) async {
      exporter.result = () async => '/invented/copy.sqlite';
      await open(tester);
      await tapAndWait(tester, 'export_db');

      expect(
        find.text('${t('database_export_success')}: /invented/copy.sqlite'),
        findsOneWidget,
      );
      await drainToasts(tester);
    });

    testWidgets('says nothing when the save dialog is cancelled', (
      tester,
    ) async {
      await open(tester);
      await tapAndWait(tester, 'export_db');

      expect(exporter.calls, 1);
      expect(find.textContaining(t('database_export_success')), findsNothing);
      expect(find.text(t('database_export_failed')), findsNothing);
    });

    testWidgets('that fails says so without the cause', (tester) async {
      exporter.result = () async =>
          throw const FileSystemException('disk full');
      await open(tester);
      await tapAndWait(tester, 'export_db');

      expect(find.text(t('database_export_failed')), findsOneWidget);
      expect(find.textContaining('disk full'), findsNothing);
      await drainToasts(tester);
    });

    testWidgets('with no database file yet says so', (tester) async {
      exporter.result = () async => throw const DatabaseFileMissingException();
      await open(tester);
      await tapAndWait(tester, 'export_db');

      expect(find.text(t('database_file_not_found')), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('can be made from the question before a restore, which then '
        'still asks', (tester) async {
      exporter.result = () async => '/invented/copy.sqlite';
      await open(tester);
      await tapAndWait(tester, 'restore_db_from_file');
      await tapAndWait(tester, 'export_copy_first');

      expect(exporter.calls, 1);
      expect(
        find.text(t('confirm_restore_database_from_file')),
        findsOneWidget,
      );
      expect(picker.pickFilesCalls, 0);
      await tapAndWait(tester, 'cancel');
      expect(picker.pickFilesCalls, 0);
      expect(restore.picked, isEmpty);
      await drainToasts(tester);
    });
  });

  group('restore', () {
    Future<void> confirm(WidgetTester tester) async {
      await tapAndWait(tester, 'restore_db_from_file');
      await tapAndWait(tester, 'yes');
    }

    testWidgets('with the file dialog cancelled restores nothing', (
      tester,
    ) async {
      await open(tester);
      await confirm(tester);

      expect(picker.pickFilesCalls, 1);
      expect(restore.picked, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SettingsDatabasePage), findsOneWidget);
    });

    testWidgets('of a file that is no database says why, closes the progress '
        'dialog and keeps the page', (tester) async {
      picker.filePath = '/invented/notes.sqlite';
      restore.error = const InvalidDatabaseFileException(
        InvalidDatabaseFileReason.notADatabase,
      );
      await open(tester);
      await confirm(tester);

      expect(restore.picked, ['/invented/notes.sqlite']);
      expect(
        find.text(
          '${t('database_restore_failed')}: '
          '${t('database_file_not_a_database')}',
        ),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SettingsDatabasePage), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('is refused while a sync runs, before anything is asked', (
      tester,
    ) async {
      syncRunning = true;
      await open(tester);
      await tapAndWait(tester, 'restore_db_from_file');

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(t('database_swap_sync_running')), findsOneWidget);
      expect(picker.pickFilesCalls, 0);
      await drainToasts(tester);
    });
  });

  group('reinitialize', () {
    testWidgets('is refused while a sync runs, in Romanian too', (
      tester,
    ) async {
      await tester.runAsync(() => LocServ.inst.setLocale('ro'));
      syncRunning = true;
      await open(tester);
      await tapAndWait(tester, 'reinitialize_db');

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(t('database_swap_sync_running')), findsOneWidget);
      await drainToasts(tester);
    });

    testWidgets('declined at either question keeps the data', (tester) async {
      final caves = container.read(caveRepositoryProvider);
      await tester.runAsync(() => caves.addCave('Invented cave'));
      await open(tester);

      await tapAndWait(tester, 'reinitialize_db');
      await tapAndWait(tester, 'cancel');
      expect(find.byType(AlertDialog), findsNothing);

      await tapAndWait(tester, 'reinitialize_db');
      await tapAndWait(tester, 'yes');
      await tapAndWait(tester, 'cancel');
      expect(find.byType(AlertDialog), findsNothing);

      final left = await tester.runAsync(caves.getCaves);
      expect(left!.map((c) => c.title), ['Invented cave']);
    });
  });
}

class _FakeRestore implements DatabaseFileRestore {
  final List<String> picked = [];
  Object? error;

  @override
  Future<void> restoreFrom(File file) async {
    picked.add(file.path);
    throw error ?? StateError('no restore in this test');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeExporter implements DatabaseSnapshotExporter {
  /// What the next export does; by default the save dialog is cancelled.
  Future<String?> Function() result = () async => null;
  int calls = 0;

  @override
  Future<String?> export({
    required String folderDialogTitle,
    required String saveDialogTitle,
  }) {
    calls++;
    return result();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
