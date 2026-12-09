import 'dart:async';
import 'dart:io';

import 'package:dchs_flutter_beacon/dchs_flutter_beacon.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show AppLifecycleState;
import 'package:flutter/services.dart' show PlatformException;
import 'package:permission_handler/permission_handler.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/services/beacon/beacon_alert_notifier.dart';
import 'package:speleoloc/services/beacon/beacon_alert_sound.dart';
import 'package:speleoloc/services/beacon/beacon_detection_platform.dart';
import 'package:speleoloc/services/beacon/beacon_detection_host.dart';
import 'package:speleoloc/services/beacon/beacon_enabled_notice.dart';
import 'package:speleoloc/services/beacon/beacon_match_engine.dart';
import 'package:speleoloc/services/beacon/beacon_repository.dart';
import 'package:speleoloc/services/beacon/beacon_scan_helper.dart';
import 'package:speleoloc/services/beacon/ruuvi_detection_scan.dart';
import 'package:speleoloc/services/beacon/shared_beacon_ranging.dart';
import 'package:speleoloc/services/location/last_located_place.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_advertisement_parser.dart';
import 'package:speleoloc/services/ruuvi/ruuvi_scan_service.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/constants.dart';
import 'package:speleoloc/utils/serial_queue.dart';

/// Foreground automatic beacon detection.
///
/// While the app is in the foreground and detection is enabled, two frame
/// sources — iBeacon ranging and the shared Ruuvi advertisement scan
/// (active only while Ruuvi registrations exist) — feed one
/// [BeaconMatchEngine], and on a trigger:
///  1. resolves the identity to a registered cave place
///     ([BeaconRepository.findByIdentity] / [BeaconRepository.findByMac],
///     ambiguity resolved quietly by preferring the active-trip cave,
///     then the last-open cave),
///  2. stamps beacon health (last seen),
///  3. records a trip point when a trip is active in that cave
///     (exactly like a QR scan),
///  4. tells the caver through the [BeaconDetectionHost] the app attached —
///     and has it open the place when [BeaconDetectionConfig.autoOpenPlace]
///     is on.
///
/// Entrance start/stop-trip prompts remain QR-only: a modal dialog firing
/// while a caver walks past a beacon would be intrusive.
///
/// Lifecycle: [SpeleoLocApp] calls [onLifecycle]. Off screen, detection
/// switches to background mode when the caver enabled it, otherwise it
/// stops; start, stop and lifecycle changes run one at a time and the last
/// request wins. Never requests
/// permissions itself — [start] silently stays off until the user enables
/// detection in Settings → Beacon detection (which runs the request flow).
class BeaconDetectionService {
  /// The app's one instance is built by its provider, which the app's start,
  /// lifecycle and screens all read.
  BeaconDetectionService({required BeaconAlertNotifier alerts})
    : this._(alerts: alerts);

  BeaconDetectionService._({
    BeaconAlertNotifier? alerts,
    bool featureEnabled = BuildConfig.beaconsEnabled,
    Future<BeaconDetectionConfig> Function()? loadConfig,
    BeaconDetectionHost? host,
    BeaconDetectionPlatform? platform,
    SharedBeaconRanging? ranging,
    Stream<RuuviSighting> Function()? ruuviSightings,
  }) : _alerts = alerts ?? BeaconAlertNotifier(),
       _featureEnabled = featureEnabled,
       _loadConfig = loadConfig ?? BeaconDetectionConfig.load,
       _host = host,
       _platform = platform ?? PluginBeaconDetectionPlatform(),
       _ranging = ranging ?? SharedBeaconRanging.instance,
       _ruuviSightings =
           ruuviSightings ?? (() => RuuviScanService.instance.sightings) {
    // The registration watch subscribes against the appDatabase instance
    // current at start; re-subscribe whenever a restore/import swaps it.
    onAppDatabaseReplaced(() => unawaited(restart()));
  }

