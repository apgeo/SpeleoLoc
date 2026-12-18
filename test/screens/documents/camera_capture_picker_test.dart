import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/data/repositories/configuration_repository.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/editors/camera_capture_page.dart';
import 'package:speleoloc/services/pending_capture_memory.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_readiness/camera_permission_gate.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/product_tour.dart';

import '../../support/pump_app.dart';

/// Stands in for the camera app: each pick answers with what the test set.
class _FakePicker extends ImagePicker {
  Object? cameraError;
  final List<ImageSource> picks = [];

  /// What a stopped run left behind, handed back by [retrieveLostData].
  LostDataResponse lost = LostDataResponse.empty();
  int retrieveCalls = 0;

  /// Runs while a pick is open, as the camera app would be in front.
  Future<void> Function()? whilePicking;

  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async {
    picks.add(source);
    await whilePicking?.call();
    if (source == ImageSource.camera && cameraError != null) {
      throw cameraError!;
    }
    return null;
  }

  @override
  Future<LostDataResponse> retrieveLostData() async {
    retrieveCalls++;
    return lost;
  }
}

class _FakeGate implements CameraPermissionGate {
  _FakeGate(this.readiness);

  final CameraReadiness readiness;
  int settingsOpened = 0;

  @override
  Future<CameraReadiness> status() async => readiness;

  @override
  Future<CameraReadiness> request() async => readiness;

  @override
  Future<void> openSystemSettings() async => settingsOpened++;
}

