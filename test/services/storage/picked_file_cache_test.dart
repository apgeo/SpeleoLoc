import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/services/storage/picked_file_cache.dart';

import '../../support/fake_file_picker.dart';

class _CountingPicker extends FakeFilePicker {
  int clearCalls = 0;
  bool fail = false;

  @override
  Future<bool?> clearTemporaryFiles() async {
    clearCalls++;
    if (fail) throw PlatformException(code: 'invented');
    return true;
  }
}

/// The picker keeps a copy of every picked file on Android and iOS until it
/// is told to drop them; elsewhere the call is not implemented at all.
void main() {
  late _CountingPicker picker;

  setUp(() {
    picker = _CountingPicker();
    FilePicker.platform = picker;
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('${platform.name}: drops the copies', () async {
      await clearPickedFileCopies(platform: platform);
      expect(picker.clearCalls, 1);
    });
  }

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    test('${platform.name}: never calls the unimplemented clean-up', () async {
      await clearPickedFileCopies(platform: platform);
      expect(picker.clearCalls, 0);
    });
  }

  test('a failed clean-up is swallowed', () async {
    picker.fail = true;
    await expectLater(
      clearPickedFileCopies(platform: TargetPlatform.android),
      completes,
    );
  });
}