  @visibleForTesting
  factory BeaconDetectionService.forTesting({
    required bool featureEnabled,
    required Future<BeaconDetectionConfig> Function() loadConfig,
    BeaconDetectionHost? host,
    BeaconDetectionPlatform? platform,
    SharedBeaconRanging? ranging,
    Stream<RuuviSighting> Function()? ruuviSightings,
    BeaconAlertNotifier? alerts,
  }) = BeaconDetectionService._;

  /// False in builds that hide beacons. Such a build must never scan or
  /// show the background-service notification, even when a restored
  /// archive or an earlier install left detection switched on, because it
  /// has no screen to switch it off.
  final bool _featureEnabled;

  /// Alerts a detection made while the app is off screen.
  final BeaconAlertNotifier _alerts;
  final Future<BeaconDetectionConfig> Function() _loadConfig;
  final BeaconDetectionPlatform _platform;
  final SharedBeaconRanging _ranging;
  final Stream<RuuviSighting> Function() _ruuviSightings;

  /// The screens' side of detection. Until the app attaches one, detection
  /// still records trip points and alerts in the background, but says
  /// nothing on screen.
  BeaconDetectionHost? _host;

  /// Called once at start, before detection can first run.
  void attach(BeaconDetectionHost host) => _host = host;

  final _log = AppLogger.of('BeaconDetectionService');

  /// Mirrors [BeaconDetectionConfig.enabled] so lightweight UI (the drawer
  /// quick-toggle) can bind to the master switch without re-reading the
  /// config. Kept current by [start] (which loads the config on every
  /// launch/resume) and [setEnabled].
  final ValueNotifier<bool> enabledListenable = ValueNotifier(false);

  /// The place detection last opened, for "you are here" in the 3D viewer.
  /// The app's one instance: QR scans record into it too, through
  /// `lastLocatedPlaceProvider`.
  final LastLocatedPlace lastLocated = LastLocatedPlace();

  StreamSubscription<RangingResult>? _rangingSub;
  StreamSubscription<List<CavePlaceBeacon>>? _registrationsSub;
  StreamSubscription<BluetoothState>? _btStateSub;
  Timer? _startRetryTimer;

  /// One for the service's lifetime, so a tag's cooldown outlasts detection
  /// stopping and starting again: without background mode every lock of
  /// the screen or trip to the camera app stops it, and the caver is still
  /// at the tag when it starts again. A start replaces only the config;
  /// the registration watch drops the state of tags that went, and a
  /// restart forgets it all.
  final BeaconMatchEngine _engine = BeaconMatchEngine(
    const BeaconDetectionConfig(),
  );
  bool _running = false;
  bool get isRunning => _running;

  /// Delay before retrying a [start] that failed on a transient error
  /// (database still opening, platform channel not ready, Bluetooth
  /// adapter initializing). Retries stop as soon as one attempt gets far
  /// enough to read the config.
  static const _startRetryDelay = Duration(seconds: 30);

  /// Registered identities, mirrored from the watch — gates the passive
  /// Ruuvi health harvesting without a DB lookup per advertisement.
  Set<String> _registeredIdentities = const {};
  bool _ruuviNeeded = false;

  /// Proximity UUIDs of registered iBeacons, mirrored from the watch. iOS
  /// only ranges explicitly listed UUIDs (Android uses a wildcard region),
  /// so ranging must cover these on top of the Beacon Lab region list —
  /// otherwise a tag registered with a UUID the lab never saved is
  /// undetectable on iOS.
  Set<String> _registeredProximityUuids = const {};

  /// Ruuvi advertisements arrive ~every 1.3 s; telemetry writes are
  /// throttled to one per tag per minute.
  static const _ruuviHealthInterval = Duration(minutes: 1);
  final Map<String, DateTime> _lastRuuviHealth = {};

  /// Triggers from both frame sources, handled one at a time in arrival
  /// order: two detections close together would otherwise interleave their
  /// trip-point writes, and record points and open places in whichever
  /// order their lookups finished.
  final SerialQueue _triggers = SerialQueue();

