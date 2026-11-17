import 'package:permission_handler/permission_handler.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness.dart';

/// The camera permission, as the start-trip card checks and asks for it.
abstract interface class CameraPermissionGate {
  Future<CameraReadiness> status();
  Future<CameraReadiness> request();
  Future<void> openSystemSettings();
}

class PermissionHandlerCameraGate implements CameraPermissionGate {
  const PermissionHandlerCameraGate();

  @override
  Future<CameraReadiness> status() async =>
      _readiness(await Permission.camera.status);

  @override
  Future<CameraReadiness> request() async =>
      _readiness(await Permission.camera.request());

  @override
  Future<void> openSystemSettings() async {
    await openAppSettings();
  }

  static CameraReadiness _readiness(PermissionStatus status) {
    if (status.isGranted || status.isLimited) return CameraReadiness.granted;
    if (status.isPermanentlyDenied || status.isRestricted) {
      return CameraReadiness.blocked;
    }
    return CameraReadiness.askable;
  }
}
