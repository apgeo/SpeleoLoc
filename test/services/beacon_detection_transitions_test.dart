import 'dart:async';

import 'package:dchs_flutter_beacon/dchs_flutter_beacon.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/beacon/beacon_detection_platform.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/beacon/beacon_match_engine.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/beacon/shared_beacon_ranging.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';

void main() {
  late AppDatabase db;
  late _FakePlatform platform;
  late int nativeStarts;
  late int nativeListeners;
  late int configReads;
  late bool configEnabled;
  late int ruuviListeners;
  late int mostRuuviListeners;
  late BeaconDetectionService detection;

  BeaconDetectionService service({bool background = false}) {
    detection = BeaconDetectionService.forTesting(
      featureEnabled: true,
      loadConfig: () async {
        configReads++;
        return BeaconDetectionConfig(
          enabled: configEnabled,
          backgroundEnabled: background,
        );
      },
      platform: platform,
      ranging: SharedBeaconRanging(
        startRanging: (_) {
          final native = StreamController<RangingResult>(
            onListen: () {
              nativeStarts++;
              nativeListeners++;
            },
            onCancel: () => nativeListeners--,
          );
          return native.stream;
        },
        buildRegions: (_) => [Region(identifier: 'invented')],
      ),
      ruuviSightings: () => StreamController<RuuviSighting>(
        onListen: () {
          ruuviListeners++;
          if (ruuviListeners > mostRuuviListeners) {
            mostRuuviListeners = ruuviListeners;
          }
        },
        onCancel: () => ruuviListeners--,
      ).stream,
    );
    return detection;
  }

  Future<void> registerRuuviTag() async {
    // The registration is all detection reads; the cave and place it would
    // hang on are left out.
    await db.customStatement('PRAGMA foreign_keys = OFF');
    await db
        .into(db.cavePlaceBeacons)
        .insert(
          CavePlaceBeaconsCompanion.insert(
            uuid: Uuid.v7(),
            cavePlaceUuid: Uuid.v7(),
            caveUuid: Uuid.v7(),
            beaconType: const Value(BeaconTypes.ruuvi),
            macAddress: const Value('00:11:22:33:44:55'),
          ),
        );
    await pumpEventQueue();
  }

  void leaveApp(BeaconDetectionService d) {
    platform.lifecycleState = AppLifecycleState.paused;
    d.onLifecycle(AppLifecycleState.paused);
  }

  void returnToApp(BeaconDetectionService d) {
    platform.lifecycleState = AppLifecycleState.resumed;
    d.onLifecycle(AppLifecycleState.resumed);
  }

  void expectStoppedWithNothingSubscribed() {
    expect(detection.isRunning, isFalse);
    expect(nativeListeners, 0, reason: 'ranging left running');
    expect(platform.btStates.hasListener, isFalse);
    expect(ruuviListeners, 0, reason: 'Ruuvi scan left running');
  }

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    appDatabase = db;
    platform = _FakePlatform();
    nativeStarts = 0;
    nativeListeners = 0;
    configReads = 0;
    configEnabled = true;
    ruuviListeners = 0;
    mostRuuviListeners = 0;
  });

  tearDown(() async {
    await detection.stop();
    await pumpEventQueue();
    await db.close();
  });

  test('start and stop in rapid fire end stopped with nothing '
      'subscribed', () async {
    final d = service();

    unawaited(d.start());
    unawaited(d.stop());
    unawaited(d.start());
    await d.stop();
    await pumpEventQueue();

    expectStoppedWithNothingSubscribed();
  });

  test('a stop while start awaits the platform wins', () async {
    final d = service();
    final gate = platform.initializeGate = Completer<void>();

    final starting = d.start();
    await pumpEventQueue();
    expect(platform.calls, contains('initialize'));
    final stopping = d.stop();
    gate.complete();
    await starting;
    await stopping;
    await pumpEventQueue();

    expectStoppedWithNothingSubscribed();
    expect(nativeStarts, 0, reason: 'ranging opened for a stopped start');
  });

  test('leaving the app while start awaits the platform enters background '
      'mode once started', () async {
    final d = service(background: true);
    final gate = platform.initializeGate = Completer<void>();

    unawaited(d.start());
    await pumpEventQueue();
    platform.lifecycleState = AppLifecycleState.paused;
    d.onLifecycle(AppLifecycleState.paused);
    gate.complete();
    await pumpEventQueue();

    expect(d.isRunning, isTrue);
    expect(nativeListeners, 1);
    // Off screen already, so the service can only be started without the
    // location type.
    expect(platform.calls, contains('serviceStart location=false'));
    expect(platform.calls.last, 'scanPeriods 5000/25000');
  });

  test('without background mode, leaving the app while start awaits the '
      'platform stops detection', () async {
    final d = service();
    final gate = platform.initializeGate = Completer<void>();

    unawaited(d.start());
    await pumpEventQueue();
    d.onLifecycle(AppLifecycleState.paused);
    gate.complete();
    await pumpEventQueue();

    expectStoppedWithNothingSubscribed();
  });

  test('coming back while background mode is being entered returns to '
      'foreground scanning', () async {
    final d = service(background: true);
    await d.start();
    await pumpEventQueue();
    expect(platform.calls, contains('serviceStart location=true'));
    final gate = platform.scanPeriodGate = Completer<void>();

    platform.lifecycleState = AppLifecycleState.paused;
    d.onLifecycle(AppLifecycleState.paused);
    await pumpEventQueue();
    platform.lifecycleState = AppLifecycleState.resumed;
    d.onLifecycle(AppLifecycleState.resumed);
    platform.scanPeriodGate = null;
    gate.complete();
    await pumpEventQueue();

    expect(d.isRunning, isTrue);
    expect(nativeListeners, 1);
    expect(platform.calls.where((c) => c.startsWith('scanPeriods')), [
      'scanPeriods 5000/25000',
      'scanPeriods 1100/0',
    ]);
  });

  test('a repeated start is idempotent', () async {
    final d = service();

    await Future.wait([d.start(), d.start()]);
    await d.start();
    await pumpEventQueue();

    expect(d.isRunning, isTrue);
    expect(configReads, 1);
    expect(platform.calls.where((c) => c == 'initialize'), hasLength(1));
    expect(nativeStarts, 1);
    expect(nativeListeners, 1);
  });

  test('a restart re-reads the config and keeps one subscription', () async {
    final d = service();
    await d.start();

    await Future.wait([d.restart(), d.restart()]);
    await pumpEventQueue();

    expect(d.isRunning, isTrue);
    // Both were asked for before either ran, so they restart once.
    expect(configReads, 2);
    expect(nativeListeners, 1);
  });

  group('a service left running by an earlier run of the app', () {
    setUp(() => platform.serviceRunning = true);

    test('is replaced on screen, and leaving the app keeps detection '
        'running', () async {
      final d = service(background: true);
      await d.start();
      await pumpEventQueue();
      expect(
        platform.calls,
        containsAllInOrder(['serviceStop', 'serviceStart location=true']),
      );

      leaveApp(d);
      await pumpEventQueue();

      expect(d.isRunning, isTrue);
      expect(platform.serviceRunning, isTrue);
      expect(platform.calls.last, 'scanPeriods 5000/25000');
    });

    test('is adopted when detection starts off screen', () async {
      final d = service(background: true);
      final gate = platform.initializeGate = Completer<void>();
      unawaited(d.start());
      await pumpEventQueue();
      leaveApp(d);
      gate.complete();
      await pumpEventQueue();

      expect(d.isRunning, isTrue);
      expect(platform.serviceRunning, isTrue);
      expect(platform.calls, isNot(contains('serviceStop')));
      expect(platform.calls.last, 'scanPeriods 5000/25000');
    });

    test('is stopped by switching detection off', () async {
      final d = service();
      await d.start();
      await pumpEventQueue();
      expect(platform.serviceRunning, isTrue);

      configEnabled = false;
      await d.setEnabled(false);
      await pumpEventQueue();

      expect(d.isRunning, isFalse);
      expect(platform.calls, contains('serviceStop'));
      expect(platform.serviceRunning, isFalse);
    });
  });

  group('Ruuvi scan', () {
    test('runs on screen and off screen with one subscription, and stops '
        'with detection', () async {
      final d = service(background: true);
      await d.start();
      await registerRuuviTag();
      expect(ruuviListeners, 1);

      leaveApp(d);
      await pumpEventQueue();
      expect(ruuviListeners, 1, reason: 'no burst open off screen');

      await d.stop();
      await pumpEventQueue();
      expectStoppedWithNothingSubscribed();
      expect(mostRuuviListeners, 1);
    });

    test('leaving and returning in rapid fire ends on screen with one '
        'subscription', () async {
      final d = service(background: true);
      await d.start();
      await registerRuuviTag();

      leaveApp(d);
      returnToApp(d);
      leaveApp(d);
      returnToApp(d);
      await pumpEventQueue();

      expect(d.isRunning, isTrue);
      expect(ruuviListeners, 1);
      expect(mostRuuviListeners, 1);
    });

    test(
      'a tag registered while the app is off screen gets its scan',
      () async {
        final d = service(background: true);
        await d.start();
        leaveApp(d);
        await pumpEventQueue();
        expect(ruuviListeners, 0);

        await registerRuuviTag();

        expect(ruuviListeners, 1);
      },
    );
  });
}