  /// True between app-pause and app-resume while the foreground service
  /// keeps scanning; triggers then alert via notification + loud sound.
  bool _inBackground = false;

  /// The background-scanning foreground service, and whether it holds the
  /// location type that lets BLE scans deliver results in the background.
  bool _serviceRunning = false;
  bool _serviceHasLocation = false;

  /// Scan burst length in background duty-cycle mode.
  static const int _backgroundScanBurstMs = 5000;

  late final RuuviDetectionScan _ruuviScan = RuuviDetectionScan(
    sightings: _ruuviSightings,
    onSighting: _onRuuviSighting,
    onError: (Object e, StackTrace st) =>
        _log.warning('Detection ruuvi scan error', e, st),
  );

  /// AltBeacon foreground defaults, restored when returning to the app.
  static const int _foregroundScanPeriodMs = 1100;

  /// What detection was last asked to be. Start, stop, restart and the
  /// app's lifecycle changes run one at a time on [_transitions], and each
  /// moves detection towards the target as it stands when it runs, not as
  /// it stood when it was asked for. Overlapping requests (a pause while a
  /// start awaits the platform, a resume while background mode is being
  /// entered) so end in the last one, and repeated ones change nothing.
  _Target _target = _Target.stopped;

  /// A restart re-reads the config even when detection already runs.
  bool _restartPending = false;

  /// Separate from [_triggers]: a transition must not wait behind trigger
  /// handling, nor a trigger behind a platform call of a transition.
  final SerialQueue _transitions = SerialQueue();

  /// Starts detection when enabled AND permissions are already granted.
  /// Safe to call unconditionally (app start, resume, settings change) —
  /// every failure path only logs.
  Future<void> start() => _request(_Target.foreground);

  Future<void> stop() => _request(_Target.stopped);

  /// Re-reads config and restarts (settings page calls this on save, and
  /// every database swap). Detection nobody started stays stopped: a swap
  /// can come before the app has started it — a retry from the start-up
  /// failure screen opens the database again — and must not start it then.
  Future<void> restart() {
    if (_target == _Target.stopped) return Future.value();
    _restartPending = true;
    return _request(_target);
  }

  Future<void> _request(_Target target) {
    _target = target;
    return _transitions.add(_applyTarget);
  }

  Future<void> _applyTarget() async {
    final restarting = _restartPending;
    _restartPending = false;
    // Cooldowns are kept as end times, so one started under a longer
    // setting would outlast a shorter one just saved, and those of a
    // database just replaced would hold back the tags of the new one. The
    // registrations go too, until the new watch reports its own. A plain
    // stop and start (the app leaving the screen) keeps them all.
    if (restarting && _target != _Target.stopped) {
      _engine.updateRegistrations(const {});
    }
    switch (_target) {
      case _Target.stopped:
        await _stop();
      case _Target.foreground:
        if (restarting) {
          await _stop();
          await _start();
        } else if (_inBackground) {
          await _exitBackgroundMode();
        } else {
          await _start();
        }
      case _Target.background:
        if (restarting) {
          await _stop();
          await _start();
        }
        if (_running && _engine.config.backgroundEnabled) {
          await _enterBackgroundMode();
        } else {
          await _stop();
        }
    }
  }

  /// Whether a start that has just finished awaiting the platform should
  /// still begin scanning, or a stop requested meanwhile makes it moot.
  bool _startStillWanted(BeaconDetectionConfig config) => switch (_target) {
    _Target.stopped => false,
    _Target.foreground => true,
    _Target.background => config.backgroundEnabled,
  };

