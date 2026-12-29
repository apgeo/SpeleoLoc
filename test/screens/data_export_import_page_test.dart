import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/cave_geometry_providers.dart';
import 'package:speleoloc/providers/database_swap_providers.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/settings/archive_progress_dialog.dart';
import 'package:speleoloc/screens/settings/data_export_import_page.dart';
import 'package:speleoloc/services/archive/selected_caves_database.dart';
import 'package:speleoloc/services/data_export_import_repository.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/contained_path.dart' show databaseFileName;
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';
import 'package:speleoloc/widgets/snack_bar_service.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../support/cave_repository_fixture.dart';
import '../support/counting_geometry_sweeper.dart';
import '../support/fake_file_picker.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// The export queries as a test sees them: which were asked, and whether
/// they fail.
class _RecordingRepository extends DataExportImportRepository {
  _RecordingRepository(super.db);

  int documentationQueries = 0;
  int rasterMapQueries = 0;
  bool failExport = false;
  bool failHasData = false;
  bool failImportHasData = false;

  @override
  Future<List<String>> getDocumentationFilePaths({int? afterTimestamp}) async {
    documentationQueries++;
    if (failExport) throw StateError('invented export failure');
    return super.getDocumentationFilePaths(afterTimestamp: afterTimestamp);
  }

  @override
  Future<List<String>> getRasterMapFilePaths({int? afterTimestamp}) async {
    rasterMapQueries++;
    return super.getRasterMapFilePaths(afterTimestamp: afterTimestamp);
  }

  @override
  Future<bool> hasData() async {
    if (failImportHasData) throw StateError('invented check failure');
    return super.hasData();
  }

  @override
  Future<bool> hasAnyData() async {
    if (failHasData) throw StateError('invented count failure');
    return super.hasAnyData();
  }
}