class _FakePlatform implements BeaconDetectionPlatform {
  @override
  bool get isAndroid => true;

  @override
  AppLifecycleState? lifecycleState = AppLifecycleState.resumed;

  final calls = <String>[];
  final btStates = StreamController<BluetoothState>.broadcast();
  Completer<void>? initializeGate;
  Completer<void>? scanPeriodGate;

  @override
  Future<bool> permissionsAlreadyGranted() async => true;

  @override
  Future<bool> locationServiceEnabled() async => true;

  @override
  Future<void> initializeScanning() async {
    calls.add('initialize');
    await initializeGate?.future;
  }

  @override
  Future<List<String>> loadRegionUuids() async => const [
    '00000000-1111-2222-3333-444444444444',
  ];

  @override
  Stream<BluetoothState> bluetoothStateChanged() => btStates.stream;

  @override
  Future<void> setScanPeriods({
    required int scanMs,
    required int betweenMs,
  }) async {
    calls.add('scanPeriods $scanMs/$betweenMs');
    await scanPeriodGate?.future;
  }

  /// Like the plugin: the service outlives the Dart side that started it,
  /// and a second start while it runs is refused.
  bool serviceRunning = false;

  @override
  Future<bool> isServiceRunning() async => serviceRunning;

  @override
  Future<bool> startForegroundService({required bool withLocation}) async {
    calls.add('serviceStart location=$withLocation');
    if (serviceRunning) return false;
    return serviceRunning = true;
  }

  @override
  Future<void> stopForegroundService() async {
    calls.add('serviceStop');
    serviceRunning = false;
  }
}
