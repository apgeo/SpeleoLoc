import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:speleoloc/services/storage/device_storage.dart';

/// The folder left out of backups, the room in it, and the screen switch.
final deviceStorageProvider = Provider<DeviceStorage>(
  (ref) => PlatformDeviceStorage(
    platform: defaultTargetPlatform,
    supportDir: getApplicationSupportDirectory,
  ),
);
