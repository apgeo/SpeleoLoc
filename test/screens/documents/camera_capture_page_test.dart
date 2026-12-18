import 'dart:io';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/editors/camera_capture_page.dart';
import 'package:speleoloc/services/service_locator.dart';
import 'package:speleoloc/utils/image_compression_settings.dart';

import '../../support/pump_app.dart';

/// Saving a photo straight from the camera page stores a copy; the picture
/// the camera or the gallery handed over stays as it was, also when image
/// compression is on. The picture is invented in the test.
void main() {
  const pickerChannel = MethodChannel('plugins.flutter.io/image_picker');
  late Directory docs;
  late Directory tmp;
  late AppDatabase db;
  late ProviderContainer container;
  late File picked;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_camera_docs_');
    tmp = await Directory.systemTemp.createTemp('speleoloc_camera_tmp_');
    mockPathProvider(documents: docs, temporary: tmp);
    picked = File('${tmp.path}/picked.png');
    await picked.writeAsBytes(
      img.encodePng(img.Image(width: 400, height: 300)),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          pickerChannel,
          (call) async => call.method == 'pickImage' ? picked.path : null,
        );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pickerChannel, null);
    container.dispose();
    await db.close();
    await docs.delete(recursive: true);
    await tmp.delete(recursive: true);
  });

  testWidgets('a compressed save leaves the picked picture untouched', (
    tester,
  ) async {
    await tester.runAsync(
      () => const ImageCompressionSettings(
        enabled: true,
        profile: ImageCompressionProfile.manual,
        maxResolution: 200,
        quality: 70,
      ).save(),
    );
    final before = (await tester.runAsync(picked.readAsBytes))!;

    await pumpScreen(tester, container, const CameraCapturePage());
    await settleWithRealTime(tester);
    await tester.tap(find.byIcon(Icons.save).first);
    List<DocumentationFile> rows = const [];
    for (var i = 0; i < 100 && rows.isEmpty; i++) {
      await settleWithRealTime(tester, rounds: 1);
      rows =
          await tester.runAsync(() => db.select(db.documentationFiles).get()) ??
          const [];
    }

    expect(rows, hasLength(1));
    expect(await tester.runAsync(picked.readAsBytes), before);
    // The stored copy is the compressed one, named for what it holds.
    final row = rows.single;
    expect(row.fileName, endsWith('.jpg'));
    final stored = (await tester.runAsync(
      () => File('${docs.path}/${row.fileName}').readAsBytes(),
    ))!;
    expect(img.decodeJpg(stored)?.width, 200);
    final files = (await tester.runAsync(
      () => Directory('${docs.path}/documentation_files').list().toList(),
    ))!;
    expect(files, hasLength(1), reason: 'one stored copy, nothing orphaned');
  });
}
