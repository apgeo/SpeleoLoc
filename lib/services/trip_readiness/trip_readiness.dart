import 'package:speleoloc/services/sync/last_sync_time.dart';

/// Whether the camera may be used for scanning.
enum CameraReadiness {
  granted,

  /// Not granted yet; asking shows the system prompt.
  askable,

  /// Refused for good; only the system settings can grant it now.
  blocked,
}

/// Whether beacon detection will notice tags during the trip.
enum DetectionReadiness {
  /// This build has no beacons.
  unavailable,
  off,

  /// Switched on, but not scanning: a permission was taken back, or
  /// Bluetooth could not start.
  notRunning,
  running,
}

/// What the start-trip card shows before a trip starts: the things that, when
/// missing, are otherwise found out underground or back at the hut.
class TripReadiness {
  const TripReadiness({
    required this.username,
    required this.camera,
    required this.detection,
    required this.hasReportTemplate,
    required this.lastSync,
    required this.ftpConfigured,
  });

  /// Who the trip's points will be recorded as; null when nobody has been
  /// chosen and the writes would go to the automatic placeholder user.
  final String? username;
  final CameraReadiness camera;
  final DetectionReadiness detection;
  final bool hasReportTemplate;
  final LastSync? lastSync;

  /// Whether a one-tap FTP sync can run, or its settings have to be filled
  /// in first.
  final bool ftpConfigured;
}
