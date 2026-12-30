import 'dart:io';

import 'package:flutter/services.dart';

/// Which release of its system the phone runs.
class DeviceVersion {
  const DeviceVersion();

  static const MethodChannel channel = MethodChannel('speleoloc/device');

  /// Whether the phone has at least this Android API level or iOS release.
  /// False where neither runs, and when the system does not say.
  Future<bool> isAtLeast({required int androidApi, required int ios}) async {
    if (Platform.isAndroid) {
      final api = await channel.invokeMethod<int>('sdkInt');
      return api != null && api >= androidApi;
    }
    if (Platform.isIOS) {
      final major = majorOf(Platform.operatingSystemVersion);
      return major != null && major >= ios;
    }
    return false;
  }

  /// The first number in what iOS says of itself: `Version 17.2 (Build …)`.
  static int? majorOf(String version) =>
      int.tryParse(RegExp(r'\d+').firstMatch(version)?.group(0) ?? '');
}
