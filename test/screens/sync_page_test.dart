import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/sync_dashboard_page.dart';
import 'package:speleoloc/screens/settings/sync_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/sync/archive_held_row_repository.dart';
import 'package:speleoloc/services/sync/sync_archive_service.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/counting_geometry_sweeper.dart';
import '../support/fake_file_picker.dart';
import '../support/pump_app.dart';

/// The archive sync page exports and imports archives by hand. The archive
/// service and the file dialogs are fakes: nothing here reads or writes a
/// real archive, and no server is involved.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  late AppDatabase db;
  late _FakeArchives archives;
  late _FakeHeldRows held;
  late FakeFilePicker picker;
  late CountingGeometrySweeper sweeper;
  late ProviderContainer container;

  String t(String key) => LocServ.inst.t(key);

  setUp(() {
    picker = FakeFilePicker();
    FilePicker.platform = picker;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    archives = _FakeArchives();
    held = _FakeHeldRows();
    sweeper = CountingGeometrySweeper();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        syncArchiveServiceProvider.overrideWithValue(archives),
        archiveHeldRowRepositoryProvider.overrideWithValue(held),
        caveGeometrySweeperProvider.overrideWithValue(sweeper),
      ],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  Future<void> open(WidgetTester tester, {bool embedded = false}) {
    // Tall enough for the whole list: the buttons sit below the fold.
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return pumpScreen(tester, container, SyncPage(embedded: embedded));
  }

  Future<void> tapAndWait(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await settleWithRealTime(tester, rounds: 3);
  }

  /// The elevated button showing [label]; with an icon it is a subtype.
  Finder labelled(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ElevatedButton>(),
  );

  Finder exportButton() => labelled(t('sync_export'));

  /// The page's import button; the confirmation dialog has one of its own.
  Finder importButton() => labelled(t('sync_import'));

  testWidgets('shows what the sync does, both export choices on, automatic '
      'conflict handling, and nothing waiting', (tester) async {
    await open(tester);

    expect(find.text(t('sync_title')), findsOneWidget);
    expect(find.text(t('sync_description')), findsOneWidget);
    expect(
      tester
          .widgetList<SwitchListTile>(find.byType(SwitchListTile))
          .map((s) => s.value),
      [true, true],
    );
    expect(find.text(t('sync_conflict_mode_auto')), findsOneWidget);
    expect(find.byIcon(Icons.rule), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('says how many records wait for a decision', (tester) async {
    held.count = 3;
    await open(tester);

    expect(
      find.text(
        LocServ.inst.plural('archive_decisions_waiting', 3, {'count': '3'}),
      ),
      findsOneWidget,
    );
  });

  testWidgets('embedded, it is only the body', (tester) async {
    await pumpScreen(
      tester,
      container,
      const Scaffold(body: SyncPage(embedded: true)),
    );

    expect(find.byType(AppBar), findsNothing);
    expect(exportButton(), findsOneWidget);
  });

  group('export', () {
    testWidgets('writes into the chosen folder with the switches as set and '
        'shows where the archive went', (tester) async {
      picker.directoryPath = '/invented/out';
      await open(tester);

      await tester.tap(
        find.widgetWithText(SwitchListTile, t('include_documentation_files')),
      );
      await tapAndWait(tester, exportButton());

      expect(archives.exports, hasLength(1));
      expect(archives.exports.single.dir, '/invented/out');
      expect(archives.exports.single.documentation, isFalse);
      expect(archives.exports.single.rasterMaps, isTrue);
      expect(
        find.text('${t('sync_export_success')}: /invented/out/invented.zip'),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('a cancelled folder dialog exports nothing and says nothing', (
      tester,
    ) async {
      picker.directoryPath = null;
      await open(tester);

      await tapAndWait(tester, exportButton());

      expect(picker.getDirectoryPathCalls, 1);
      expect(archives.exports, isEmpty);
      expect(find.textContaining(t('sync_export_success')), findsNothing);
    });

    testWidgets('a failure says so without the exception text, and the page '
        'works again', (tester) async {
      picker.directoryPath = '/invented/out';
      archives.exportError = StateError('invented: disk on fire');
      await open(tester);

      await tapAndWait(tester, exportButton());

      expect(find.text(t('sync_export_failed')), findsOneWidget);
      expect(find.textContaining('disk on fire'), findsNothing);
      expect(
        tester.widget<ElevatedButton>(exportButton()).onPressed,
        isNotNull,
      );
    });

    testWidgets('while it runs the buttons and switches are off and progress '
        'shows', (tester) async {
      picker.directoryPath = '/invented/out';
      final gate = archives.exportGate = Completer<void>();
      await open(tester);

      await tapAndWait(tester, exportButton());

      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.widget<ElevatedButton>(exportButton()).onPressed, isNull);
      expect(tester.widget<ElevatedButton>(importButton()).onPressed, isNull);
      expect(
        tester
            .widgetList<SwitchListTile>(find.byType(SwitchListTile))
            .every((s) => s.onChanged == null),
        isTrue,
      );

      gate.complete();
      await settleWithRealTime(tester, rounds: 3);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });
  });

  group('import', () {
    testWidgets('a cancelled file dialog imports nothing', (tester) async {
      picker.filePath = null;
      await open(tester);

      await tapAndWait(tester, importButton());

      expect(picker.pickFilesCalls, 1);
      expect(find.text(t('sync_import_confirm_title')), findsNothing);
      expect(archives.imports, isEmpty);
    });

    testWidgets('asks before importing, and declining imports nothing', (
      tester,
    ) async {
      picker.filePath = '/invented/in/archive.zip';
      await open(tester);

      await tapAndWait(tester, importButton());
      expect(find.text(t('sync_import_confirm_title')), findsOneWidget);
      await tapAndWait(tester, find.text(t('cancel')));
      await tester.pumpAndSettle();

      expect(archives.imports, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a confirmed import reports what it did, and asks about '
        'conflicts only in manual mode', (tester) async {
      picker.filePath = '/invented/in/archive.zip';
      archives.report = const SyncImportReport(
        rowsInserted: 4,
        rowsUpdated: 2,
        rowsSkipped: 0,
        deletesApplied: 1,
        changeLogMerged: 7,
        filesCopied: 3,
        filesSkipped: 0,
        warnings: [],
      );
      await open(tester);

      await tapAndWait(tester, importButton());
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, t('sync_import')),
      );

      expect(archives.imports.single.path, '/invented/in/archive.zip');
      expect(archives.imports.single.hadResolver, isFalse);
      expect(archives.imports.single.heldBack, isTrue);
      expect(sweeper.sweeps, 1);
      expect(
        find.textContaining(
          '${t('sync_import_success')}: +4 / ~2 / -1 '
          '(7 ${t('change_log')}, 3 ${t('files')})',
        ),
        findsOneWidget,
      );

      archives.imports.clear();
      await tapAndWait(tester, find.text(t('sync_conflict_mode_manual')));
      await tapAndWait(tester, importButton());
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, t('sync_import')),
      );

      expect(archives.imports.single.hadResolver, isTrue);
    });

    testWidgets('an archive that would delete records asks first; keeping '
        'imports nothing', (tester) async {
      picker.filePath = '/invented/in/archive.zip';
      archives.holdBack = const SyncImportReport(
        rowsInserted: 1,
        rowsUpdated: 1,
        rowsSkipped: 0,
        deletesApplied: 5,
        changeLogMerged: 0,
        filesCopied: 0,
        filesSkipped: 0,
        warnings: [],
      );
      await open(tester);

      await tapAndWait(tester, importButton());
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, t('sync_import')),
      );
      expect(find.text(t('sync_deletions_title')), findsOneWidget);
      await tapAndWait(tester, find.text(t('sync_deletions_keep')));

      expect(archives.imports, hasLength(1));
      expect(find.text(t('sync_import_cancelled')), findsOneWidget);
    });

    testWidgets('allowing the deletions imports again, without holding them '
        'back', (tester) async {
      picker.filePath = '/invented/in/archive.zip';
      archives.holdBack = const SyncImportReport(
        rowsInserted: 0,
        rowsUpdated: 0,
        rowsSkipped: 0,
        deletesApplied: 5,
        changeLogMerged: 0,
        filesCopied: 0,
        filesSkipped: 0,
        warnings: [],
      );
      await open(tester);

      await tapAndWait(tester, importButton());
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, t('sync_import')),
      );
      await tapAndWait(tester, find.text(t('sync_deletions_apply')));

      expect(archives.imports.map((i) => i.heldBack), [true, false]);
      expect(find.textContaining(t('sync_import_success')), findsOneWidget);
    });

    testWidgets('an archive from another schema says which way it differs', (
      tester,
    ) async {
      picker.filePath = '/invented/in/archive.zip';
      archives.importError = const SyncArchiveSchemaMismatchException(
        archiveSchemaVersion: 99,
        localSchemaVersion: 37,
        archiveAppVersion: '9.9.9',
        archiveAppBuildNumber: '12',
        tooNew: true,
      );
      await open(tester);

      await tapAndWait(tester, importButton());
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, t('sync_import')),
      );

      expect(
        find.textContaining(
          LocServ.inst.t('sync_import_archive_too_new', {
            'version': '9.9.9+12',
            'archiveSchema': '99',
            'localSchema': '37',
          }),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a failed import says so without the exception text', (
      tester,
    ) async {
      picker.filePath = '/invented/in/archive.zip';
      archives.importError = StateError('invented: row 12 of Invented Cave');
      await open(tester);

      await tapAndWait(tester, importButton());
      await tapAndWait(
        tester,
        find.widgetWithText(FilledButton, t('sync_import')),
      );

      expect(find.text(t('sync_import_failed')), findsOneWidget);
      expect(find.textContaining('Invented Cave'), findsNothing);
      expect(
        tester.widget<ElevatedButton>(importButton()).onPressed,
        isNotNull,
      );
    });
  });

  group('SyncDashboardPage', () {
    Future<void> openDashboard(WidgetTester tester) =>
        pumpScreen(tester, container, const SyncDashboardPage());

    testWidgets('has an archive tab with the sync page and a changes tab with '
        'the change log', (tester) async {
      await openDashboard(tester);

      expect(find.text(t('sync_dashboard_title')), findsOneWidget);
      expect(find.text(t('sync_dashboard_archive_tab')), findsOneWidget);
      expect(find.text(t('sync_dashboard_changes_tab')), findsOneWidget);
      expect(find.byType(SyncPage), findsOneWidget);
      expect(exportButton(), findsOneWidget);
      // One bar for both tabs.
      expect(find.byType(AppBar), findsOneWidget);

      await tester.tap(find.text(t('sync_dashboard_changes_tab')));
      await settleWithRealTime(tester, rounds: 4);
      await tester.pumpAndSettle();

      expect(find.text(t('no_change_log')), findsOneWidget);
    });
  });
}

