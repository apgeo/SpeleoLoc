import 'package:speleoloc/services/current_user_service.dart';
import 'package:speleoloc/services/repository_interfaces.dart';
import 'package:speleoloc/services/sync/ftp/ftp_profile_repository.dart';
import 'package:speleoloc/services/sync/last_sync_time.dart';
import 'package:speleoloc/services/trip_readiness/camera_permission_gate.dart';
import 'package:speleoloc/services/trip_readiness/detection_status.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';
import 'package:speleoloc/services/user_repository.dart';

/// Gathers what the start-trip card shows, and runs the fixes that need no
/// screen of their own. It only informs: nothing here stops a trip from
/// starting.
class TripReadinessService {
  TripReadinessService({
    required CurrentUserService currentUser,
    required IUserRepository users,
    required ITripReportTemplateRepository templates,
    required FtpProfileRepository ftpProfiles,
    required LastSyncTime lastSync,
    required CameraPermissionGate camera,
    required DetectionStatus detection,
  }) : _currentUser = currentUser,
       _users = users,
       _templates = templates,
       _ftpProfiles = ftpProfiles,
       _lastSync = lastSync,
       _camera = camera,
       _detection = detection;

  final CurrentUserService _currentUser;
  final IUserRepository _users;
  final ITripReportTemplateRepository _templates;
  final FtpProfileRepository _ftpProfiles;
  final LastSyncTime _lastSync;
  final CameraPermissionGate _camera;
  final DetectionStatus _detection;

  Future<TripReadiness> read() async => TripReadiness(
    username: await _username(),
    camera: await _camera.status(),
    detection: _detection.readiness,
    hasReportTemplate: (await _templates.getTripReportTemplates()).isNotEmpty,
    lastSync: await _lastSync.latest(),
    ftpConfigured: await _ftpProfiles.getDefaultProfile() != null,
  );

  /// Null for the automatic placeholder user too: it stands for nobody, so a
  /// trip recorded under it is as good as unattributed.
  Future<String?> _username() async {
    final id = _currentUser.currentUserUuid.value;
    final user = id == null ? null : await _users.findByUuid(id);
    if (user == null || user.deletedAt != null) return null;
    if (user.username == CurrentUserService.systemUsername) return null;
    return user.username;
  }

  /// Asks for the camera; when the system already would no longer ask,
  /// opens the app's system settings, where it can still be granted.
  ///
  /// A "no" given to the prompt just now also leaves the permission
  /// blocked, but sending the caver straight on to the settings would
  /// overrule the answer they just gave; the card shows the new state and
  /// a second tap leads there.
  Future<void> allowCamera() async {
    if (await _camera.status() == CameraReadiness.blocked) {
      await _camera.openSystemSettings();
      return;
    }
    await _camera.request();
  }

  Future<void> turnOnDetection() => _detection.turnOn();
}
