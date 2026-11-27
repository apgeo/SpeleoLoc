import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/services/beacon/beacon_detection_service.dart';
import 'package:speleoloc/services/sync/last_sync_time.dart';
import 'package:speleoloc/services/trip_readiness/camera_permission_gate.dart';
import 'package:speleoloc/services/trip_readiness/detection_status.dart';
import 'package:speleoloc/services/trip_readiness/trip_readiness_service.dart';

final lastSyncTimeProvider = Provider<LastSyncTime>(
  (ref) => LastSyncTime(
    ref.watch(configurationRepositoryProvider),
    ref.watch(silexgisLocalStateProvider),
  ),
);

/// What the start-trip card reads before a trip starts.
final tripReadinessServiceProvider = Provider<TripReadinessService>(
  (ref) => TripReadinessService(
    currentUser: ref.watch(currentUserServiceProvider),
    users: ref.watch(userRepositoryProvider),
    templates: ref.watch(tripReportTemplateRepositoryProvider),
    ftpProfiles: ref.watch(ftpProfileRepositoryProvider),
    lastSync: ref.watch(lastSyncTimeProvider),
    camera: const PermissionHandlerCameraGate(),
    detection: BeaconDetectionStatus(BeaconDetectionService.instance),
  ),
);
