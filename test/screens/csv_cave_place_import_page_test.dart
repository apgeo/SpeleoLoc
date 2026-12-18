import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/csv_cave_place_import_page.dart';
import 'package:speleoloc/screens/csv_import_page.dart';
import 'package:speleoloc/services/csv_cave_place_importer.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/cave_repository_fixture.dart';
import '../support/csv_import_driver.dart';
import '../support/fake_file_picker.dart';
import '../support/layout_harness.dart';
import '../support/pump_app.dart';

/// An importer whose write phase fails, for the "could not import" path.
class _FailingImporter extends CSVCavePlaceImporter {
  _FailingImporter(super.db, super.user, super.codes, super.logger);

  @override
  Future<CSVCavePlaceImportResult> importRows(
    List<CSVCavePlaceImportRow> rows,
    CSVCavePlacesImportConfig config, {
    bool overwriteQr = false,
  }) => throw StateError('invented write failure');
}

/// The cave places import screen, in its multi-cave and single-cave shapes:
/// it opens the generic CSV page, then asks about existing places and QR
/// code conflicts before writing. Every file here is invented.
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
        csvCavePlaceImporterProvider.overrideWith((ref) {
          final args = (
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(placeCodeServiceProvider),
            ref.watch(changeLoggerProvider),
          );
          return failWrites
              ? _FailingImporter(args.$1, args.$2, args.$3, args.$4)
              : CSVCavePlaceImporter(args.$1, args.$2, args.$3, args.$4);
        }),
      ],
    );
    initRootContainer(container);
    dir = Directory.systemTemp.createTempSync('csv_place_import_page_test');
    picker = FakeFilePicker();
    FilePicker.platform = picker;
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester, {Uuid? caveUuid}) async {
    driver = CsvImportDriver(tester, container, dir);
    await driver.open(() => CSVCavePlacesImportPage(caveUuid: caveUuid));
  }

  Future<void> openWith(
    WidgetTester tester,
    String content, {
    Uuid? caveUuid,
  }) async {
    await open(tester, caveUuid: caveUuid);
    picker.filePath = driver.writeCsv(content);
    await driver.tapSelectFile();
  }

  Future<List<CavePlace>> places() => db.select(db.cavePlaces).get();

  /// Seeds an invented cave with one place, optionally holding [code].
  Future<({Uuid cave, Uuid place})> seedCave(
    String caveTitle,
    String placeTitle, {
    String? code,
  }) async {
    final repository = await buildCaveRepository(db);
    final cave = await repository.addCave(caveTitle);
    final place = Uuid.v7();
    await db
        .into(db.cavePlaces)
        .insert(
          CavePlacesCompanion.insert(
            uuid: place,
            title: placeTitle,
            caveUuid: cave,
            placeCodeIdentifier: Value(code),
          ),
        );
    return (cave: cave, place: place);
  }

  String summary(String key, int count) => '${LocServ.inst.t(key)}: $count';

  group('across several caves', () {
    // Dropdown order: cave name, place name, QR code, cave area.
    Future<void> mapAll(WidgetTester tester) async {
      await driver.map(0, 'cave');
      await driver.map(1, 'place');
      await driver.map(2, 'qr');
      await driver.map(3, 'area');
    }

    const header = 'cave,place,qr,area\n';

    testWidgets('opens the CSV page asking for all four columns', (
      tester,
    ) async {
      await openWith(tester, '${header}Alpha Hole,Entrance,Q1,East\n');

      expect(find.byType(CSVImportPage), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<int?>), findsNWidgets(4));
      expect(
        find.text('${LocServ.inst.t('csv_field_cave_name')} *'),
        findsOneWidget,
      );
      expect(
        find.text('${LocServ.inst.t('csv_field_place_name')} *'),
        findsOneWidget,
      );
      expect(find.text(LocServ.inst.t('csv_field_qr_code')), findsOneWidget);
      expect(find.text(LocServ.inst.t('csv_field_cave_area')), findsOneWidget);
    });

    testWidgets('a valid file creates the cave, area and place', (
      tester,
    ) async {
      await openWith(
        tester,
        '${header}Alpha Hole,Entrance,Q1,East\n'
        'Alpha Hole,Big Hall,Q2,East\n'
        'Beta Shaft,Rope Head,,\n',
      );
      await mapAll(tester);
      await driver.startImport();

      expect(find.text(LocServ.inst.t('csv_import_complete')), findsOneWidget);
      expect(find.text(summary('csv_caves_created', 2)), findsOneWidget);
      expect(find.text(summary('csv_cave_areas_created', 1)), findsOneWidget);
      expect(find.text(summary('csv_cave_places_created', 3)), findsOneWidget);
      expect(find.text(summary('csv_qr_codes_updated', 0)), findsOneWidget);
      expect(find.text(LocServ.inst.t('csv_rows_with_issues')), findsNothing);

      final rows = await places();
      expect(rows.map((p) => p.title).toSet(), {
        'Entrance',
        'Big Hall',
        'Rope Head',
      });
      expect((await db.select(db.caves).get()).map((c) => c.title).toSet(), {
        'Alpha Hole',
        'Beta Shaft',
      });

      await driver.tapButton('ok');
      await driver.leave();
      expect(find.byType(CSVCavePlacesImportPage), findsNothing);
      expect(driver.popped, isTrue);
    });

    testWidgets('both required columns must be mapped first', (tester) async {
      await openWith(tester, '${header}Alpha Hole,Entrance,Q1,East\n');
      await driver.map(0, 'cave');

      await driver.startImport();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.text(
          LocServ.inst.t('csv_column_required', {
            'column': LocServ.inst.t('csv_field_place_name'),
          }),
        ),
        findsOneWidget,
      );
      expect(find.byType(CSVImportPage), findsOneWidget);
      expect(await places(), isEmpty);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('rows without a place name import nothing and say so', (
      tester,
    ) async {
      await openWith(tester, '${header}Alpha Hole,,Q1,East\n');
      await mapAll(tester);
      await driver.startImport();
      await driver.leave();

      expect(find.text(LocServ.inst.t('csv_no_valid_rows')), findsOneWidget);
      expect(find.byType(CSVCavePlacesImportPage), findsNothing);
      expect(await db.select(db.caves).get(), isEmpty);
      expect(driver.popped, isNull);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a failing write is reported and nothing is half-imported', (
      tester,
    ) async {
      failWrites = true;
      await openWith(tester, '${header}Alpha Hole,Entrance,Q1,East\n');
      await mapAll(tester);
      await driver.startImport();
      await driver.leave();

      expect(find.text(LocServ.inst.t('csv_import_failed')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(CSVCavePlacesImportPage), findsNothing);
      expect(await db.select(db.caves).get(), isEmpty);
      expect(await places(), isEmpty);
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('backing out of the CSV page closes the screen untouched', (
      tester,
    ) async {
      await open(tester);

      await tester.tap(find.byType(BackButton).last);
      await driver.leave();

      expect(find.byType(CSVCavePlacesImportPage), findsNothing);
      expect(find.byType(CSVImportPage), findsNothing);
      expect(driver.popped, isNull);
    });

    testWidgets('a place the cave already has is listed; cancel changes none', (
      tester,
    ) async {
      await seedCave('Alpha Hole', 'Entrance', code: 'Q1');
      await openWith(tester, '${header}Alpha Hole,Entrance,Q1,\n');
      await mapAll(tester);
      await driver.startImport();

      expect(
        find.text(LocServ.inst.t('csv_existing_combinations')),
        findsOneWidget,
      );
      expect(
        find.text('${LocServ.inst.t('csv_found_existing')}: 1'),
        findsOneWidget,
      );
      expect(find.textContaining('Alpha Hole / - / Entrance'), findsOneWidget);

      await driver.tapButton('cancel');
      await driver.leave();

      expect(find.byType(CSVCavePlacesImportPage), findsNothing);
      expect((await places()).single.placeCodeIdentifier, 'Q1');
      expect(driver.popped, isNull);
    });

    group('when the file gives a place another QR code', () {
      const file = '${header}Alpha Hole,Entrance,Q9,\n';

      Future<void> reachQuestion(WidgetTester tester) async {
        await seedCave('Alpha Hole', 'Entrance', code: 'Q1');
        await openWith(tester, file);
        await mapAll(tester);
        await driver.startImport();
        await driver.tapButton('yes');
        expect(find.text(LocServ.inst.t('csv_qr_conflicts')), findsOneWidget);
      }

      testWidgets('cancelling the question leaves the code and closes', (
        tester,
      ) async {
        await reachQuestion(tester);

        await driver.tapButton('cancel');
        await driver.leave();

        expect(find.byType(CSVCavePlacesImportPage), findsNothing);
        expect((await places()).single.placeCodeIdentifier, 'Q1');
        expect(driver.popped, isNull);
      });

      testWidgets('skipping keeps the code and lists the row', (tester) async {
        await reachQuestion(tester);

        await driver.tapButton('csv_skip_qr');
        await settleWithRealTime(tester);

        expect(find.text(summary('csv_qr_codes_updated', 0)), findsOneWidget);
        expect(find.text(summary('csv_rows_with_issues', 1)), findsOneWidget);
        expect(find.textContaining('keeps its QR code Q1'), findsOneWidget);
        expect((await places()).single.placeCodeIdentifier, 'Q1');
      });

      testWidgets('overwriting gives the place the file\'s code', (
        tester,
      ) async {
        await reachQuestion(tester);

        await driver.tapButton('csv_overwrite_qr');
        await settleWithRealTime(tester);

        expect(find.text(summary('csv_qr_codes_updated', 1)), findsOneWidget);
        expect(find.text(LocServ.inst.t('csv_rows_with_issues')), findsNothing);
        expect((await places()).single.placeCodeIdentifier, 'Q9');
      });
    });
  });

  group('inside one cave', () {
    // Dropdown order: place name, QR code.
    testWidgets('asks for two columns and adds places to that cave only', (
      tester,
    ) async {
      final seeded = await seedCave('Alpha Hole', 'Entrance');
      await seedCave('Beta Shaft', 'Rope Head');
      await openWith(
        tester,
        'place,qr\nBig Hall,Q2\nSiphon,\n',
        caveUuid: seeded.cave,
      );

      expect(find.byType(DropdownButtonFormField<int?>), findsNWidgets(2));
      expect(find.text(LocServ.inst.t('csv_import_single')), findsWidgets);

      await driver.map(0, 'place');
      await driver.map(1, 'qr');
      await driver.startImport();

      expect(find.text(LocServ.inst.t('csv_import_complete')), findsOneWidget);
      // The cave line only belongs to the several-caves summary.
      expect(
        find.textContaining(LocServ.inst.t('csv_caves_created')),
        findsNothing,
      );
      expect(find.text(summary('csv_cave_places_created', 2)), findsOneWidget);

      final inAlpha = (await places()).where((p) => p.caveUuid == seeded.cave);
      expect(inAlpha.map((p) => p.title).toSet(), {
        'Entrance',
        'Big Hall',
        'Siphon',
      });
      expect(await places(), hasLength(4));
      expect(await db.select(db.caves).get(), hasLength(2));
    });
  });
}
