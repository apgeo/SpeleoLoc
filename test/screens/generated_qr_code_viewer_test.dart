import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfx/pdfx.dart' show PlatformNotSupportedException;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/generated_qr_code_viewer.dart';
import 'package:speleoloc/services/cave_place_repository.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/storage/generated_files_export_service.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/localization.dart';

import '../support/invented_beacons.dart';
import '../support/layout_harness.dart';
import '../support/protection_marks.dart';
import '../support/pump_app.dart';
import '../support/toast_host.dart';

/// The QR sheet viewer builds the PDF for the places it is given, says so
/// when that fails and lets the user run it again, and hands the bytes it
/// built to the save dialog. Caves and places are invented.
void main() {
  useLayoutHarness();

  late AppDatabase db;
  late ProviderContainer container;
  late _FlakyPlaces places;
  late _SavingPicker picker;
  late Directory scratch;
  late Uuid cave;

  setUp(() {
    picker = _SavingPicker();
    FilePicker.platform = picker;
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        cavePlaceRepositoryProvider.overrideWith(
          (ref) => places = _FlakyPlaces(
            ref.watch(appDatabaseProvider),
            ref.watch(currentUserServiceProvider),
            ref.watch(changeLoggerProvider),
          ),
        ),
      ],
    );
    initRootContainer(container);
    scratch = Directory.systemTemp.createTempSync('speleoloc_qr_viewer_');
    addTearDown(() => scratch.deleteSync(recursive: true));
    mockPathProvider(documents: scratch, temporary: scratch);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  String t(String key) => LocServ.inst.t(key);

  /// Seeds an invented cave whose places [coded] carry a QR code and whose
  /// places [bare] carry none.
  Future<void> seed(
    WidgetTester tester, {
    List<String> coded = const ['Hall', 'Rift'],
    List<String> bare = const [],
  }) async {
    await tester.runAsync(() async {
      cave = await container
          .read(caveRepositoryProvider)
          .addCave('Invented cave');
      for (final title in coded) {
        final id = await seedPlaceIn(container, cave, title);
        await container
            .read(cavePlaceRepositoryProvider)
            .updateCavePlace(
              id,
              CavePlacesCompanion(
                qrCodeResourceIdentifier: Value('qinv${title.toLowerCase()}'),
              ),
            );
      }
      for (final title in bare) {
        await seedPlaceIn(container, cave, title);
      }
    });
  }

  Future<void> open(
    WidgetTester tester, {
    GeneratedFilesExportService exporter = const GeneratedFilesExportService(),
  }) async {
    await pumpScreenWithToasts(
      tester,
      container,
      GeneratedQRCodeViewer(caveUuid: cave, exporter: exporter),
    );
    // Laying the sheet out runs on another isolate.
    await settleWithRealTime(tester, rounds: 30);
  }

  /// Runs [body] where uncaught errors are collected. The PDF viewer
  /// package refuses to open a document on the desktop host these tests run
  /// on, and reports that as an uncaught error of its own; anything else
  /// uncaught, or thrown by [body], still fails the test.
  void viewerTest(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (tester) async {
      final finished = Completer<void>();
      final uncaught = <Object>[];
      unawaited(
        runZonedGuarded(() async {
              try {
                await body(tester);
              } catch (e) {
                uncaught.add(e);
              } finally {
                finished.complete();
              }
            }, (e, _) => uncaught.add(e)) ??
            Future<void>.value(),
      );
      await finished.future;
      final unexpected = uncaught.where(
        (e) => e is! PlatformNotSupportedException,
      );
      if (unexpected.isNotEmpty) throw unexpected.first;
    });
  }

  Finder export() => find.text(t('export'));

  bool refreshEnabled(WidgetTester tester) =>
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.refresh))
          .onPressed !=
      null;

  viewerTest('a sheet of a protected cave asks before it is saved', (
    tester,
  ) async {
    await seed(tester);
    await tester.runAsync(() => markProtection(db, cave));
    await open(tester);

    await tester.tap(export());
    await settleWithRealTime(tester);
    expect(find.text(t('protected_export_title')), findsOneWidget);
    await tester.tap(find.text(t('cancel')));
    await settleWithRealTime(tester);
    expect(picker.saveCalls, 0);

    await tester.tap(export());
    await settleWithRealTime(tester);
    await tester.tap(find.text(t('protected_export_anyway')));
    await settleWithRealTime(tester);
    expect(picker.saveCalls, 1);
  });

  viewerTest('while the sheet is built the toolbar waits and a message '
      'says why', (tester) async {
    await seed(tester);
    await pumpScreenWithToasts(
      tester,
      container,
      GeneratedQRCodeViewer(caveUuid: cave),
    );
    expect(find.text(t('generating_pdf')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(refreshEnabled(tester), isFalse);
    expect(export(), findsNothing);
    await settleWithRealTime(tester, rounds: 30);
  });

  viewerTest('a built sheet offers export and a regenerate button', (
    tester,
  ) async {
    await seed(tester);
    await open(tester);

    expect(find.text(t('generating_pdf')), findsNothing);
    expect(find.text(t('qr_generate_failed')), findsNothing);
    expect(export(), findsOneWidget);
    expect(refreshEnabled(tester), isTrue);
    expect(places.reads, 1);
  });

  viewerTest('regenerating reads the places again', (tester) async {
    await seed(tester);
    await open(tester);
    await tester.tap(find.byIcon(Icons.refresh));
    await settleWithRealTime(tester, rounds: 30);
    expect(places.reads, 2);
    expect(export(), findsOneWidget);
  });

  viewerTest('a failure says so, offers no export, and regenerating '
      'recovers', (tester) async {
    await seed(tester);
    places.failReads = true;
    await open(tester);

    expect(find.text(t('qr_generate_failed')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(export(), findsNothing);
    expect(refreshEnabled(tester), isTrue);

    places.failReads = false;
    await tester.tap(find.byIcon(Icons.refresh));
    await settleWithRealTime(tester, rounds: 30);

    expect(find.text(t('qr_generate_failed')), findsNothing);
    expect(export(), findsOneWidget);
  });

  viewerTest('export hands the PDF to the save dialog and writes what '
      'it built', (tester) async {
    await seed(tester);
    await open(tester);

    picker.target = '${scratch.path}/out.pdf';
    await tester.tap(export());
    await settleWithRealTime(tester);

    expect(picker.savedName, 'cave_places_qr.pdf');
    final bytes = File(picker.target!).readAsBytesSync();
    expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
    expect(find.textContaining(t('files_saved')), findsOneWidget);
    await drainToasts(tester);
  });

  viewerTest('cancelling the save dialog writes nothing and says '
      'nothing', (tester) async {
    await seed(tester);
    await open(tester);

    picker.target = null;
    await tester.tap(export());
    await settleWithRealTime(tester);

    expect(picker.saveCalls, 1);
    expect(find.textContaining(t('files_saved')), findsNothing);
    expect(find.text(t('files_save_failed')), findsNothing);
  });

  Future<void> chooseImages(WidgetTester tester, {required bool zip}) =>
      tester.runAsync(() async {
        final config = container.read(configurationRepositoryProvider);
        await config.writeString('qr_output_kind', 'images');
        await config.writeJson(qrGenerationConfigKey, {
          'exportImagesAsZip': zip,
        });
      });

  viewerTest('image output shows the images it built', (tester) async {
    await seed(tester);
    await chooseImages(tester, zip: false);
    await open(tester);

    expect(find.text(t('no_generated_files')), findsNothing);
    expect(
      find.text(t('qr_images_generated_other').replaceAll('{count}', '2')),
      findsOneWidget,
    );
    expect(find.byType(Image), findsNWidgets(2));
    expect(find.text('Hall.png'), findsOneWidget);
    expect(export(), findsOneWidget);
  });

  viewerTest('with zip on, images are exported as one zip', (tester) async {
    await seed(tester);
    await chooseImages(tester, zip: true);
    await open(tester);

    picker.target = '${scratch.path}/qr_codes.zip';
    await tester.tap(export());
    await settleWithRealTime(tester);

    expect(picker.saveCalls, 1);
    expect(picker.savedName, 'qr_codes.zip');
    final bytes = File(picker.target!).readAsBytesSync();
    expect(String.fromCharCodes(bytes.sublist(0, 2)), 'PK');
    await drainToasts(tester);
  });

  viewerTest('with zip off, a desktop export writes each image into the '
      'chosen folder', (tester) async {
    await seed(tester);
    await chooseImages(tester, zip: false);
    await open(
      tester,
      exporter: const GeneratedFilesExportService(savesThroughDialog: false),
    );

    final folder = Directory('${scratch.path}/out')..createSync();
    picker.folder = folder.path;
    await tester.tap(export());
    await settleWithRealTime(tester);

    expect(picker.saveCalls, 0);
    final names = folder.listSync().map((e) => e.uri.pathSegments.last);
    expect(names, unorderedEquals(['Hall.png', 'Rift.png']));
    await drainToasts(tester);
  });

  viewerTest('with zip off, a phone export hands each image to the save '
      'dialog and stops when one is cancelled', (tester) async {
    await seed(tester);
    await chooseImages(tester, zip: false);
    await open(
      tester,
      exporter: const GeneratedFilesExportService(savesThroughDialog: true),
    );

    picker.target = 'content://invented/document';
    await tester.tap(export());
    await settleWithRealTime(tester);

    expect(picker.savedNames, ['Hall.png', 'Rift.png']);
    expect(picker.savedBytes.every((b) => b != null && b.isNotEmpty), isTrue);
    expect(picker.folderCalls, 0);
    expect(find.text('${t('files_saved')}: 2'), findsOneWidget);
    await drainToasts(tester);

    picker
      ..savedNames.clear()
      ..target = null;
    await tester.tap(export());
    await settleWithRealTime(tester);
    expect(picker.savedNames, ['Hall.png']);
    expect(find.textContaining(t('files_saved')), findsNothing);
  });

  String skipped(int n) =>
      LocServ.inst.plural('qr_places_without_code_skipped', n, {'count': '$n'});

  viewerTest('places without a code are left out and counted', (tester) async {
    await seed(tester, bare: ['Sump']);
    await chooseImages(tester, zip: false);
    await open(tester);

    expect(find.text(skipped(1)), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(2));
    expect(find.text('Sump.png'), findsNothing);
    expect(export(), findsOneWidget);
  });

  viewerTest('with no place carrying a code there is nothing to export', (
    tester,
  ) async {
    await seed(tester, coded: [], bare: ['Sump', 'Chimney']);
    await open(tester);

    expect(find.text(skipped(2)), findsOneWidget);
    expect(find.text(t('no_generated_files')), findsOneWidget);
    expect(export(), findsNothing);
  });

  viewerTest('a save that fails says so', (tester) async {
    await seed(tester);
    await open(tester);

    picker.target = '${scratch.path}/missing_folder/out.pdf';
    await tester.tap(export());
    await settleWithRealTime(tester);

    expect(find.text(t('files_save_failed')), findsOneWidget);
    await drainToasts(tester);
  });
}

class _FlakyPlaces extends CavePlaceRepository {
  _FlakyPlaces(super.db, super.user, super.logger);

  bool failReads = false;
  int reads = 0;

  @override
  Future<List<CavePlace>> getCavePlaces(Uuid caveUuid) async {
    reads++;
    if (failReads) throw StateError('invented failure');
    return super.getCavePlaces(caveUuid);
  }
}

/// A save dialog that answers with the path the test chose.
class _SavingPicker extends FilePicker {
  String? target;
  String? savedName;
  int saveCalls = 0;
  final savedNames = <String?>[];
  final savedBytes = <Uint8List?>[];
  String? folder;
  int folderCalls = 0;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    folderCalls++;
    return folder;
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    saveCalls++;
    savedName = fileName;
    savedNames.add(fileName);
    savedBytes.add(bytes);
    return target;
  }
}
