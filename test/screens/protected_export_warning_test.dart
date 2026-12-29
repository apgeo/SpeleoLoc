import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/material.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/cave_trip_page.dart';
import 'package:speleoloc/screens/documents/viewers/documentation_file_viewer.dart';
import 'package:speleoloc/screens/place_transfer/place_transfer_flows.dart';
import 'package:speleoloc/screens/settings/data_export_import_page.dart';
import 'package:speleoloc/screens/settings/settings_database_page.dart';
import 'package:speleoloc/screens/settings/sync_page.dart';
import 'package:speleoloc/services/protected_caves/protected_caves_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_report_export_service.dart';
import 'package:speleoloc/utils/contained_path.dart' show databaseFileName;
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/cave_place_qr_preview_dialog.dart';

import '../support/fake_file_picker.dart';
import '../support/protection_marks.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

class _InventedReports extends TripReportExportService {
  const _InventedReports();

  @override
  Future<List<int>> buildReportBytes({
    required String templateFileName,
    required String text,
  }) async => [1, 2, 3];
}

class _FailingCheck extends ProtectedCavesService {
  _FailingCheck(super.db);

  @override
  Future<List<ProtectedCave>> protectedCavesIn(
    LeavingSelection selection, {
    String? besides,
  }) => throw StateError('invented check failure');
}

