import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_picture_view.dart';

/// A map picture narrower or shorter than the screen sits on the page's own
/// background, not on the black PhotoView paints by default.
void main() {
  testWidgets('the area around the picture is not painted black', (
    tester,
  ) async {
    // An invented wide, short picture leaves room below it on a phone.
    final picture = img.Image(width: 400, height: 100);
    img.fill(picture, color: img.ColorRgb8(240, 240, 240));
    final bytes = img.encodePng(picture);
    final controller = PhotoViewController();
    final scaleState = PhotoViewScaleStateController();
    addTearDown(controller.dispose);
    addTearDown(scaleState.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RasterMapPictureView(
            picture: MemoryImage(bytes),
            controller: controller,
            scaleStateController: scaleState,
            gestureZoomEnabled: true,
          ),
        ),
      ),
    );
    for (var i = 0; i < 5 && find.byType(PhotoView).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    final view = tester.widget<PhotoView>(find.byType(PhotoView));
    final color = view.backgroundDecoration?.color;
    expect(color, isNotNull, reason: 'PhotoView paints black when unset');
    expect(color!.a, 0, reason: 'the page shows through');
  });
}
