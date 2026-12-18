import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/csv_caves_import_page.dart';
import 'package:speleoloc/screens/csv_import_page.dart';
import 'package:speleoloc/services/csv_cave_importer.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/cave_repository_fixture.dart';
import '../support/csv_import_driver.dart';
import '../support/fake_file_picker.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// An importer whose write phase fails, for the "could not import" path.
class _FailingImporter extends CSVCaveImporter {
  _FailingImporter(super.db, super.user, super.places, super.logger);

  @override
  Future<CSVCaveImportResult> importRows(
    List<CSVCaveImportRow> rows,
    CSVCavesImportConfig config, {
    List<CSVCaveUpdateCandidate> updateCandidates = const [],
    Set<int> approvedUpdates = const {},
  }) => throw StateError('invented write failure');
}

/// The caves import screen: it opens the generic CSV page, takes the mapped
/// result and asks its questions before writing. Every file here is invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory dir;
  late FakeFilePicker picker;
  late bool failWrites;
  late CsvImportDriver driver;

  setUp(() {
    failWrites = false;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        csvCaveImporterProvider.overrideWith((ref) {
          final args = (
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(cavePlaceRepositoryProvider),
            ref.watch(changeLoggerProvider),
          );
          return failWrites
              ? _FailingImporter(args.$1, args.$2, args.$3, args.$4)
              : CSVCaveImporter(args.$1, args.$2, args.$3, args.$4);
        }),
      ],
    );
    initRootContainer(container);
    dir = Directory.systemTemp.createTempSync('csv_caves_import_page_test');
    picker = FakeFilePicker();
    FilePicker.platform = picker;
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester) async {
    driver = CsvImportDriver(tester, container, dir);
    await driver.open(() => const CSVCavesImportPage());
  }

  /// Opens the screen, then picks an invented file with [content].
  Future<void> openWith(WidgetTester tester, String content) async {
    await open(tester);
    picker.filePath = driver.writeCsv(content);
    await driver.tapSelectFile();
  }

  Future<List<Cave>> caves() => db.select(db.caves).get();

  testWidgets('opens the generic CSV page and waits for a file', (
    tester,
  ) async {
    await open(tester);

    expect(find.byType(CSVImportPage), findsOneWidget);
    expect(find.text(LocServ.inst.t('csv_select_file')), findsOneWidget);
    // No mapping rows until a file is loaded.
    expect(find.text(LocServ.inst.t('csv_start_import')), findsNothing);
  });

  testWidgets('a valid file is imported and the summary counts it', (
    tester,
  ) async {
    await openWith(tester, 'name,notes\nAlpha Hole,first\nBeta Shaft,second\n');
    expect(find.text('${LocServ.inst.t('csv_rows_found')}: 2'), findsOneWidget);

    await driver.map(0, 'name');
    await driver.startImport();

    expect(find.text(LocServ.inst.t('csv_import_complete')), findsOneWidget);
    for (final (key, count) in [
      ('csv_caves_created', 2),
      ('csv_caves_updated', 0),
      ('csv_caves_skipped', 0),
    ]) {
      expect(find.text('${LocServ.inst.t(key)}: $count'), findsOneWidget);
    }
    expect((await caves()).map((c) => c.title).toSet(), {
      'Alpha Hole',
      'Beta Shaft',
    });

    // Leaving the summary closes the screen and reports a change.
    await driver.tapButton('ok');
    await driver.leave();
    expect(find.byType(CSVCavesImportPage), findsNothing);
    expect(driver.popped, isTrue);
  });

  testWidgets('the required cave name column must be mapped first', (
    tester,
  ) async {
    await openWith(tester, 'name,notes\nAlpha Hole,first\n');

    await driver.startImport();
    await tester.pump(const Duration(milliseconds: 400));

    expect(
      find.text(
        LocServ.inst.t('csv_column_required', {
          'column': LocServ.inst.t('csv_field_cave_name'),
        }),
      ),
      findsOneWidget,
    );
    expect(find.byType(CSVImportPage), findsOneWidget);
    expect(await caves(), isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('rows without a cave name import nothing and say so', (
    tester,
  ) async {
    await openWith(tester, 'name,notes\n,first\n  ,second\n');
    await driver.map(0, 'name');
    await driver.startImport();
    await driver.leave();

    expect(find.text(LocServ.inst.t('csv_no_valid_rows')), findsOneWidget);
    expect(find.byType(CSVCavesImportPage), findsNothing);
    expect(await caves(), isEmpty);
    expect(driver.popped, isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('an empty file shows the empty-file message on the CSV page', (
    tester,
  ) async {
    await openWith(tester, '');

    expect(find.text(LocServ.inst.t('csv_file_empty')), findsOneWidget);
    expect(find.text(LocServ.inst.t('csv_start_import')), findsNothing);
  });

  testWidgets('a failing write is reported and nothing is half-imported', (
    tester,
  ) async {
    failWrites = true;
    await openWith(tester, 'name\nAlpha Hole\nBeta Shaft\n');
    await driver.map(0, 'name');
    await driver.startImport();
    await driver.leave();

    expect(find.text(LocServ.inst.t('csv_import_failed')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(CSVCavesImportPage), findsNothing);
    expect(await caves(), isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('backing out of the CSV page closes the screen untouched', (
    tester,
  ) async {
    await open(tester);

    await tester.tap(find.byType(BackButton).last);
    await driver.leave();

    expect(find.byType(CSVCavesImportPage), findsNothing);
    expect(find.byType(CSVImportPage), findsNothing);
    expect(driver.popped, isNull);
    expect(await caves(), isEmpty);
  });

  group('with a cave already in the database', () {
    const file = 'name,notes\nAlpha Hole,new notes\nBeta Shaft,x\n';

    setUp(() async {
      final repository = await buildCaveRepository(db);
      await repository.addCave('Alpha Hole', description: 'old notes');
    });

    Future<void> importWithNotes(WidgetTester tester, String content) async {
      await openWith(tester, content);
      await driver.map(0, 'name');
      await driver.map(1, 'notes');
      await driver.startImport();
    }

    testWidgets('declining the duplicate question changes nothing', (
      tester,
    ) async {
      await importWithNotes(tester, file);

      expect(
        find.text(LocServ.inst.t('csv_existing_combinations')),
        findsOneWidget,
      );
      expect(
        find.text('${LocServ.inst.t('csv_found_existing')}: 1'),
        findsOneWidget,
      );

      await driver.tapButton('cancel');
      await driver.leave();

      expect(find.byType(CSVCavesImportPage), findsNothing);
      final rows = await caves();
      expect(rows.map((c) => c.title), ['Alpha Hole']);
      expect(rows.single.description, 'old notes');
      expect(driver.popped, isNull);
    });

    testWidgets('accepting and skipping the update creates only the new cave', (
      tester,
    ) async {
      await importWithNotes(tester, file);

      await driver.tapButton('yes');
      expect(
        find.textContaining(LocServ.inst.t('csv_update_existing_cave')),
        findsOneWidget,
      );

      await driver.tapButton('csv_skip');
      await settleWithRealTime(tester);

      expect(find.text(LocServ.inst.t('csv_import_complete')), findsOneWidget);
      final rows = await caves();
      expect(rows.map((c) => c.title).toSet(), {'Alpha Hole', 'Beta Shaft'});
      expect(
        rows.firstWhere((c) => c.title == 'Alpha Hole').description,
        'old notes',
      );
    });

    testWidgets('accepting and updating rewrites the differing field', (
      tester,
    ) async {
      await importWithNotes(tester, 'name,notes\nAlpha Hole,new notes\n');

      await driver.tapButton('yes');
      await driver.tapButton('csv_update');
      await settleWithRealTime(tester);

      expect(
        find.text('${LocServ.inst.t('csv_caves_updated')}: 1'),
        findsOneWidget,
      );
      expect((await caves()).single.description, 'new notes');
    });
  });
}
