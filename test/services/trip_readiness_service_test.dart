import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/providers/trip_readiness_providers.dart';
import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/trip_readiness/camera_permission_gate.dart';
import 'package:speleoloc/services/trip_readiness/detection_status.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness_service.dart';
import 'package:speleoloc/utils/clock.dart';

class _FakeCamera implements CameraPermissionGate {
  _FakeCamera(this.current, {this.afterRequest});

  CameraReadiness current;
  final CameraReadiness? afterRequest;
  int settingsOpened = 0;

  @override
  Future<CameraReadiness> status() async => current;

  @override
  Future<CameraReadiness> request() async => current = afterRequest ?? current;

  @override
  Future<void> openSystemSettings() async => settingsOpened++;
}

class _FakeDetection implements DetectionStatus {
  @override
  DetectionReadiness readiness = DetectionReadiness.off;

  @override
  Future<void> turnOn() async => readiness = DetectionReadiness.running;
}

/// The facts the start-trip card shows come from where the rest of the app
/// keeps them, so the card cannot tell a different story than the screens
/// that fix each one.
void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late FakeClock clock;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    clock = FakeClock(DateTime.utc(2026, 11, 5, 8, 14));
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(clock),
      ],
    );
  });

  tearDown(() async {
    // Services started while building may still be reading the database.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    container.dispose();
    await db.close();
  });

  TripReadinessService service({
    CameraPermissionGate? camera,
    DetectionStatus? detection,
  }) => TripReadinessService(
    currentUser: container.read(currentUserServiceProvider),
    users: container.read(userRepositoryProvider),
    templates: container.read(tripReportTemplateRepositoryProvider),
    ftpProfiles: container.read(ftpProfileRepositoryProvider),
    lastSync: container.read(lastSyncTimeProvider),
    camera: camera ?? _FakeCamera(CameraReadiness.granted),
    detection: detection ?? _FakeDetection(),
  );

  test('a fresh install has nobody, no template, no sync', () async {
    final r = await service().read();

    expect(r.username, isNull);
    expect(r.hasReportTemplate, isFalse);
    expect(r.lastSync, isNull);
    expect(r.ftpConfigured, isFalse);
  });

  test('names the chosen user, but not the automatic placeholder', () async {
    final currentUser = container.read(currentUserServiceProvider);
    await currentUser.currentOrSystem();
    expect((await service().read()).username, isNull);

    final ana = await container
        .read(userRepositoryProvider)
        .addUser(username: 'ana');
    await currentUser.setCurrentUser(ana);
    expect((await service().read()).username, 'ana');
  });

  test('sees a report template once one is added', () async {
    await container
        .read(tripReportTemplateRepositoryProvider)
        .insertTripReportTemplate(
          title: 'Club report',
          fileName: 'club.odt',
          fileSize: 10,
          format: 'odt',
        );

    expect((await service().read()).hasReportTemplate, isTrue);
  });

  test('the last sync is the later of FTP and the club server', () async {
    final configs = container.read(configurationRepositoryProvider);
    final ftpAt = DateTime.utc(2026, 11, 4, 18);
    await configs.writeString(
      ConfigKey.ftpLastSyncedAt,
      '${ftpAt.millisecondsSinceEpoch}',
    );
    expect((await service().read()).lastSync, (at: ftpAt, receivedOnly: false));

    await container
        .read(silexgisLocalStateProvider)
        .writeSetState('profile', 'set', cursor: 'c', setRevision: 1);
    expect((await service().read()).lastSync, (
      at: clock.now(),
      receivedOnly: false,
    ));
  });

  test('a sync that only received says so until one is complete', () async {
    final configs = container.read(configurationRepositoryProvider);
    Future<void> at(String key, DateTime when) =>
        configs.writeString(key, '${when.millisecondsSinceEpoch}');
    final complete = DateTime.utc(2026, 11, 1);
    final received = DateTime.utc(2026, 11, 3);
    await at(ConfigKey.ftpLastReceivedAt, received);
    expect((await service().read()).lastSync, (
      at: received,
      receivedOnly: true,
    ));
    await at(ConfigKey.ftpLastSyncedAt, complete);
    expect((await service().read()).lastSync?.receivedOnly, isTrue);

    final later = DateTime.utc(2026, 11, 4);
    await at(ConfigKey.ftpLastSyncedAt, later);
    expect((await service().read()).lastSync, (at: later, receivedOnly: false));
  });

  test('before finish times were kept, the newest upload stands in', () async {
    final configs = container.read(configurationRepositoryProvider);
    final newer = DateTime.utc(2026, 10, 2);
    await configs.writeString(
      ConfigKey.ftpLastUploadAt,
      'a=${DateTime.utc(2026, 9, 1).millisecondsSinceEpoch}\n'
      'b=${newer.millisecondsSinceEpoch}',
    );

    expect((await service().read()).lastSync, (at: newer, receivedOnly: false));
  });

  test('allowing the camera asks first, and opens the system settings only '
      'when the system will not ask any more', () async {
    final askable = _FakeCamera(
      CameraReadiness.askable,
      afterRequest: CameraReadiness.granted,
    );
    await service(camera: askable).allowCamera();
    expect(askable.settingsOpened, 0);
    expect(askable.current, CameraReadiness.granted);

    final blocked = _FakeCamera(CameraReadiness.blocked);
    await service(camera: blocked).allowCamera();
    expect(blocked.settingsOpened, 1);
  });

  test('a denial just given to the prompt does not send the caver on to '
      'the system settings', () async {
    // The system answers "will not ask again" right after the second no.
    final deniedNow = _FakeCamera(
      CameraReadiness.askable,
      afterRequest: CameraReadiness.blocked,
    );
    await service(camera: deniedNow).allowCamera();
    expect(deniedNow.settingsOpened, 0);
    expect(deniedNow.current, CameraReadiness.blocked);

    await service(camera: deniedNow).allowCamera();
    expect(deniedNow.settingsOpened, 1, reason: 'asked again, it was blocked');
  });

  test('turning detection on goes through the detection switch', () async {
    final detection = _FakeDetection();
    final s = service(detection: detection);
    expect((await s.read()).detection, DetectionReadiness.off);

    await s.turnOnDetection();

    expect((await s.read()).detection, DetectionReadiness.running);
  });
}
