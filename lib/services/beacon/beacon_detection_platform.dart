import 'dart:io';

import 'package:dchs_flutter_beacon/dchs_flutter_beacon.dart';
import 'package:flutter/scheduler.dart'
    show AppLifecycleState, SchedulerBinding;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speleoloc/services/beacon/beacon_scan_helper.dart';
import 'package:speleoloc/utils/app_logger.dart';
import 'package:speleoloc/utils/build_config.dart';
import 'package:speleoloc/utils/localization.dart';

/// The platform calls [BeaconDetectionService] makes while starting,
/// stopping and moving between foreground and background detection.
abstract interface class BeaconDetectionPlatform {
  /// Background detection (the foreground service and duty-cycled scans)
  /// exists only on Android.
  bool get isAndroid;

  AppLifecycleState? get lifecycleState;

  /// Whether scanning may run without asking the user for anything.
  Future<bool> permissionsAlreadyGranted();

  Future<bool> locationServiceEnabled();

  Future<void> initializeScanning();

  Future<List<String>> loadRegionUuids();

  Stream<BluetoothState> bluetoothStateChanged();

  Future<void> setScanPeriods({required int scanMs, required int betweenMs});

  /// Whether the background-scanning foreground service runs, whoever
  /// started it. It can outlive the Dart side that started it (an app
  /// backed out of on Android 7–11 leaves it running), so a later run of
  /// the app finds it running without having started it.
  Future<bool> isServiceRunning();

  /// Starts the background-scanning foreground service; false when the
  /// platform refused it, which it does while one already runs. A build may
  /// leave the location type out whatever [withLocation] says.
  Future<bool> startForegroundService({required bool withLocation});

  Future<void> stopForegroundService();
}

class PluginBeaconDetectionPlatform implements BeaconDetectionPlatform {
  PluginBeaconDetectionPlatform();

  final _log = AppLogger.of('BeaconDetectionService');
  bool _fgsInitialized = false;

  @override
  bool get isAndroid => Platform.isAndroid;

  @override
  AppLifecycleState? get lifecycleState =>
      SchedulerBinding.instance.lifecycleState;

  @override
  Future<bool> permissionsAlreadyGranted() async {
    if (!Platform.isAndroid) return true;
    return await Permission.bluetoothScan.isGranted &&
        await Permission.locationWhenInUse.isGranted;
  }

  @override
  Future<bool> locationServiceEnabled() =>
      BeaconScanHelper.isLocationServiceEnabled();

  @override
  Future<void> initializeScanning() =>
      BeaconScanHelper.initializeScanning(checkPermissions: false);

  @override
  Future<List<String>> loadRegionUuids() => BeaconScanHelper.loadRegionUuids();

  @override
  Stream<BluetoothState> bluetoothStateChanged() =>
      flutterBeacon.bluetoothStateChanged();

  @override
  Future<void> setScanPeriods({
    required int scanMs,
    required int betweenMs,
  }) async {
    await flutterBeacon.setScanPeriod(scanMs);
    await flutterBeacon.setBetweenScanPeriod(betweenMs);
  }

  @override
  Future<bool> isServiceRunning() => FlutterForegroundTask.isRunningService;

  @override
  Future<bool> startForegroundService({required bool withLocation}) async {
    _initForegroundTask();
    final result = await FlutterForegroundTask.startService(
      serviceId: 7001,
      serviceTypes: [
        ForegroundServiceTypes.connectedDevice,
        if (withLocation && BuildConfig.beaconServiceUsesLocation)
          ForegroundServiceTypes.location,
      ],
      notificationTitle: LocServ.inst.t('beacon_background_notif_title'),
      notificationText: LocServ.inst.t('beacon_background_notif_text'),
    );
    final started = result is ServiceRequestSuccess;
    if (!started) _log.warning('Foreground service refused: $result');
    return started;
  }

  @override
  Future<void> stopForegroundService() async {
    await FlutterForegroundTask.stopService();
  }

  void _initForegroundTask() {
    if (_fgsInitialized) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'beacon_background_service',
        channelName: 'Beacon background scanning',
        channelDescription:
            'Keeps beacon detection running while SpeleoLoc is not on screen',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
      ),
      // Stopping with the task is set on the service in the manifest (which
      // also keeps the plugin from restarting it), not with the stopWithTask
      // option here: the plugin turns that option into stopping the service
      // whenever the app leaves the screen, which is when background
      // detection needs it.
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
      ),
    );
    _fgsInitialized = true;
  }
}