/// Every export a caver starts by hand asks first when protected caves are
/// in it, and does not when none is. Where to save is asked only after, so
/// the save dialogs, which are fakes, tell how far an export went. Caves,
/// places and documents are invented.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late Directory root;
  late FakeFilePicker picker;
  late Uuid cave, place, trip;
  late DocumentationFile document;
  late File documentFile;
  var checkFails = false;

  String t(String key) => LocServ.inst.t(key);

  setUpAll(() async {
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });

  setUp(() {
    checkFails = false;
    root = Directory.systemTemp.createTempSync('protected_export_');
    final docs = Directory(p.join(root.path, 'docs'))..createSync();
    final cache = Directory(p.join(root.path, 'cache'))..createSync();
    mockPathProvider(documents: docs, temporary: cache);
    db = AppDatabase.forTesting(
      NativeDatabase(File(p.join(docs.path, databaseFileName))),
    );
    appDatabase = db;
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        tripReportExportServiceProvider.overrideWithValue(
          const _InventedReports(),
        ),
        protectedCavesServiceProvider.overrideWith(
          (ref) => checkFails ? _FailingCheck(db) : ProtectedCavesService(db),
        ),
      ],
    );
    initRootContainer(container);
    FilePicker.platform = picker = FakeFilePicker();
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    root.deleteSync(recursive: true);
  });

  Future<void> seed(WidgetTester tester) => tester.runAsync(() async {
    // Upright, as a phone is held; the QR dialog does not fit a low window.
    tester.view.physicalSize = const Size(600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final caves = container.read(caveRepositoryProvider);
    final places = container.read(cavePlaceRepositoryProvider);
    cave = await caves.addCave('Invented cave');
    await caves.addCave('Open cave');
    await places.addCavePlace(cave, 'Hall');
    place = (await places.getCavePlaces(cave)).single.uuid;
    await places.updateCavePlace(
      place,
      const CavePlacesCompanion(
        latitude: Value(1),
        longitude: Value(2),
        placeCodeIdentifier: Value('INV-1'),
        qrCodeResourceIdentifier: Value('qinvhall'),
      ),
    );

    final trips = container.read(caveTripServiceProvider);
    trip = await trips.startTrip(cave, 'Invented trip');
    await trips.stopTrip(trip);
    await db.customStatement("UPDATE cave_trips SET log = 'Invented log'");
    await container
        .read(tripReportTemplateRepositoryProvider)
        .insertTripReportTemplate(
          title: 'Invented template',
          fileName: 'invented.odt',
          fileSize: 1,
          format: 'odt',
        );
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.white, BlendMode.src);
    final image = await recorder.endRecording().toImage(40, 40);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    File(p.join(root.path, 'docs', 'raster_maps', 'invented.png'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
    await container
        .read(rasterMapRepositoryProvider)
        .addRasterMap(
          RasterMapsCompanion.insert(
            uuid: Uuid.v7(),
            title: 'Invented map',
            mapType: 'plane view',
            fileName: 'raster_maps/invented.png',
            caveUuid: cave,
          ),
        );

    final documentUuid = Uuid.v7();
    await db
        .into(db.documentationFiles)
        .insert(
          DocumentationFilesCompanion.insert(
            uuid: documentUuid,
            title: 'Invented survey',
            fileName: 'survey.xyz',
            fileSize: 1,
            fileType: 'other',
          ),
        );
    await db
        .into(db.documentationFilesToGeofeatures)
        .insert(
          DocumentationFilesToGeofeaturesCompanion.insert(
            uuid: Uuid.v7(),
            geofeatureUuid: Value(cave),
            geofeatureType: 'cave',
            documentationFileUuid: documentUuid,
          ),
        );
    document = await db.select(db.documentationFiles).getSingle();
    documentFile = File(p.join(root.path, 'survey.xyz'))..writeAsBytesSync([1]);
  });

  /// Leaves the screen, and lets the toasts and the closing of its database
  /// streams run out.
  Future<void> leave(WidgetTester tester) async {
    await drainToasts(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
    await settleWithRealTime(tester, rounds: 2);
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text).last;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await settleWithRealTime(tester);
  }

  Future<void> openTrip(WidgetTester tester) =>
      pumpScreenWithToasts(tester, container, CaveTripPage(tripUuid: trip));

  /// Each way out: how to open its screen, and what a caver does from there
  /// up to the point where the export starts.
  final ways =
      <
        String,
        (
          Future<void> Function(WidgetTester tester),
          Future<void> Function(WidgetTester tester),
        )
      >{
        'the data archive': (
          (tester) => pumpScreenWithToasts(
            tester,
            container,
            const DataExportImportPage(testArchiveSource: ''),
          ),
          (tester) => tapText(tester, t('export_full_archive')),
        ),
        'the sync archive': (
          (tester) => pumpScreenWithToasts(tester, container, const SyncPage()),
          (tester) => tapText(tester, t('sync_export')),
        ),
        'the database file': (
          (tester) => pumpScreenWithToasts(
            tester,
            container,
            const SettingsDatabasePage(),
          ),
          (tester) => tapText(tester, t('export_db')),
        ),
        'places as GPX': (
          (tester) => pumpScreenWithToasts(
            tester,
            container,
            Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () => exportPlacesFlow(context, ref),
                  child: const Text('Export places'),
                ),
              ),
            ),
          ),
          (tester) async {
            await tapText(tester, 'Export places');
            await tapText(tester, 'GPX');
          },
        ),
        'a trip report': (
          openTrip,
          (tester) async {
            await tapText(tester, t('trip_export_report'));
            await tapText(tester, 'Invented template');
          },
        ),
        'a trip map': (
          (tester) async {
            await openTrip(tester);
            await tapText(tester, t('trip_map_view'));
          },
          (tester) => tapText(tester, t('trip_export_map')),
        ),
        'one QR image': (
          (tester) async {
            final row = await tester.runAsync(
              () => container
                  .read(cavePlaceRepositoryProvider)
                  .findCavePlaceByTitle(cave, 'Hall'),
            );
            await pumpScreenWithToasts(
              tester,
              container,
              Scaffold(body: CavePlaceQrPreviewDialog(cavePlace: row!)),
            );
          },
          (tester) async {
            await tester.tap(find.byTooltip(t('export')));
            await settleWithRealTime(tester);
          },
        ),
        'a copy of a document': (
          (tester) => pumpScreenWithToasts(
            tester,
            container,
            DocumentationFileViewer(file: documentFile, doc: document),
          ),
          (tester) => tapText(tester, t('save')),
        ),
      };

  /// How often the export got as far as asking where to save.
  int asksWhere() =>
      picker.saved.length +
      picker.getDirectoryPathCalls +
      find.text(t('export_choose_location')).evaluate().length;

  testWidgets('an archive of chosen caves asks about those only', (
    tester,
  ) async {
    await seed(tester);
    await tester.runAsync(() => markProtection(db, cave));
    await pumpScreenWithToasts(
      tester,
      container,
      const DataExportImportPage(testArchiveSource: ''),
    );
    await tapText(tester, t('export_scope_selected'));
    await tapText(tester, t('export_choose_caves'));
    await tapText(tester, 'Open cave');
    await tapText(tester, t('done'));

    await tapText(tester, t('export_full_archive'));
    expect(find.text(t('protected_export_title')), findsNothing);
    expect(asksWhere(), 1);

    await tapText(tester, '1 cave chosen');
    await tapText(tester, 'Invented cave');
    await tapText(tester, t('done'));
    await tapText(tester, t('export_full_archive'));
    expect(find.text(t('protected_export_title')), findsOneWidget);
    expect(asksWhere(), 1);
    await tapText(tester, t('cancel'));
    await leave(tester);
  });

  for (final MapEntry(key: name, value: (open, start)) in ways.entries) {
    testWidgets('$name goes straight on without protected caves', (
      tester,
    ) async {
      await seed(tester);
      await open(tester);
      await start(tester);
      expect(find.text(t('protected_export_title')), findsNothing);
      expect(asksWhere(), 1);
      await leave(tester);
    });

    testWidgets('$name asks when a protected cave is in it', (tester) async {
      await seed(tester);
      await tester.runAsync(() => markProtection(db, cave));
      await open(tester);

      await start(tester);
      expect(
        find.text(
          LocServ.inst.plural('protected_export_body', 1, {'count': '1'}),
        ),
        findsOneWidget,
      );
      expect(asksWhere(), 0);
      // Its name, once asked for.
      await tapText(tester, t('protected_show_names'));
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Invented cave'),
        ),
        findsOneWidget,
      );
      expect(find.text('Open cave'), findsNothing);

      await tapText(tester, t('cancel'));
      expect(find.text(t('protected_export_title')), findsNothing);
      expect(asksWhere(), 0);

      await start(tester);
      await tapText(tester, t('protected_export_anyway'));
      expect(asksWhere(), 1);
      await leave(tester);
    });
  }

  testWidgets('says that marks are missing, each time until the caver puts '
      'it away', (tester) async {
    await seed(tester);
    await tester.runAsync(() => leaveMarksMissing(db, cave));
    final (open, start) = ways['the sync archive']!;
    await open(tester);

    await start(tester);
    expect(find.text(t('protection_unknown_title')), findsOneWidget);
    expect(find.text(t('protection_unknown')), findsOneWidget);
    expect(find.text(t('protected_show_names')), findsNothing);
    await tapText(tester, t('cancel'));
    expect(asksWhere(), 0);

    // Ticked, but the export was called off: nothing was settled.
    await start(tester);
    await tapText(tester, t('protection_unknown_put_away'));
    await tapText(tester, t('cancel'));
    await start(tester);
    expect(find.text(t('protection_unknown')), findsOneWidget);
    await tapText(tester, t('protected_export_anyway'));
    expect(asksWhere(), 1);

    await start(tester);
    await tapText(tester, t('protection_unknown_put_away'));
    await tapText(tester, t('protected_export_anyway'));
    expect(asksWhere(), 2);
    await start(tester);
    expect(find.text(t('protection_unknown')), findsNothing);
    expect(asksWhere(), 3);
    await leave(tester);
  });

  testWidgets('names the caves known to be protected while marks are '
      'missing', (tester) async {
    await seed(tester);
    await tester.runAsync(() async {
      await leaveMarksMissing(db, cave);
      await markProtection(db, cave);
    });
    final (open, start) = ways['the sync archive']!;
    await open(tester);
    await start(tester);
    expect(find.text(t('protected_export_title')), findsOneWidget);
    expect(find.text(t('protected_show_names')), findsOneWidget);
    expect(find.text(t('protection_unknown')), findsOneWidget);
    await tapText(tester, t('cancel'));
    await leave(tester);
  });

  testWidgets('an export stops when the check itself fails', (tester) async {
    checkFails = true;
    await seed(tester);
    final (open, start) = ways['the sync archive']!;
    await open(tester);
    await start(tester);
    expect(find.text(t('protected_check_failed')), findsOneWidget);
    expect(asksWhere(), 0);
    await leave(tester);
  });

  testWidgets('places as GPX ask about the places in the file only', (
    tester,
  ) async {
    await seed(tester);
    // Protected, but without coordinates, so not in the file.
    await tester.runAsync(() async {
      final places = container.read(cavePlaceRepositoryProvider);
      await places.addCavePlace(cave, 'No position');
      final hidden = await places.findCavePlaceByTitle(cave, 'No position');
      await markProtection(db, hidden!.uuid);
    });
    final (open, start) = ways['places as GPX']!;
    await open(tester);
    await start(tester);
    expect(find.text(t('protected_export_title')), findsNothing);
    expect(asksWhere(), 1);
    await leave(tester);
  });
}
