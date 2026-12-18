import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

/// Place markers (dot and title) follow their picture point when the map is
/// zoomed through the controller.
///
/// The fixture file is written in `setUpAll`: asynchronous file I/O awaited
/// inside a `testWidgets` body completes on the real event loop but resumes
/// in the fake-async zone, which nothing advances while the body is
/// suspended, so the test would wait forever.
void main() {
  late Directory tmp;
  late File picture;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('speleoloc_marker_zoom_');
    final im = img.Image(width: 100, height: 100);
    img.fill(im, color: img.ColorRgb8(255, 255, 255));
    picture = File('${tmp.path}/invented_white.png')
      ..writeAsBytesSync(img.encodePng(im));
  });
  tearDownAll(() => tmp.delete(recursive: true));

  CavePlaceWithDefinition placeAt(String title, int x, int y) {
    final placeUuid = Uuid.v7();
    return CavePlaceWithDefinition(
      CavePlace(
        uuid: placeUuid,
        caveUuid: Uuid.v7(),
        title: title,
        isEntrance: 0,
        isMainEntrance: 0,
      ),
      CavePlaceToRasterMapDefinition(
        uuid: Uuid.v7(),
        cavePlaceUuid: placeUuid,
        rasterMapUuid: Uuid.v7(),
        xCoordinate: x,
        yCoordinate: y,
      ),
    );
  }

  /// The red dot a definition marker draws, 10 logical px across.
  final redDot = find.byWidgetPredicate(
    (w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration! as BoxDecoration).color == Colors.red &&
        w.constraints?.maxWidth == 10,
  );

  // The outlined label draws the title twice, stroke under fill.
  final label = find.text('P1').last;

  testWidgets('markers follow their picture point through programmatic zoom', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = RasterMapPlacePointEditorController();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RasterMapPlacePointEditor(
            controller: controller,
            imageFile: picture,
            cavePlacesWithDefinitions: [placeAt('P1', 25, 25)],
          ),
        ),
      ),
    );
    // The picture's size is read by the engine, which needs the real event
    // loop; the wait is bounded so a picture that never arrives fails the
    // test instead of hanging it.
    await tester.runAsync(() async {
      for (
        var i = 0;
        i < 100 && find.byType(PhotoView).evaluate().isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    expect(find.byType(PhotoView), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 50));

    // The label is the place's title alone.
    expect(find.text('P1'), findsNWidgets(2));
    expect(redDot, findsOneWidget);

    // The square picture is contained at 4x from the map's top-left
    // corner, so picture point 25,25 lies 100 px in from it on both axes.
    final map = tester.getRect(find.byType(PhotoView));
    final view = tester.widget<PhotoView>(find.byType(PhotoView)).controller!;
    expect(view.scale, closeTo(4.0, 1e-9));
    expect(view.position, Offset.zero);
    expect(
      tester.getCenter(redDot),
      offsetMoreOrLessEquals(map.topLeft + const Offset(100, 100)),
    );
    final labelOffsetFromDot =
        tester.getTopLeft(label) - tester.getCenter(redDot);

    // The dot stays on its picture point at the new scale, and the label
    // stays beside it.
    controller.zoomIn();
    await tester.pump();
    expect(view.scale, closeTo(4.8, 1e-9));
    expect(find.text('P1'), findsNWidgets(2));
    expect(
      tester.getCenter(redDot),
      offsetMoreOrLessEquals(
        map.topLeft + view.position + const Offset(25, 25) * 4.8,
      ),
    );
    expect(
      tester.getTopLeft(label) - tester.getCenter(redDot),
      offsetMoreOrLessEquals(labelOffsetFromDot),
    );
  });
}
