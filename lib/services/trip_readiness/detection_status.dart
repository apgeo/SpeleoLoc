import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
import 'package:speleoloc/utils/build_config.dart';

/// Beacon detection, as the start-trip card reports it and switches it on.
abstract interface class DetectionStatus {
  DetectionReadiness get readiness;

  /// Switches detection on through the same flow as its settings switch,
  /// permission prompts and on-screen feedback included.
  Future<void> turnOn();
}

class BeaconDetectionStatus implements DetectionStatus {
  BeaconDetectionStatus(
    this._service, {
    this.available = BuildConfig.beaconsEnabled,
  });

  final BeaconDetectionService _service;
  final bool available;

  @override
  DetectionReadiness get readiness {
    if (!available) return DetectionReadiness.unavailable;
    if (_service.isRunning) return DetectionReadiness.running;
    return _service.enabledListenable.value
        ? DetectionReadiness.notRunning
        : DetectionReadiness.off;
  }

  @override
  Future<void> turnOn() async {
    await _service.setEnabled(true);
  }
}
