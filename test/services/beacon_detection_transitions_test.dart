import 'dart:async';
import 'dart:io';

import 'package:dchs_flutter_beacon/dchs_flutter_beacon.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/beacon/beacon_detection_host.dart';
import 'package:speleoloc/services/beacon/beacon_detection_platform.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/beacon/beacon_match_engine.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/beacon/beacon_enabled_notice.dart';
import 'package:speleoloc/services/beacon/shared_beacon_ranging.dart';
import 'package:speleoloc/services/database_swap/live_database_swap.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/services/trip_record_outcome.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;
  late _FakePlatform platform;
  late _RecordingHost host;
  StreamController<RangingResult>? rangingSource;
  late int nativeStarts;
  late int nativeListeners;
  late int configReads;
  late bool configEnabled;
  late int cooldownSec;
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
          cooldownSec: cooldownSec,
          // The in-app sound needs an audio plugin a test does not have.
          soundEnabled: false,
        );
      },
      host: host,
      platform: platform,
      ranging: SharedBeaconRanging(
        startRanging: (_) {
          final native = rangingSource = StreamController<RangingResult>(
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

  const tagUuid = 'FDA50693-A4E2-4FB1-AFCF-C6EB07647825';

  /// An invented cave with one place carrying an iBeacon, and a trip
  /// recording in that cave; returns the trip.
  Future<Uuid> registerIBeaconWithTrip() async {
    await container.read(currentUserServiceProvider).initialize();
    final cave = await container
        .read(caveRepositoryProvider)
        .addCave('Invented Cave');
    final places = container.read(cavePlaceRepositoryProvider);
    await places.addCavePlace(cave, 'Invented Gallery');
    final place = (await places.getCavePlaces(cave)).single.uuid;
    await container
        .read(beaconRepositoryProvider)
        .registerBeacon(
          cavePlaceUuid: place,
          caveUuid: cave,
          proximityUuid: tagUuid,
          major: 1,
          minor: 2,
        );
    final trip = await container
        .read(caveTripServiceProvider)
        .startTrip(cave, 'Invented trip');
    await pumpEventQueue();
    return trip;
  }

  /// Two strong sightings in a row: enough for the default debounce.
  Future<void> nearTag() async {
    for (var i = 0; i < 2; i++) {
      rangingSource!.add(
        RangingResult.from({
          'region': {'identifier': 'invented'},
          'beacons': [
            {
              'proximityUUID': tagUuid,
              'major': 1,
              'minor': 2,
              'rssi': -50,
              'accuracy': 0.5,
            },
          ],
        }),
      );
    }
    await pumpEventQueue();
  }

  Future<int> pointCount(Uuid trip) async =>
      (await container.read(caveTripRepositoryProvider).getTripPoints(trip))
          .length;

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
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
    platform = _FakePlatform();
    host = _RecordingHost();
    rangingSource = null;
    nativeStarts = 0;
    nativeListeners = 0;
    configReads = 0;
    configEnabled = true;
    cooldownSec = 300;
    ruuviListeners = 0;
    mostRuuviListeners = 0;
  });

  tearDown(() async {
    await detection.stop();
    await pumpEventQueue();
    container.dispose();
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

  group('the engine detaching', () {
    test('after background mode stops detection and its service', () async {
      final d = service(background: true);
      await d.start();
      leaveApp(d);
      await pumpEventQueue();
      expect(platform.serviceRunning, isTrue);

      platform.lifecycleState = AppLifecycleState.detached;
      d.onLifecycle(AppLifecycleState.detached);
      await pumpEventQueue();

      expectStoppedWithNothingSubscribed();
      expect(platform.calls.last, 'serviceStop');
      expect(platform.serviceRunning, isFalse);
    });

    test('while on screen stops detection and its service', () async {
      final d = service(background: true);
      await d.start();
      await pumpEventQueue();

      d.onLifecycle(AppLifecycleState.detached);
      await pumpEventQueue();

      expectStoppedWithNothingSubscribed();
      expect(platform.serviceRunning, isFalse);
    });
  });

  test('inactive and hidden leave background detection as it is', () async {
    final d = service(background: true);
    await d.start();
    leaveApp(d);
    await pumpEventQueue();
    final callsBefore = List.of(platform.calls);

    d.onLifecycle(AppLifecycleState.inactive);
    d.onLifecycle(AppLifecycleState.hidden);
    await pumpEventQueue();

    expect(d.isRunning, isTrue);
    expect(platform.serviceRunning, isTrue);
    expect(platform.calls, callsBefore);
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

  group('a database swap', () {
    test('restarts a running detection on the new database', () async {
      final d = service();
      await d.start();
      final restored = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(restored.close);

      replaceAppDatabase(restored);
      await pumpEventQueue();

      expect(d.isRunning, isTrue);
      expect(configReads, 2);
      expect(nativeListeners, 1);
      await d.stop();
    });

    test('from the start-up failure screen does not start detection the app '
        'has not started yet', () async {
      service();
      final docs = await Directory.systemTemp.createTemp('beacon_retry_');
      addTearDown(() => docs.delete(recursive: true));
      final opened = <AppDatabase>[];
      addTearDown(() async {
        for (final db in opened) {
          await db.close();
        }
      });
      final swap = LiveDatabaseSwap(
        documentsDirectory: () async => docs,
        currentDatabase: () => db,
        openLiveDatabase: () {
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          opened.add(db);
          return db;
        },
      );

      await swap.reopenLiveDatabase();
      await swap.discardLiveDatabase();
      await pumpEventQueue();

      expect(configReads, 0);
      expect(platform.calls, isEmpty);
      expect(detection.isRunning, isFalse);
    });

    test('leaves a stopped detection stopped', () async {
      final d = service();
      await d.start();
      await d.stop();
      final restored = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(restored.close);

      replaceAppDatabase(restored);
      await pumpEventQueue();

      expect(configReads, 1);
      expectStoppedWithNothingSubscribed();
    });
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

  group('a detection', () {
    test('stays in its cooldown when the app leaves the screen and comes '
        'back', () async {
      final d = service();
      final trip = await registerIBeaconWithTrip();
      await d.start();
      await pumpEventQueue();
      await nearTag();
      expect(host.placesDetected, 1);

      // A photo taken through the camera app, say.
      leaveApp(d);
      await pumpEventQueue();
      expect(d.isRunning, isFalse);
      returnToApp(d);
      await pumpEventQueue();
      expect(d.isRunning, isTrue);
      await nearTag();

      expect(host.placesDetected, 1);
      expect(await pointCount(trip), 1);
    });

    test('is heard again at once after the cooldown is shortened in '
        'settings', () async {
      final d = service();
      await registerIBeaconWithTrip();
      await d.start();
      await pumpEventQueue();
      await nearTag();
      expect(host.placesDetected, 1);

      cooldownSec = 10;
      await d.restart();
      await pumpEventQueue();
      await nearTag();

      expect(host.placesDetected, 2);
    });

    test('is heard again at once on a database restored with the same '
        'tag', () async {
      final d = service();
      await registerIBeaconWithTrip();
      await d.start();
      await pumpEventQueue();
      await nearTag();
      expect(host.placesDetected, 1);

      final restored = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(restored.close);
      await restored.customStatement('PRAGMA foreign_keys = OFF');
      await restored
          .into(restored.cavePlaceBeacons)
          .insert(
            CavePlaceBeaconsCompanion.insert(
              uuid: Uuid.v7(),
              cavePlaceUuid: Uuid.v7(),
              caveUuid: Uuid.v7(),
              proximityUuid: const Value(tagUuid),
              major: const Value(1),
              minor: const Value(2),
            ),
          );
      replaceAppDatabase(restored);
      await pumpEventQueue();
      await nearTag();

      expect(host.placesDetected, 2);
    });

    test('registered only on a replaced database is not matched before the '
        'new database reports its tags', () async {
      final d = service();
      await registerIBeaconWithTrip();
      await d.start();
      await pumpEventQueue();

      final restored = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(restored.close);
      // Statements outside an open transaction wait for it, so the new
      // registration watch has not reported yet.
      final watchHeld = Completer<void>();
      final held = restored.transaction(() => watchHeld.future);
      await pumpEventQueue();
      replaceAppDatabase(restored);
      await pumpEventQueue();
      expect(d.isRunning, isTrue);
      await nearTag();

      expect(host.placesDetected, 0);
      watchHeld.complete();
      await held;
    });

    test('still being identified when the app leaves the screen records its '
        'point but says nothing', () async {
      final d = service();
      final trip = await registerIBeaconWithTrip();
      await d.start();
      await pumpEventQueue();
      // Statements outside an open transaction wait for it, so the
      // trigger's lookup waits here.
      final lookups = Completer<void>();
      final held = db.transaction(() => lookups.future);
      await pumpEventQueue();

      await nearTag();
      leaveApp(d);
      await pumpEventQueue();
      expect(d.isRunning, isFalse);
      lookups.complete();
      await held;
      await pumpEventQueue();

      expect(host.placesDetected, 0);
      expect(host.placesOpened, 0);
      expect(await pointCount(trip), 1);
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

class _RecordingHost implements BeaconDetectionHost {
  int placesDetected = 0;
  int placesOpened = 0;

  @override
  void permissionsMissing() {}

  @override
  void scanningRefused(String reason) {}

  @override
  void switchedOn(BeaconEnabledNotice notice) {}

  @override
  void placeDetected(CavePlace place, TripRecordOutcome? tripOutcome) =>
      placesDetected++;

  @override
  Future<void> openPlace(CavePlace place) async => placesOpened++;
}