  Future<void> _start() async {
    // Every path that starts detection (launch, resume, settings, a
    // database swap, the start retry) comes through here.
    if (_running || !_featureEnabled) return;
    _startRetryTimer?.cancel();
    _startRetryTimer = null;
    try {
      final config = await _loadConfig();
      enabledListenable.value = config.enabled;
      if (!config.enabled) return;
      if (!await _platform.permissionsAlreadyGranted()) {
        _log.info(
          'Beacon detection enabled but permissions missing; '
          'staying off until granted via settings',
        );
        return;
      }
      if (!await _platform.locationServiceEnabled()) {
        // Android silently returns no BLE results with the location master
        // switch off; keep going (the switch may come on any time) but
        // leave a trace for "detection is enabled yet finds nothing".
        _log.warning(
          'Beacon detection started with location services off — '
          'Android will deliver no scan results until they are enabled',
        );
      }
      await _platform.initializeScanning();
      final regionUuids = await _platform.loadRegionUuids();
      if (!_startStillWanted(config)) return;

      _engine.config = config;
      _watchRegistrations();
      _watchBluetoothState();

      _listenRanging(regionUuids);
      _running = true;
      if (config.backgroundEnabled) await _startServiceWhileVisible();
      _log.info(
        'Beacon detection started '
        '(threshold ${config.rssiThresholdDbm} dBm, '
        'cooldown ${config.cooldownSec} s)',
      );
    } catch (e, st) {
      // Platform channels are unavailable in widget tests and detection
      // must never break app startup — log, stay off, and retry once the
      // transient cold-start condition may have cleared.
      _log.warning('Beacon detection failed to start', e, st);
      await _stop();
      _startRetryTimer = Timer(_startRetryDelay, () {
        _startRetryTimer = null;
        if (!_running) unawaited(_transitions.add(_applyTarget));
      });
    }
  }

  Future<void> _stop() async {
    // Cleared first: callbacks still arriving while the subscriptions
    // cancel must not re-arm anything.
    final wasRunning = _running;
    _running = false;
    _startRetryTimer?.cancel();
    _startRetryTimer = null;
    await _btStateSub?.cancel();
    _btStateSub = null;
    await _rangingSub?.cancel();
    _rangingSub = null;
    await _ruuviScan.off();
    await _registrationsSub?.cancel();
    _registrationsSub = null;
    _registeredIdentities = const {};
    _registeredProximityUuids = const {};
    _ruuviNeeded = false;
    _inBackground = false;
    await _stopForegroundService();
    if (wasRunning) _log.info('Beacon detection stopped');
  }

  /// Persists the master switch and applies it — the one enable/disable
  /// flow shared by the settings page and the drawer quick-toggle.
  /// Enabling runs the full permission flow (so detection can silently
  /// auto-start on every later app launch) and verifies the platform can
  /// scan; all user feedback is raised here so callers stay passive.
  /// Returns false when a permission or platform check blocked the change.
  Future<bool> setEnabled(bool enable) async {
    if (enable) {
      if (!await BeaconScanHelper.ensureAndroidPermissions()) {
        _host?.permissionsMissing();
        return false;
      }
      try {
        await BeaconScanHelper.initializeScanning(checkPermissions: true);
      } on PlatformException catch (e) {
        _host?.scanningRefused(e.message ?? e.code);
        return false;
      }
    }
    final config = await _loadConfig();
    if (enable && config.backgroundEnabled) {
      // Background mode is already configured (its settings toggle ran
      // this flow once) — but the grants can be revoked between sessions,
      // so re-ensure them: loud alerts need notification permission and
      // multi-hour scanning needs the battery-optimisation exemption
      // ("unrestricted" background usage).
      await _alerts.ensureInitialized();
      await _alerts.requestPermission();
      if (Platform.isAndroid &&
          !await Permission.ignoreBatteryOptimizations.isGranted) {
        await Permission.ignoreBatteryOptimizations.request();
      }
    }
    await config.copyWith(enabled: enable).save();
    enabledListenable.value = enable;
    await restart();
    if (enable) {
      _host?.switchedOn(
        enabledNoticeFor(
          running: _running,
          backgroundEnabled: config.backgroundEnabled,
          backgroundSupported: Platform.isAndroid,
        ),
      );
    }
    return true;
  }

