import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:speleoloc/data/source/database/app_database.dart' show Uuid;
import 'package:speleoloc/services/beacon/beacon_photo_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory docs;
  final tag = Uuid.v7();

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_beacon_photo_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => docs.path,
        );
  });

  tearDown(() async {
    if (await docs.exists()) await docs.delete(recursive: true);
  });

  File picked(String name, String content) =>
      File(p.join(docs.path, name))..writeAsStringSync(content);

  test('a new photo replaces the previous one', () async {
    await BeaconPhotoStore.save(tag, picked('a.jpg', 'invented first'));
    final saved = await BeaconPhotoStore.save(
      tag,
      picked('b.jpg', 'invented second'),
    );
    expect(await saved.readAsString(), 'invented second');
    expect(
      Directory(p.join(docs.path, 'beacon_photos')).listSync(),
      hasLength(1),
    );
  });

  test('a copy that fails keeps the previous photo', () async {
    final first = await BeaconPhotoStore.save(
      tag,
      picked('a.jpg', 'invented first'),
    );
    // A source that cannot be read, standing in for a copy that fails.
    final unreadable = Directory(p.join(docs.path, 'unreadable.jpg'))
      ..createSync();
    await expectLater(
      BeaconPhotoStore.save(tag, File(unreadable.path)),
      throwsA(isA<FileSystemException>()),
    );
    expect(await first.readAsString(), 'invented first');
    expect((await BeaconPhotoStore.find(tag))?.path, first.path);
  });
}
