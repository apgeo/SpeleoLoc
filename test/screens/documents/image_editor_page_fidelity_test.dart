import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:speleoloc/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pro_image_editor/pro_image_editor.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/providers/providers.dart';
import 'package:speleoloc/screens/documents/editors/image_editor_page.dart';
import 'package:speleoloc/services/service_locator.dart';

import '../../support/pump_app.dart';

/// An edit in the image editor keeps what the caver's picture had: its full
/// size, its format, and for a photo its location and capture time. The
/// pictures are invented in the test.
void main() {
  late Directory docs;
  late Directory tmp;
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() async {
    docs = await Directory.systemTemp.createTemp('speleoloc_img_edit_docs_');
    tmp = await Directory.systemTemp.createTemp('speleoloc_img_edit_tmp_');
    mockPathProvider(documents: docs, temporary: tmp);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    initRootContainer(container);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    await docs.delete(recursive: true);
    await tmp.delete(recursive: true);
  });

  /// A gradient, so the encoder has real content to keep.
  img.Image picture(int width, int height) {
    final image = img.Image(width: width, height: height);
    for (final p in image) {
      p
        ..r = p.x * 255 ~/ width
        ..g = p.y * 255 ~/ height
        ..b = 90;
    }
    return image;
  }

  /// A GPS coordinate as EXIF stores it: degrees, minutes, seconds.
  img.IfdValue degrees(int deg, int min) {
    final words = ByteData(24)
      ..setUint32(0, deg)
      ..setUint32(4, 1)
      ..setUint32(8, min)
      ..setUint32(12, 1)
      ..setUint32(16, 0)
      ..setUint32(20, 1);
    return img.IfdValueRational.data(
      img.InputBuffer(words.buffer.asUint8List(), bigEndian: true),
      3,
    );
  }

  /// An invented photo carrying a position, a capture time and the
  /// [orientation] tag a camera writes.
  Uint8List photoWithLocation(int width, int height, {int orientation = 1}) {
    final image = picture(width, height);
    final exif = image.exif;
    exif.imageIfd.orientation = orientation;
    exif.exifIfd[0x9003] = img.IfdValueAscii('2026:11:28 10:15:00');
    exif.gpsIfd[0x0001] = img.IfdValueAscii('N');
    exif.gpsIfd[0x0002] = degrees(45, 30);
    exif.gpsIfd[0x0003] = img.IfdValueAscii('E');
    exif.gpsIfd[0x0004] = degrees(25, 10);
    return img.encodeJpg(image, quality: 90);
  }

  Future<DocumentationFile> storeDocument(
    WidgetTester tester,
    String name,
    Uint8List bytes,
  ) async {
    final doc = DocumentationFile(
      uuid: Uuid.v7(),
      title: 'Invented picture',
      fileName: 'documentation_files/$name',
      fileSize: bytes.length,
      fileType: 'photo',
    );
    await tester.runAsync(() async {
      final file = File('${docs.path}/documentation_files/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
      await db.into(db.documentationFiles).insert(doc);
    });
    return doc;
  }

  /// Opens [page], draws a text onto the picture and presses done, then
  /// waits for the row the save writes.
  Future<DocumentationFile> editAndSave(
    WidgetTester tester,
    Widget page, {
    required bool Function(List<DocumentationFile>) saved,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // The editor's own toolbars overflow in the test font; that is layout
    // of the package, not what this test is about.
    final reportError = FlutterError.onError;
    FlutterError.onError = (details) {
      if (details.exceptionAsString().contains('overflowed')) return;
      reportError?.call(details);
    };
    await pumpScreen(tester, container, page);
    for (
      var i = 0;
      i < 100 && find.byType(ProImageEditor).evaluate().isEmpty;
      i++
    ) {
      await settleWithRealTime(tester, rounds: 1);
    }
    final editor = tester.state<ProImageEditorState>(
      find.byType(ProImageEditor),
    );
    // The editor decodes the picture before it accepts layers.
    await settleWithRealTime(tester, rounds: 20);
    editor.addLayer(TextLayerData(text: 'Sump 2'));
    await settleWithRealTime(tester, rounds: 10);
    editor.doneEditing();
    List<DocumentationFile> rows = const [];
    for (var i = 0; i < 400; i++) {
      await settleWithRealTime(tester, rounds: 1);
      rows =
          await tester.runAsync(() => db.select(db.documentationFiles).get()) ??
          const [];
      if (saved(rows)) break;
    }
    FlutterError.onError = reportError;
    expect(saved(rows), isTrue, reason: 'the edit was never saved');
    return rows.last;
  }

  Future<Uint8List> storedBytes(
    WidgetTester tester,
    DocumentationFile row,
  ) async => (await tester.runAsync(
    () => File('${docs.path}/${row.fileName}').readAsBytes(),
  ))!;

  testWidgets('an edited photo keeps its full size and its location', (
    tester,
  ) async {
    final source = (await tester.runAsync(
      () async => photoWithLocation(4000, 3000),
    ))!;
    final original = await storeDocument(tester, 'doc_1_cave.jpg', source);

    final row = await editAndSave(
      tester,
      ImageEditorPage(existingDoc: original),
      saved: (rows) =>
          rows.length == 1 &&
          rows.single.fileHash != original.fileHash &&
          rows.single.fileName != original.fileName,
    );

    expect(row.fileName, endsWith('.jpg'));
    final bytes = await storedBytes(tester, row);
    final decoded = (await tester.runAsync(() async => img.decodeJpg(bytes)))!;
    expect((decoded.width, decoded.height), (4000, 3000));
    final exif = img.decodeJpgExif(bytes)!;
    expect(exif.gpsIfd[0x0001]?.toString(), 'N');
    expect(exif.gpsIfd[0x0002]?.toInt(), 45);
    expect(exif.gpsIfd[0x0004]?.toInt(1), 10);
    expect(exif.gpsIfd[0x0003]?.toString(), 'E');
    expect(exif.exifIfd[0x9003]?.toString(), '2026:11:28 10:15:00');
    expect(exif.imageIfd.orientation ?? 1, 1);
  });

  testWidgets('a photo stored sideways is saved upright and says so', (
    tester,
  ) async {
    // Orientation 6: the stored pixels are turned a quarter left, and a
    // viewer turns them right. The editor shows and draws them upright.
    final source = (await tester.runAsync(
      () async => photoWithLocation(400, 300, orientation: 6),
    ))!;
    final original = await storeDocument(tester, 'doc_1_side.jpg', source);

    final row = await editAndSave(
      tester,
      ImageEditorPage(existingDoc: original),
      saved: (rows) =>
          rows.length == 1 && rows.single.fileName != original.fileName,
    );

    final bytes = await storedBytes(tester, row);
    final decoded = (await tester.runAsync(() async => img.decodeJpg(bytes)))!;
    expect((decoded.width, decoded.height), (300, 400));
    final exif = img.decodeJpgExif(bytes)!;
    expect(exif.imageIfd.orientation, 1);
    expect(exif.gpsIfd[0x0001]?.toString(), 'N');
  });

  testWidgets('an edited PNG stays a PNG', (tester) async {
    final source = (await tester.runAsync(
      () async => img.encodePng(picture(300, 200)),
    ))!;
    final original = await storeDocument(tester, 'doc_1_plan.png', source);

    final row = await editAndSave(
      tester,
      ImageEditorPage(existingDoc: original),
      saved: (rows) =>
          rows.length == 1 && rows.single.fileName != original.fileName,
    );

    expect(row.fileName, endsWith('.png'));
    final bytes = await storedBytes(tester, row);
    expect(img.PngDecoder().isValidFile(bytes), isTrue);
  });

  testWidgets('a picture made from a PNG is stored as a PNG', (tester) async {
    final source = File('${tmp.path}/picked.png');
    await tester.runAsync(
      () => source.writeAsBytes(img.encodePng(picture(300, 200))),
    );

    final row = await editAndSave(
      tester,
      ImageEditorPage(initialFile: source),
      saved: (rows) => rows.length == 1,
    );

    expect(row.fileName, endsWith('.png'));
    expect(
      img.PngDecoder().isValidFile(await storedBytes(tester, row)),
      isTrue,
    );
  });

  testWidgets('a GIF the editor cannot write again is stored as a PNG', (
    tester,
  ) async {
    final source = (await tester.runAsync(
      () async => img.encodeGif(picture(300, 200)),
    ))!;
    final original = await storeDocument(tester, 'doc_1_sketch.gif', source);

    final row = await editAndSave(
      tester,
      ImageEditorPage(existingDoc: original),
      saved: (rows) =>
          rows.length == 1 && rows.single.fileName != original.fileName,
    );

    expect(row.fileName, endsWith('.png'));
    expect(
      img.PngDecoder().isValidFile(await storedBytes(tester, row)),
      isTrue,
    );
  });
}
