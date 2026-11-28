import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:speleoloc/services/location/location_service.dart';

/// A device location under full test control: the readiness answer, the
/// fixes the stream carries, and how often each call was made.
class FakeLocationService implements LocationService {
  LocationReadiness readiness = LocationReadiness.ready;

  /// Each stream request gets its own controller, so a test can tell a
  /// session that asked again from one that kept listening to the old one.
  final List<StreamController<Position>> streams = [];
  int openLocationSettingsCalls = 0;
  int openAppSettingsCalls = 0;

  /// Runs inside [openLocationSettings], standing for what the user does on
  /// the settings screen before coming back.
  void Function()? onOpenLocationSettings;

  int get streamRequests => streams.length;

  StreamController<Position> get latest => streams.last;

  /// Whether any stream handed out still has a listener.
  bool get anyListener => streams.any((c) => c.hasListener);

  @override
  Future<LocationReadiness> ensureReady() async => readiness;

  @override
  Future<Position?> currentPosition({
    LocationAccuracy accuracy = LocationAccuracy.best,
  }) async => null;

  @override
  Stream<Position> positionStream({
    LocationAccuracy accuracy = LocationAccuracy.bestForNavigation,
    int distanceFilterMeters = 0,
  }) {
    final controller = StreamController<Position>.broadcast();
    streams.add(controller);
    return controller.stream;
  }

  @override
  Future<void> openLocationSettings() async {
    openLocationSettingsCalls++;
    onOpenLocationSettings?.call();
  }

  @override
  Future<void> openAppSettings() async => openAppSettingsCalls++;

  Future<void> close() async {
    for (final c in streams) {
      await c.close();
    }
  }
}

/// A fix at the given spot. With [altitudeKnown] false it carries what
/// geolocator reports for a fix without altitude: 0.0 m with 0.0 accuracy.
Position fakeFix({
  required double lat,
  required double lng,
  double accuracy = 8,
  double altitude = 100,
  double altitudeAccuracy = 1,
  bool altitudeKnown = true,
}) => Position(
  latitude: lat,
  longitude: lng,
  timestamp: DateTime.fromMillisecondsSinceEpoch(0),
  accuracy: accuracy,
  altitude: altitudeKnown ? altitude : 0,
  altitudeAccuracy: altitudeKnown ? altitudeAccuracy : 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);