/// The full export / import screen: its switches and buttons, what an export
/// asks the repository for, and what the person sees when an export or an
/// import of either kind fails. Archives here are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late _RecordingRepository repository;
  late ProviderContainer container;
  late Directory root;
  late Directory out;
  late FakeFilePicker picker;
  late bool syncRunning;
  late CountingGeometrySweeper sweeper;

  setUp(() {
    syncRunning = false;
    sweeper = CountingGeometrySweeper();
    root = Directory.systemTemp.createTempSync('data_export_page_test');
    final docs = Directory(p.join(root.path, 'docs'))..createSync();
    out = Directory(p.join(root.path, 'out'))..createSync();
    final cache = Directory(p.join(root.path, 'cache'))..createSync();
    mockPathProvider(documents: docs, temporary: cache);

    // The export snapshots the live database file, so the database is one.
    db = AppDatabase.forTesting(
      NativeDatabase(File(p.join(docs.path, databaseFileName))),
    );
    appDatabase = db;
    repository = _RecordingRepository(db);
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        dataExportImportRepositoryProvider.overrideWithValue(repository),
        liveDatabaseSwapProvider.overrideWith(
          (ref) => LiveDatabaseSwap(isSyncRunning: () => syncRunning),
        ),
        caveGeometrySweeperProvider.overrideWithValue(sweeper),
      ],
    );
    initRootContainer(container);
    picker = FakeFilePicker()..directoryPath = out.path;
    FilePicker.platform = picker;
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  Future<void> open(
    WidgetTester tester, {
    String testArchiveSource = '',
  }) async {
    // Tall enough to build the whole page at once.
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => setAutoToursDisabled(true));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          builder: (context, child) => Stack(
            children: [
              SizedBox.expand(child: child),
              const AppToastHost(),
            ],
          ),
          home: DataExportImportPage(testArchiveSource: testArchiveSource),
        ),
      ),
    );
    await settleWithRealTime(tester, rounds: 3);
  }

  Future<void> tapLabel(WidgetTester tester, String key) async {
    final target = find.text(LocServ.inst.t(key));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await settleWithRealTime(tester, rounds: 10);
    // The archive work runs on real threads, and each answer of a database
    // takes a round to arrive; wait for the progress to close.
    for (var i = 0; i < 1000; i++) {
      if (find.byType(ArchiveProgressDialog).evaluate().isEmpty) break;
      await settleWithRealTime(tester, rounds: 1);
    }
    await tester.pump(const Duration(milliseconds: 400));
  }

  List<File> archives() => out
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.zip'))
      .toList();

  Map<String, dynamic> manifestOf(File zip) {
    final archive = ZipDecoder().decodeBytes(zip.readAsBytesSync());
    final manifest = archive.findFile('manifest.json')!;
    return jsonDecode(utf8.decode(manifest.content as List<int>))
        as Map<String, dynamic>;
  }

  /// Writes an invented archive holding [files] and returns its path.
  String writeZip(Map<String, List<int>> files) {
    final archive = Archive();
    files.forEach((name, bytes) {
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    });
    final file = File(p.join(root.path, 'invented.zip'))
      ..writeAsBytesSync(ZipEncoder().encode(archive));
    return file.path;
  }

  /// An archive with no database in it, which no import can use.
  String hollowArchive() =>
      writeZip({'manifest.json': utf8.encode('{"version":1}')});

  /// An archive whose database holds one invented cave.
  Future<String> archiveWithCave(String title) async {
    final path = p.join(root.path, 'source.sqlite');
    final source = AppDatabase.forTesting(NativeDatabase(File(path)));
    await (await buildCaveRepository(source)).addCave(title);
    await source.close();
    return writeZip({
      databaseFileName: File(path).readAsBytesSync(),
      'manifest.json': utf8.encode('{"version":1}'),
    });
  }

  Future<void> seedCave() async {
    await (await buildCaveRepository(db)).addCave('Gamma Cave');
  }

  testWidgets('shows the export switches and the two action buttons', (
    tester,
  ) async {
    await open(tester);

    expect(find.text(LocServ.inst.t('data_export_import')), findsOneWidget);
    expect(find.text(LocServ.inst.t('export_settings')), findsOneWidget);
    for (final key in [
      'include_documentation_files',
      'include_raster_maps',
      'diff_export',
    ]) {
      expect(find.text(LocServ.inst.t(key)), findsOneWidget);
    }
    expect(find.text(LocServ.inst.t('export_full_archive')), findsOneWidget);
    expect(find.text(LocServ.inst.t('import_section')), findsOneWidget);
    expect(find.text(LocServ.inst.t('import_archive')), findsOneWidget);
    // Documents and maps are on by default, a changes-only export is not.
    final switches = tester
        .widgetList<SwitchListTile>(find.byType(SwitchListTile))
        .map((s) => s.value);
    expect(switches, [true, true, false]);
    // No sample archive is configured, so no download button.
    expect(find.text(LocServ.inst.t('load_test_data_from_url')), findsNothing);
  });

  group('export', () {
    testWidgets('writes the archive where the folder dialog said', (
      tester,
    ) async {
      await open(tester);

      await tapLabel(tester, 'export_full_archive');

      expect(picker.getDirectoryPathCalls, 1);
      expect(repository.documentationQueries, 1);
      expect(repository.rasterMapQueries, 1);
      final zip = archives().single;
      expect(manifestOf(zip), containsPair('isDiff', false));
      expect(
        ZipDecoder()
            .decodeBytes(zip.readAsBytesSync())
            .findFile(databaseFileName),
        isNotNull,
      );
      expect(
        find.textContaining(LocServ.inst.t('export_success')),
        findsOneWidget,
      );
      expect(find.byType(ArchiveProgressDialog), findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('leaves out what the switches turned off', (tester) async {
      await open(tester);
      await tester.tap(
        find.text(LocServ.inst.t('include_documentation_files')),
      );
      await tester.tap(find.text(LocServ.inst.t('include_raster_maps')));
      await tester.tap(find.text(LocServ.inst.t('diff_export')));
      await tester.pump();

      await tapLabel(tester, 'export_full_archive');

      expect(repository.documentationQueries, 0);
      expect(repository.rasterMapQueries, 0);
      final manifest = manifestOf(archives().single);
      expect(manifest['isDiff'], isTrue);
      expect(manifest['includesDocumentationFiles'], isFalse);
      expect(manifest['includesRasterMaps'], isFalse);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a cancelled folder dialog exports nothing', (tester) async {
      picker.directoryPath = null;
      await open(tester);

      await tapLabel(tester, 'export_full_archive');

      expect(picker.getDirectoryPathCalls, 1);
      expect(repository.documentationQueries, 0);
      expect(archives(), isEmpty);
      expect(find.byType(ArchiveProgressDialog), findsNothing);
      expect(find.text(LocServ.inst.t('export_failed')), findsNothing);
    });

    testWidgets('a failing export says so, closes the progress and recovers', (
      tester,
    ) async {
      repository.failExport = true;
      await open(tester);

      await tapLabel(tester, 'export_full_archive');

      expect(tester.takeException(), isNull);
      expect(find.text(LocServ.inst.t('export_failed')), findsOneWidget);
      expect(find.byType(ArchiveProgressDialog), findsNothing);
      expect(archives(), isEmpty);

      // The button works again once the cause is gone.
      repository.failExport = false;
      await tester.pump(const Duration(seconds: 6));
      await tapLabel(tester, 'export_full_archive');
      expect(archives(), hasLength(1));
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('import', () {
    testWidgets('a cancelled file dialog does nothing', (tester) async {
      picker.filePath = null;
      await open(tester);

      await tapLabel(tester, 'import_archive');

      expect(picker.pickFilesCalls, 1);
      expect(find.byType(SimpleDialog), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('with data it asks replace or merge, and dismissing ends it', (
      tester,
    ) async {
      await seedCave();
      picker.filePath = hollowArchive();
      await open(tester);

      await tapLabel(tester, 'import_archive');

      expect(find.text(LocServ.inst.t('import_mode_title')), findsOneWidget);
      expect(find.text(LocServ.inst.t('import_mode_replace')), findsOneWidget);
      expect(find.text(LocServ.inst.t('import_mode_merge')), findsOneWidget);

      // Dismissing the dialog answers it with nothing.
      Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
      await settleWithRealTime(tester, rounds: 3);
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(SimpleDialog), findsNothing);
      expect(find.byType(ArchiveProgressDialog), findsNothing);
    });

    testWidgets('a failing data check still asks replace or merge', (
      tester,
    ) async {
      repository.failImportHasData = true;
      picker.filePath = hollowArchive();
      await open(tester);

      await tapLabel(tester, 'import_archive');

      expect(tester.takeException(), isNull);
      expect(find.text(LocServ.inst.t('import_mode_title')), findsOneWidget);
      Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
      await settleWithRealTime(tester, rounds: 3);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ArchiveProgressDialog), findsNothing);
    });

    testWidgets('without data it goes straight to the replace question', (
      tester,
    ) async {
      picker.filePath = hollowArchive();
      await open(tester);

      await tapLabel(tester, 'import_archive');

      expect(find.text(LocServ.inst.t('import_mode_title')), findsNothing);
      expect(
        find.text(LocServ.inst.t('confirm_replace_import')),
        findsOneWidget,
      );

      await tapLabel(tester, 'cancel');
      expect(find.byType(ArchiveProgressDialog), findsNothing);
      expect(find.text(LocServ.inst.t('import_failed')), findsNothing);
    });

    testWidgets('the replace question can export a copy first', (tester) async {
      picker.filePath = hollowArchive();
      await open(tester);
      await tapLabel(tester, 'import_archive');

      await tapLabel(tester, 'export_copy_first');

      // The copy is a full one even with the changes-only switch off or on,
      // and the question is still there to be answered.
      expect(archives(), hasLength(1));
      expect(
        find.text(LocServ.inst.t('confirm_replace_import')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a replace import of a hollow archive reports and recovers', (
      tester,
    ) async {
      await seedCave();
      picker.filePath = hollowArchive();
      await open(tester);
      await tapLabel(tester, 'import_archive');
      await tapLabel(tester, 'import_mode_replace');

      await tapLabel(tester, 'yes');

      expect(tester.takeException(), isNull);
      expect(find.text(LocServ.inst.t('import_failed')), findsOneWidget);
      expect(find.byType(ArchiveProgressDialog), findsNothing);
      expect(find.text(LocServ.inst.t('import_success')), findsNothing);
      // The live data was not touched.
      expect(await db.select(db.caves).get(), hasLength(1));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('a replace is refused while a sync is running', (tester) async {
      syncRunning = true;
      await seedCave();
      picker.filePath = hollowArchive();
      await open(tester);
      await tapLabel(tester, 'import_archive');

      await tapLabel(tester, 'import_mode_replace');

      expect(
        find.text(LocServ.inst.t('database_swap_sync_running')),
        findsOneWidget,
      );
      expect(find.text(LocServ.inst.t('confirm_replace_import')), findsNothing);
      expect(find.byType(ArchiveProgressDialog), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a merge import of a hollow archive reports and recovers', (
      tester,
    ) async {
      await seedCave();
      picker.filePath = hollowArchive();
      await open(tester);
      await tapLabel(tester, 'import_archive');

      await tapLabel(tester, 'import_mode_merge');

      expect(tester.takeException(), isNull);
      expect(find.text(LocServ.inst.t('import_failed')), findsOneWidget);
      expect(find.byType(ArchiveProgressDialog), findsNothing);
      expect(await db.select(db.caves).get(), hasLength(1));
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
      'a merge import adds the archive\'s cave and shows the result',
      (tester) async {
        await seedCave();
        picker.filePath = await archiveWithCave('Delta Pit');
        await open(tester);
        await tapLabel(tester, 'import_archive');

        await tapLabel(tester, 'import_mode_merge');

        expect(tester.takeException(), isNull);
        expect(
          find.text(LocServ.inst.t('import_result_title')),
          findsOneWidget,
        );
        expect(
          find.text(LocServ.inst.t('import_records_imported')),
          findsOneWidget,
        );
        expect(find.byType(ArchiveProgressDialog), findsNothing);
        final titles = (await db.select(db.caves).get()).map((c) => c.title);
        expect(titles, containsAll(['Gamma Cave', 'Delta Pit']));
        expect(sweeper.sweeps, 1);

        await tapLabel(tester, 'ok');
        expect(find.text(LocServ.inst.t('import_result_title')), findsNothing);
      },
    );
  });

  group('selected caves', () {
    /// Ticks [caves] in the list the "Choose caves" row opens.
    Future<void> choose(WidgetTester tester, List<String> caves) async {
      await tapLabel(tester, 'export_scope_selected');
      await tapLabel(tester, 'export_choose_caves');
      for (final cave in caves) {
        await tester.tap(find.widgetWithText(CheckboxListTile, cave));
        await tester.pump();
      }
      await tapLabel(tester, 'done');
    }

    Future<List<String>> cavesIn(WidgetTester tester, File zip) async {
      final bytes = ZipDecoder()
          .decodeBytes(zip.readAsBytesSync())
          .findFile(selectedCavesDatabaseFileName)!;
      final file = File(p.join(root.path, 'exported.sqlite'))
        ..writeAsBytesSync(bytes.content as List<int>);
      final exported = sqlite3.open(file.path);
      try {
        return [
          for (final r in exported.select('SELECT title FROM caves'))
            r['title'] as String,
        ];
      } finally {
        exported.close();
      }
    }

    Future<Uuid> addCave(String title) async =>
        (await buildCaveRepository(db)).addCave(title);

    testWidgets('all caves are exported unless the caver says otherwise', (
      tester,
    ) async {
      await addCave('Gamma Cave');
      await open(tester);

      expect(find.text(LocServ.inst.t('export_scope_all')), findsOneWidget);
      expect(find.text(LocServ.inst.t('export_choose_caves')), findsNothing);

      await tapLabel(tester, 'export_full_archive');
      final zip = archives().single;
      expect(manifestOf(zip)['caveIds'], isNull);
      expect(
        ZipDecoder()
            .decodeBytes(zip.readAsBytesSync())
            .findFile(databaseFileName),
        isNotNull,
      );
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('nothing can be exported before a cave is chosen, and only '
        'the chosen one goes in', (tester) async {
      await addCave('Gamma Cave');
      await addCave('Delta Pit');
      await open(tester);

      await tapLabel(tester, 'export_scope_selected');
      expect(
        find.text(LocServ.inst.t('export_caves_none_chosen')),
        findsOneWidget,
      );
      expect(find.text(LocServ.inst.t('diff_export')), findsNothing);
      await tapLabel(tester, 'export_full_archive');
      expect(picker.getDirectoryPathCalls, 0);
      expect(archives(), isEmpty);

      await choose(tester, ['Delta Pit']);
      expect(find.text('1 cave chosen'), findsOneWidget);
      expect(find.text('Delta Pit'), findsOneWidget);
      expect(find.text('Gamma Cave'), findsNothing);

      await tapLabel(tester, 'export_full_archive');

      final zip = archives().single;
      expect(p.basename(zip.path), endsWith('_selected.zip'));
      expect(await cavesIn(tester, zip), ['Delta Pit']);
      expect(manifestOf(zip)['caveIds'], hasLength(1));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('the list is searched by cave and area, and counts the '
        'chosen caves the search hides', (tester) async {
      final caves = await buildCaveRepository(db);
      final area = await caves.addSurfaceArea(title: 'Invented Karst');
      await caves.addCave('Gamma Cave', surfaceAreaUuid: area);
      await caves.addCave('Delta Pit');
      await open(tester);
      await tapLabel(tester, 'export_scope_selected');
      await tapLabel(tester, 'export_choose_caves');

      await tester.tap(find.text('Delta Pit'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'karst');
      await tester.pump();
      expect(find.text('Gamma Cave'), findsOneWidget);
      expect(find.text('Delta Pit'), findsNothing);
      expect(find.text('1 cave chosen'), findsOneWidget);
      await tester.tap(find.text('Gamma Cave'));
      await tester.pump();
      expect(find.text('2 caves chosen'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'nowhere');
      await tester.pump();
      expect(
        find.text(LocServ.inst.t('export_no_caves_found')),
        findsOneWidget,
      );
      await tapLabel(tester, 'done');

      expect(find.text('Delta Pit, Gamma Cave'), findsOneWidget);

      // Leaving the list without confirming keeps the choice as it was.
      await tester.tap(find.text('2 caves chosen'));
      await settleWithRealTime(tester, rounds: 10);
      await tester.tap(find.text('Delta Pit'));
      await tester.pump();
      await tester.pageBack();
      await settleWithRealTime(tester, rounds: 10);
      expect(find.text('2 caves chosen'), findsOneWidget);
    });

    testWidgets('says what stayed out for concerning another cave too', (
      tester,
    ) async {
      final one = await addCave('Gamma Cave');
      final two = await addCave('Delta Pit');
      final document = await db.insertDocumentationFile(
        companion: DocumentationFilesCompanion.insert(
          uuid: Uuid.v7(),
          title: 'shared',
          fileName: 'shared.txt',
          fileSize: 1,
          fileType: 'text_document',
        ),
      );
      for (final cave in [one, two]) {
        await db.insertDocumentationLink(
          documentationFileUuid: document,
          link: DocumentationGeofeatureLink(
            type: GeofeatureType.cave,
            geofeatureUuid: cave,
          ),
        );
      }
      await open(tester);
      await choose(tester, ['Gamma Cave']);

      await tapLabel(tester, 'export_full_archive');

      expect(
        find.text(LocServ.inst.t('export_left_out_title')),
        findsOneWidget,
      );
      expect(find.textContaining('1 document'), findsOneWidget);
      await tapLabel(tester, 'ok');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('the copy taken before a replace is whole whatever is chosen', (
      tester,
    ) async {
      await addCave('Gamma Cave');
      await addCave('Delta Pit');
      await open(tester);
      await choose(tester, ['Gamma Cave']);
      picker.filePath = hollowArchive();
      await tapLabel(tester, 'import_archive');
      await tapLabel(tester, 'import_mode_replace');

      await tapLabel(tester, 'export_copy_first');

      final zip = archives().single;
      expect(manifestOf(zip)['caveIds'], isNull);
      expect(p.basename(zip.path), isNot(contains('selected')));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('importing one says so and merges, even on an empty phone', (
      tester,
    ) async {
      final gamma = await addCave('Gamma Cave');
      await addCave('Delta Pit');
      await open(tester);
      await choose(tester, ['Gamma Cave']);
      await tapLabel(tester, 'export_full_archive');
      await tester.pump(const Duration(seconds: 4));
      await (await buildCaveRepository(db)).deleteCave(gamma);
      await db.customStatement('DELETE FROM change_log_field');
      await db.customStatement('DELETE FROM change_log');
      await db.customStatement('DELETE FROM caves');
      picker.filePath = archives().single.path;

      await tapLabel(tester, 'import_archive');

      expect(
        find.text(LocServ.inst.t('import_selected_title')),
        findsOneWidget,
      );
      expect(find.textContaining('1 selected cave,'), findsOneWidget);
      expect(find.text(LocServ.inst.t('import_mode_title')), findsNothing);
      expect(find.text(LocServ.inst.t('confirm_replace_import')), findsNothing);
      await tapLabel(tester, 'cancel');
      expect(await db.select(db.caves).get(), isEmpty);

      await tapLabel(tester, 'import_archive');
      await tapLabel(tester, 'import_selected_merge');

      expect(find.text(LocServ.inst.t('import_result_title')), findsOneWidget);
      expect((await db.select(db.caves).get()).single.title, 'Gamma Cave');
      await tapLabel(tester, 'ok');
    });
  });

  group('the sample archive button', () {
    const source = 'https://invented.example/sample.zip';

    testWidgets('appears only when an archive source is given', (tester) async {
      await open(tester, testArchiveSource: source);

      expect(
        find.text(LocServ.inst.t('load_test_data_from_url')),
        findsOneWidget,
      );
    });

    testWidgets('warns before replacing existing data, and cancel ends it', (
      tester,
    ) async {
      await seedCave();
      await open(tester, testArchiveSource: source);

      await tapLabel(tester, 'load_test_data_from_url');

      expect(
        find.text(LocServ.inst.t('confirm_load_test_data_overwrite')),
        findsOneWidget,
      );
      await tapLabel(tester, 'cancel');
      expect(
        find.text(LocServ.inst.t('downloading_test_archive')),
        findsNothing,
      );
    });

    testWidgets('warns when the check for existing data fails', (tester) async {
      repository.failHasData = true;
      await open(tester, testArchiveSource: source);

      await tapLabel(tester, 'load_test_data_from_url');

      expect(
        find.text(LocServ.inst.t('confirm_load_test_data_overwrite')),
        findsOneWidget,
      );
      await tapLabel(tester, 'cancel');
      expect(
        find.text(LocServ.inst.t('downloading_test_archive')),
        findsNothing,
      );
    });
  });
}
