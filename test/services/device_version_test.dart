import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/device_version.dart';

void main() {
  test('the iOS release is the first number the system says', () {
    expect(DeviceVersion.majorOf('Version 17.2 (Build 21C62)'), 17);
    expect(DeviceVersion.majorOf('Version 9.3.5 (Build 13G36)'), 9);
    expect(DeviceVersion.majorOf(''), isNull);
  });

  test('a system that is neither is never new enough', () async {
    expect(
      await const DeviceVersion().isAtLeast(androidApi: 1, ios: 1),
      isFalse,
    );
  });
}