/// The camera screen when the camera cannot be used: it stays open, so the
/// gallery remains reachable, and a permission refused for good leads to
/// the system settings.
void main() {
  late Directory docs;
  late AppDatabase db;
  late ProviderContainer container;
  late _FakePicker picker;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_camera_docs_');
    mockPathProvider(documents: docs);
    picker = _FakePicker();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await docs.delete(recursive: true);
  });

  String t(String key) => LocServ.inst.t(key);

  /// Opens the camera page over a launcher page and reports what it popped.
  Future<List<Object?>> open(
    WidgetTester tester,
    _FakeGate gate, {
    Uuid? caveUuid,
  }) async {
    final popped = <Object?>[];
    await tester.runAsync(() => setAutoToursDisabled(true));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () async => popped.add(
                    await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => CameraCapturePage(
                          caveUuid: caveUuid,
                          picker: picker,
                          cameraPermission: gate,
                        ),
                      ),
                    ),
                  ),
                  child: const Text('open camera'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open camera'));
    await settleWithRealTime(tester);
    return popped;
  }

  testWidgets('no camera: the page stays and the gallery is reachable', (
    tester,
  ) async {
    picker.cameraError = PlatformException(code: 'no_available_camera');
    final popped = await open(tester, _FakeGate(CameraReadiness.granted));

    expect(popped, isEmpty);
    expect(find.byType(CameraCapturePage), findsOneWidget);
    expect(find.text(t('camera_error')), findsWidgets);
    expect(find.text(t('open_settings')), findsNothing);

    await tester.tap(find.text(t('pick_from_gallery')));
    await settleWithRealTime(tester, rounds: 2);
    expect(picker.picks.last, ImageSource.gallery);
  });

  testWidgets('a refusal that can still be asked again only warns', (
    tester,
  ) async {
    picker.cameraError = PlatformException(code: 'camera_access_denied');
    final popped = await open(tester, _FakeGate(CameraReadiness.askable));

    expect(popped, isEmpty);
    expect(find.text(t('camera_permission_denied')), findsWidgets);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(t('open_settings')), findsNothing);
    expect(find.text(t('pick_from_gallery')), findsOneWidget);
  });

  testWidgets('a refusal for good offers the system settings', (tester) async {
    picker.cameraError = PlatformException(code: 'camera_access_denied');
    final gate = _FakeGate(CameraReadiness.blocked);
    final popped = await open(tester, gate);

    expect(popped, isEmpty);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(t('open_settings')),
      ),
    );
    await settleWithRealTime(tester, rounds: 5);
    expect(gate.settingsOpened, 1);
    expect(find.byType(AlertDialog), findsNothing);

    // Back on the page, the way to the settings stays, beside the gallery.
    expect(find.byType(CameraCapturePage), findsOneWidget);
    expect(find.text(t('pick_from_gallery')), findsOneWidget);
    await tester.tap(find.text(t('open_settings')));
    await settleWithRealTime(tester, rounds: 2);
    expect(gate.settingsOpened, 2);
  });

  // Android may stop the app while the camera app is in front; the photo
  // then comes back through the picker's lost data on the next start.
  group('a photo from a run Android stopped', () {
    final android = TargetPlatformVariant.only(TargetPlatform.android);
    final granted = _FakeGate(CameraReadiness.granted);
    late PendingCaptureMemory memory;
    late Uuid takenFor;
    late Uuid openedFor;

    setUp(() async {
      memory = PendingCaptureMemory(ConfigurationRepository(db));
      takenFor = Uuid.v7();
      openedFor = Uuid.v7();
      for (final id in [takenFor, openedFor]) {
        await db.into(db.caves).insert(Cave(uuid: id, title: 'Invented $id'));
      }
    });

    /// A small picture where the picker would have left it.
    Future<File> leftBehind(WidgetTester tester) async =>
        (await tester.runAsync(() async {
          final f = File('${docs.path}/image_picker_lost.png');
          await f.writeAsBytes(img.encodePng(img.Image(width: 2, height: 2)));
          return f;
        }))!;

    /// Taps Save and gives the save, which runs on real file and database
    /// work, a bounded time to close the screen.
    Future<void> saveAndWait(WidgetTester tester, List<Object?> popped) async {
      await tester.tap(find.widgetWithText(FilledButton, t('save')));
      for (var i = 0; i < 60 && popped.isEmpty; i++) {
        await settleWithRealTime(tester, rounds: 1);
      }
    }

    Future<List<DocumentationFilesToGeofeature>> links() =>
        db.select(db.documentationFilesToGeofeatures).get();

    testWidgets(
      'is shown instead of the camera and saved where it was taken for',
      (tester) async {
        final photo = await leftBehind(tester);
        picker.lost = LostDataResponse(
          file: XFile(photo.path),
          type: RetrieveType.image,
        );
        await tester.runAsync(
          () => memory.remember(PendingCapture(caveUuid: takenFor)),
        );

        final popped = await open(tester, granted, caveUuid: openedFor);

        expect(picker.picks, isEmpty, reason: 'the camera is not opened');
        expect(find.text(t('camera_photo_recovered')), findsOneWidget);
        expect(await tester.runAsync(memory.read), isNull);

        await saveAndWait(tester, popped);

        expect(popped, [true]);
        final saved = (await tester.runAsync(links))!;
        expect(saved.single.geofeatureUuid, takenFor);
      },
      variant: android,
    );

    testWidgets('whose marker no longer reads is saved unlinked, and says so', (
      tester,
    ) async {
      final photo = await leftBehind(tester);
      picker.lost = LostDataResponse(
        file: XFile(photo.path),
        type: RetrieveType.image,
      );
      await tester.runAsync(
        () => ConfigurationRepository(
          db,
        ).writeString(PendingCaptureMemory.configKey, '{"cave": "garbled"}'),
      );

      final popped = await open(tester, granted, caveUuid: openedFor);

      expect(find.text(t('camera_photo_recovered_unlinked')), findsOneWidget);
      await saveAndWait(tester, popped);

      expect(popped, [true]);
      final rows = (await tester.runAsync(
        () => db.select(db.documentationFiles).get(),
      ))!;
      expect(rows, hasLength(1));
      expect(await tester.runAsync(links), isEmpty);
    }, variant: android);

    testWidgets('without this screen\'s marker belongs to another screen', (
      tester,
    ) async {
      final photo = await leftBehind(tester);
      picker.lost = LostDataResponse(
        file: XFile(photo.path),
        type: RetrieveType.image,
      );

      await open(tester, granted);

      expect(picker.retrieveCalls, 0);
      expect(picker.picks, [ImageSource.camera]);
    }, variant: android);

    testWidgets('is looked for only while a pick is open', (tester) async {
      PendingCapture? duringPick;
      picker.whilePicking = () async => duringPick = await memory.read();

      final popped = await open(tester, granted, caveUuid: openedFor);

      expect(duringPick?.caveUuid, openedFor);
      // Cancelling the shot leaves the screen and the marker with it.
      expect(popped, [null]);
      expect(await tester.runAsync(memory.read), isNull);
    }, variant: android);

    testWidgets('is never asked for off Android', (tester) async {
      await tester.runAsync(
        () => memory.remember(PendingCapture(caveUuid: takenFor)),
      );

      await open(tester, granted);

      expect(picker.retrieveCalls, 0);
      expect(picker.picks, [ImageSource.camera]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });
}
