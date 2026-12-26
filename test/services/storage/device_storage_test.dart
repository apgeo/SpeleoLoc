import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/services/cave_geometry/earlier_cave_geometry.dart';
import 'package:speleoloc/services/storage/device_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory support;
  late List<MethodCall> calls;
  Object? answer;

  setUp(() {
    support = Directory.systemTemp.createTempSync('support_');
    calls = [];
    answer = null;
    messenger.setMockMethodCallHandler(PlatformDeviceStorage.channel, (
      call,
    ) async {
      calls.add(call);
      return answer;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(PlatformDeviceStorage.channel, null);
    support.deleteSync(recursive: true);
  });

  PlatformDeviceStorage storage(TargetPlatform platform) =>
      PlatformDeviceStorage(
        platform: platform,
        supportDir: () async => support,
      );

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('asks ${platform.name}', () async {
      answer = '/somewhere/no_backup';
      final folder = await storage(platform).noBackupDirectory();
      expect(folder.path, '/somewhere/no_backup');
      answer = 5000000000;
      expect(await storage(platform).freeBytes(), 5000000000);
      answer = null;
      await storage(platform).keepScreenOn(true);
      expect(
        [for (final c in calls) (c.method, c.arguments)],
        [
          ('noBackupDirectory', null),
          ('freeBytes', null),
          ('keepScreenOn', true),
        ],
      );
    });

    test('no other folder stands in for that of ${platform.name}', () async {
      await expectLater(
        storage(platform).noBackupDirectory(),
        throwsA(isA<FileSystemException>()),
      );
    });
  }

  test('a desktop build does without', () async {
    final linux = storage(TargetPlatform.linux);
    final folder = await linux.noBackupDirectory();
    expect(folder.existsSync(), isTrue);
    expect(p.isWithin(support.path, folder.path), isTrue);
    expect(await linux.freeBytes(), isNull);
    await linux.keepScreenOn(true);
    expect(calls, isEmpty);
  });

  test('the earlier cave geometry folder goes, and only that', () async {
    final earlier = Directory(p.join(support.path, 'cave_geometry'))
      ..createSync();
    File(p.join(earlier.path, 'x.line')).createSync();
    final other = Directory(p.join(support.path, 'no_backup', 'cave_geometry'))
      ..createSync(recursive: true);
    await removeEarlierCaveGeometry(() async => support);
    expect(earlier.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
    await removeEarlierCaveGeometry(() async => support);
  });
}
