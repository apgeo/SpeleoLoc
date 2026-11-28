import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/editors/camera_capture_page.dart';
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
    if (source == ImageSource.camera && cameraError != null) {
      throw cameraError!;
    }
    return null;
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
  Future<List<Object?>> open(WidgetTester tester, _FakeGate gate) async {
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
}