  /// What the caver is told right after switching detection on. Unless
  /// background mode runs, a locked screen stops detection, and a phone in
  /// a pocket locks within a minute, so that is said at the moment the
  /// caver relies on it.
  @visibleForTesting
  static BeaconEnabledNotice enabledNoticeFor({
    required bool running,
    required bool backgroundEnabled,
    required bool backgroundSupported,
  }) {
    if (!running) return BeaconEnabledNotice.notRunning;
    if (backgroundEnabled && backgroundSupported) {
      return BeaconEnabledNotice.none;
    }
    return backgroundSupported
        ? BeaconEnabledNotice.stopsWhenLockedUnlessBackground
        : BeaconEnabledNotice.stopsWhenLocked;
  }

  /// App lifecycle hook. With background detection enabled the scan
  /// survives app pause inside a foreground service (duty-cycled);
  /// otherwise scanning is foreground-only.
  ///
  /// Detached stops detection and its service: the app holds no engine
  /// beyond its activity and gives the service no Dart of its own, so once
  /// the engine goes nothing would scan behind the service's notification
  /// and wake lock. On Android the engine is usually destroyed before this
  /// reaches the plugin, so the activity also stops the service itself.
  void onLifecycle(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_request(_Target.foreground));
      case AppLifecycleState.paused:
        unawaited(_request(_Target.background));
      case AppLifecycleState.detached:
        unawaited(_request(_Target.stopped));
      case AppLifecycleState.inactive || AppLifecycleState.hidden:
        break;
    }
  }

  // ---------------------------------------------------------------------------
  // Background mode (Android foreground service + duty-cycled scanning)
  // ---------------------------------------------------------------------------

  /// Starts the background-scanning service while the app is on screen.
  ///
  /// BLE scan results need location access, because BLUETOOTH_SCAN is
  /// declared without neverForLocation. In the background Android extends a
  /// while-in-use location grant only to a foreground service typed
  /// location that was started from the foreground, and Android 14 refuses
  /// to start a location-typed service from the background at all. So the
  /// service starts with detection, not when the app leaves the screen.
  Future<void> _startServiceWhileVisible() async {
    if (!_platform.isAndroid || _serviceHasLocation) return;
    final lifecycle = _platform.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
    // A service started from the background lacks the location type;
    // replace it now that the app is visible.
    try {
      await _stopForegroundService();
      await _startForegroundService(withLocation: true);
    } catch (e, st) {
      // Foreground detection does not need the service; leaving the screen
      // tries again.
      _log.warning('Foreground service start failed', e, st);
    }
  }

  Future<bool> _startForegroundService({required bool withLocation}) async {
    if (await _serviceRunningOnPlatform()) {
      // Left running by an earlier run of the app, and the platform
      // refuses a second one: adopt it. Its type cannot be read back, so
      // it counts as lacking location, and on screen it is replaced.
      _serviceRunning = true;
      _serviceHasLocation = false;
      return true;
    }
    _serviceRunning = await _platform.startForegroundService(
      withLocation: withLocation,
    );
    _serviceHasLocation = _serviceRunning && withLocation;
    return _serviceRunning;
  }

  /// Asks the platform rather than trusting [_serviceRunning], which only
  /// knows what this run of the app started.
  Future<bool> _serviceRunningOnPlatform() async {
    if (!_platform.isAndroid) return false;
    try {
      return await _platform.isServiceRunning();
    } catch (e, st) {
      _log.warning('Foreground service state unavailable', e, st);
      return false;
    }
  }

  Future<void> _stopForegroundService() async {
    if (!_serviceRunning && !await _serviceRunningOnPlatform()) return;
    _serviceRunning = false;
    _serviceHasLocation = false;
    try {
      await _platform.stopForegroundService();
    } catch (e, st) {
      _log.warning('Foreground service stop failed', e, st);
    }
  }

  Future<void> _enterBackgroundMode() async {
    if (_inBackground || !_platform.isAndroid || !_running) return;
    try {
      final config = _engine.config;
      // Normally running since detection started. If it is not (detection
      // started while the app was off screen), it can only be started
      // without the location type now, and Android may give its scans no
      // results.
      if (!_serviceRunning &&
          !await _startForegroundService(withLocation: false)) {
        _log.warning('Stopping detection with the app');
        await _stop();
        return;
      }
      // Duty cycle: one ~5 s burst per configured interval. A burst
      // delivers a single aggregated ranging callback, so debounce is
      // dropped to 1 in background (2 bursts could be a minute apart).
      final between =
          (config.backgroundScanIntervalSec * 1000 - _backgroundScanBurstMs)
              .clamp(0, 3600000);
      await _platform.setScanPeriods(
        scanMs: _backgroundScanBurstMs,
        betweenMs: between,
      );
      _engine.config = config.copyWith(debounceCount: 1);
      _inBackground = true;
      await _syncRuuviScan();
      _log.info(
        'Background detection: burst ${_backgroundScanBurstMs}ms '
        'every ${config.backgroundScanIntervalSec}s',
      );
    } catch (e, st) {
      _log.warning('Failed to enter background detection mode', e, st);
      await _stop();
    }
  }

  Future<void> _exitBackgroundMode() async {
    _inBackground = false;
    await _syncRuuviScan();
    if (!_platform.isAndroid) return;
    // The service keeps running, ready for the next time the app leaves
    // the screen: started then, it could not be typed location.
    try {
      await _platform.setScanPeriods(
        scanMs: _foregroundScanPeriodMs,
        betweenMs: 0,
      );
    } catch (e, st) {
      _log.warning('Restoring scan periods failed', e, st);
    }
    // Restore the persisted debounce settings. On failure keep the engine's
    // current config, but surface the failure so a broken debounce config
    // isn't silently ignored.
    try {
      final config = await _loadConfig();
      _engine.config = config;
    } catch (e, st) {
      _log.warning(
        'Loading beacon detection config failed; '
        'keeping current config',
        e,
        st,
      );
    }
    if (!_running) {
      await _start();
    } else if (_engine.config.backgroundEnabled) {
      await _startServiceWhileVisible();
    }
  }

  /// Re-arms iBeacon ranging when Bluetooth turns (back) on. A ranging
  /// subscription opened while the adapter is off/still initializing —
  /// e.g. detection auto-starting at app launch — can otherwise stay
  /// silent until the next full restart.
  void _watchBluetoothState() {
    _btStateSub = _platform.bluetoothStateChanged().listen(
      (state) {
        if (state != BluetoothState.stateOn || !_running) return;
        unawaited(
          _transitions
              .add(() => _resubscribeRanging(restartNative: true))
              .catchError((Object e, StackTrace st) {
                _log.warning('Ranging restart on Bluetooth-on failed', e, st);
              }),
        );
      },
      onError: (Object e, StackTrace st) =>
          _log.warning('Bluetooth state watch error', e, st),
    );
  }

  Future<void> _resubscribeRanging({bool restartNative = false}) async {
    final uuids = {
      ...await _platform.loadRegionUuids(),
      ..._registeredProximityUuids,
    }.toList();
    await _rangingSub?.cancel();
    _rangingSub = null;
    if (!_running) return;
    _listenRanging(uuids);
    // Another screen may hold the shared ranging open, so re-listening
    // alone would not restart it.
    if (restartNative) await _ranging.restart();
  }

  /// Through the shared ranging, never the plugin directly: a second
  /// direct listener (the picker, Beacon Lab) would take the plugin's one
  /// ranging channel over and end detection's ranging when it closed.
  void _listenRanging(List<String> uuids) {
    _rangingSub = _ranging
        .ranging(uuids)
        .listen(
          _onRangingResult,
          onError: (Object e, StackTrace st) =>
              _log.warning('Detection ranging error', e, st),
        );
  }

  /// Keeps the engine's registered-identity cache in sync with the table
  /// (assign/unassign/import all refresh it automatically).
  ///
  /// Bound to the [appDatabase] instance current at subscribe time — the
  /// watch does not survive `replaceAppDatabase()`. The constructor's
  /// [onAppDatabaseReplaced] listener restarts running detection on a swap,
  /// so the watch re-subscribes even if a flow ever skips the app restart.
  void _watchRegistrations() {
    final db = appDatabase;
    _registrationsSub =
        (db.select(
          db.cavePlaceBeacons,
        )..where((b) => b.deletedAt.isNull())).watch().listen(
          (rows) {
            _registeredIdentities = {
              for (final r in rows) ?BeaconRepository.identityOf(r),
            };
            _engine.updateRegistrations(_registeredIdentities);
            _ruuviNeeded = rows.any((r) => r.beaconType == BeaconTypes.ruuvi);
            unawaited(_syncRuuviScan());
            final proximityUuids = {
              for (final r in rows)
                if (r.beaconType == BeaconTypes.iBeacon &&
                    r.proximityUuid != null)
                  r.proximityUuid!.toUpperCase(),
            };
            final needsRegionRefresh =
                Platform.isIOS &&
                !_registeredProximityUuids.containsAll(proximityUuids);
            _registeredProximityUuids = proximityUuids;
            if (needsRegionRefresh) {
              unawaited(
                _transitions.add(_resubscribeRanging).catchError((
                  Object e,
                  StackTrace st,
                ) {
                  _log.warning('Ranging region refresh failed', e, st);
                }),
              );
            }
          },
          onError: (Object e, StackTrace st) {
            _log.warning('Registration watch error', e, st);
          },
        );
  }

  /// Matches the Ruuvi scan to the registrations and the app's state: the
  /// shared scan only runs while a registered Ruuvi tag exists, throughout
  /// on screen and in bursts off screen, beside AltBeacon's duty cycle.
  Future<void> _syncRuuviScan() {
    if (!_running || !_ruuviNeeded) return _ruuviScan.off();
    final config = _engine.config;
    if (!_inBackground) return _ruuviScan.continuous();
    return _ruuviScan.bursts(
      every: Duration(seconds: config.backgroundScanIntervalSec),
      burst: const Duration(milliseconds: _backgroundScanBurstMs),
    );
  }

  void _onRuuviSighting(RuuviSighting s) {
    if (!_running) return;
    if (_engine.observe(s.identity, s.rssi, DateTime.now())) {
      // Queued, not awaited: the scan callback returns at once.
      unawaited(_triggers.add(() => _handleRuuviTrigger(s)));
    } else if (_registeredIdentities.contains(s.identity)) {
      // No trigger, but the tag broadcasts telemetry anyway — harvest it.
      unawaited(_harvestRuuviHealth(s));
    }
  }

  /// Passive telemetry from advertisements of registered tags, throttled
  /// per tag; stamps every registration of the physical tag (any cave).
  Future<void> _harvestRuuviHealth(RuuviSighting s) async {
    try {
      final now = DateTime.now();
      final last = _lastRuuviHealth[s.identity];
      if (last != null && now.difference(last) < _ruuviHealthInterval) return;
      _lastRuuviHealth[s.identity] = now;
      final mac = s.advertisement.macAddress;
      if (mac == null) return;
      for (final m in await beaconRepository.findByMac(mac)) {
        await _stampRuuviHealth(m.beacon.uuid, s.advertisement);
      }
    } catch (e, st) {
      _log.warning('Ruuvi health harvest failed', e, st);
    }
  }

  Future<void> _stampRuuviHealth(Uuid beaconUuid, RuuviAdvertisement adv) =>
      beaconRepository.updateHealth(
        beaconUuid,
        batteryMv: adv.batteryMv,
        temperatureC: adv.temperatureC,
        humidityPct: adv.humidityPct,
        pressureHpa: adv.pressureHpa,
        movementCounter: adv.movementCounter,
      );

  void _onRangingResult(RangingResult result) {
    if (!_running) return;
    final now = DateTime.now();
    for (final b in result.beacons) {
      final identity = '${b.proximityUUID.toUpperCase()}/${b.major}/${b.minor}';
      if (_engine.observe(identity, b.rssi, now)) {
        // Queued, not awaited: the ranging callback returns at once.
        unawaited(_triggers.add(() => _handleTrigger(b)));
      }
    }
  }

  Future<void> _handleTrigger(Beacon b) async {
    try {
      final matches = await beaconRepository.findByIdentity(
        b.proximityUUID,
        b.major,
        b.minor,
      );
      if (matches.isEmpty) return;
      final selected = await _selectMatch(matches);
      unawaited(beaconRepository.updateHealth(selected.beacon.uuid));
      await _completeTrigger(
        selected,
        '${b.proximityUUID}/${b.major}/${b.minor}, ${b.rssi} dBm',
      );
    } catch (e, st) {
      _log.warning('Beacon trigger handling failed', e, st);
    }
  }

  Future<void> _handleRuuviTrigger(RuuviSighting s) async {
    try {
      final mac = s.advertisement.macAddress;
      if (mac == null) return;
      final matches = await beaconRepository.findByMac(mac);
      if (matches.isEmpty) return;
      final selected = await _selectMatch(matches);
      _lastRuuviHealth[s.identity] = DateTime.now();
      unawaited(_stampRuuviHealth(selected.beacon.uuid, s.advertisement));
      await _completeTrigger(selected, '${s.identity}, ${s.rssi} dBm');
    } catch (e, st) {
      _log.warning('Ruuvi trigger handling failed', e, st);
    }
  }

  /// The shared post-identification tail, identical for both frame
  /// sources: trip point, then notification / toast / navigation.
  Future<void> _completeTrigger(
    BeaconWithPlace selected,
    String logDetail,
  ) async {
    final place = selected.cavePlace;
    _log.info('Beacon trigger → place "${place.title}" ($logDetail)');

    // Trip point — same semantics as a QR scan of this place.
    // Null when the place is not in the trip's cave, so no point was due.
    final activeTripCaveId = await caveTripService.getActiveTripCaveId();
    final tripOutcome = activeTripCaveId == place.caveUuid
        ? await caveTripService.recordPoint(place.uuid, placeTitle: place.title)
        : null;

    // Detection stopped while the trigger was being identified: the app
    // left the screen without background mode, so an in-app sound, a
    // message or an opened page would all land off screen. The point
    // stays, since the caver was at the tag.
    if (!_running) return;

    final soundEnabled = _engine.config.soundEnabled;
    if (_inBackground) {
      // App not on screen: loud notification instead of a toast.
      await _alerts.showDetection(
        placeTitle: place.title,
        tripOutcome: tripOutcome,
        caveUuid: place.caveUuid,
        placeUuid: place.uuid,
        playSound: soundEnabled,
      );
    } else {
      if (soundEnabled) unawaited(BeaconAlertSound.instance.play());
      _host?.placeDetected(place, tripOutcome);
      if (_engine.config.autoOpenPlace) {
        await _host?.openPlace(place);
      }
    }
  }

  /// Quiet cross-cave ambiguity resolution (no dialogs while walking):
  /// active-trip cave wins, then the last-open cave, then the first match.
  Future<BeaconWithPlace> _selectMatch(List<BeaconWithPlace> matches) async {
    if (matches.length == 1) return matches.first;
    final activeTripCaveId = await caveTripService.getActiveTripCaveId();
    if (activeTripCaveId != null) {
      for (final m in matches) {
        if (m.cavePlace.caveUuid == activeTripCaveId) return m;
      }
    }
    final lastCaveRaw =
        await configurationRepository.readString(lastOpenCaveKey) ?? '';
    if (lastCaveRaw.isNotEmpty) {
      try {
        final lastCave = Uuid.parse(lastCaveRaw);
        for (final m in matches) {
          if (m.cavePlace.caveUuid == lastCave) return m;
        }
      } catch (_) {
        // unparsable stored value — fall through to first match
      }
    }
    return matches.first;
  }
}

enum _Target {
  stopped,

  /// Running with the app on screen.
  foreground,

  /// Off screen: running in background mode where it is enabled and
  /// supported, stopped otherwise.
  background,
}