class _Export {
  _Export(this.dir, this.documentation, this.rasterMaps);
  final String dir;
  final bool documentation;
  final bool rasterMaps;
}

class _Import {
  _Import(this.path, this.hadResolver, this.heldBack);
  final String path;
  final bool hadResolver;
  final bool heldBack;
}

/// An archive service that records what it was asked and answers with what
/// the test set.
class _FakeArchives extends Fake implements SyncArchiveService {
  final exports = <_Export>[];
  final imports = <_Import>[];
  Object? exportError;
  Object? importError;
  Completer<void>? exportGate;

  /// The report of an import that was asked to hold deletions back; null
  /// when the archive deletes nothing.
  SyncImportReport? holdBack;

  SyncImportReport report = const SyncImportReport(
    rowsInserted: 0,
    rowsUpdated: 0,
    rowsSkipped: 0,
    deletesApplied: 0,
    changeLogMerged: 0,
    filesCopied: 0,
    filesSkipped: 0,
    warnings: [],
  );

  @override
  Future<File> exportToZip(
    String outputDir, {
    String? filenameHint,
    bool includeDocumentationFiles = true,
    bool includeRasterMaps = true,
  }) async {
    exports.add(
      _Export(outputDir, includeDocumentationFiles, includeRasterMaps),
    );
    await exportGate?.future;
    if (exportError case final error?) throw error;
    return File('$outputDir/invented.zip');
  }

  @override
  Future<SyncImportReport> importFromZip(
    String zipPath, {
    ConflictResolver? conflictResolver,
    bool holdBackDeletions = false,
  }) async {
    imports.add(_Import(zipPath, conflictResolver != null, holdBackDeletions));
    if (importError case final error?) throw error;
    if (holdBackDeletions && holdBack != null) {
      throw SyncImportHasDeletionsException(holdBack!);
    }
    return report;
  }
}

/// Holding area that reports a count the test set.
class _FakeHeldRows extends Fake implements ArchiveHeldRowRepository {
  int count = 0;

  @override
  Stream<int> watchDecisionCount() => Stream.value(count);
}
