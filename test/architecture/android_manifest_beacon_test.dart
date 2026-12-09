import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

/// AltBeacon schedules its Android 8+ scan jobs as persisted, and
/// JobScheduler refuses those from an app without RECEIVE_BOOT_COMPLETED:
/// ranging then fails on the platform side and no iBeacon is ever seen,
/// while every host test of the detection service still passes.
void main() {
  test('the app manifest keeps RECEIVE_BOOT_COMPLETED for beacon ranging', () {
    final manifest = XmlDocument.parse(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );
    final declarations = manifest.rootElement
        .findElements('uses-permission')
        .where(
          (e) =>
              e.getAttribute('android:name') ==
              'android.permission.RECEIVE_BOOT_COMPLETED',
        )
        .toList();
    expect(declarations, hasLength(1));
    expect(declarations.single.getAttribute('tools:node'), isNull);
  });
}
