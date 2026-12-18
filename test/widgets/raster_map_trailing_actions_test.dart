import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

/// The map viewer's Scan button rides at the end of the editor's action bar,
/// and must be there even when no place is selected: the next scan starts
/// from whatever the viewer shows.
void main() {
  late Directory tmp;
  late File imageFile;
  late Uint8List png;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('speleoloc_trailing_');
    final picture = img.Image(width: 200, height: 200);
    img.fill(picture, color: img.ColorRgb8(240, 240, 240));
    png = img.encodePng(picture);
    imageFile = File('${tmp.path}/invented_map.png')..writeAsBytesSync(png);
  });
  tearDown(() => tmp.delete(recursive: true));

  testWidgets('trailing actions show with no place selected', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RasterMapPlacePointEditor(
              controller: RasterMapPlacePointEditorController(),
              imageFile: imageFile,
              imageProvider: MemoryImage(png),
              cavePlacesWithDefinitions: const [],
              isReadonly: true,
              trailingActions: const [
                Icon(Icons.qr_code_scanner, key: ValueKey('trailing')),
              ],
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const ValueKey('trailing')), findsOneWidget);
  });
}
