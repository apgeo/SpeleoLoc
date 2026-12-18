import 'dart:io';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';
import 'package:speleoloc/widgets/raster_map/raster_map_zoom_math.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

import 'support/layout_harness.dart';

/// The editor reading its picture from a file, with no provider handed in:
/// the path the map editor screen takes.
///
/// Every fixture file is written in `setUpAll`, outside the widget tests:
/// asynchronous file I/O awaited inside a `testWidgets` body completes on
/// the real event loop but resumes in the fake-async zone, which nothing
/// advances while the body is suspended, so the test waits forever.
void main() {
  // Real fonts: the fallback glyph boxes are too tall for the nav bar's
  // place chips.
  useLayoutHarness();

  late Directory tmp;
  late File redPicture;
  late File greenPicture;
  late File bluePicture;
  late File tinyPicture;

  File writePng(String name, int side, img.Color color) {
    final picture = img.Image(width: side, height: side);
    img.fill(picture, color: color);
    return File('${tmp.path}/$name.png')
      ..writeAsBytesSync(img.encodePng(picture));
  }

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('speleoloc_rmp_editor_');
    redPicture = writePng('invented_red', 100, img.ColorRgb8(255, 0, 0));
    greenPicture = writePng('invented_green', 100, img.ColorRgb8(0, 255, 0));
    bluePicture = writePng('invented_blue', 800, img.ColorRgb8(0, 0, 255));
    // Contained at 8x across the 400 px wide map, beyond the zoom maximum.
    tinyPicture = writePng('invented_tiny', 50, img.ColorRgb8(90, 90, 90));
  });
  tearDownAll(() => tmp.delete(recursive: true));

  /// Pumps [editor] and waits until PhotoView lays the picture out.
  ///
  /// The picture's size is read from the file by the engine, which needs
  /// the real event loop, so the wait runs inside `runAsync`. It ends as
  /// soon as PhotoView is in the tree and fails, rather than hangs, when
  /// the picture never arrives.
  Future<void> pumpEditor(
    WidgetTester tester,
    RasterMapPlacePointEditor editor,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: editor)));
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
  }

  PhotoViewControllerBase photoViewController(WidgetTester tester) =>
      tester.widget<PhotoView>(find.byType(PhotoView)).controller!;

  testWidgets('a tap in define mode reports the picture point under it', (
    tester,
  ) async {
    final points = <Offset>[];
    await pumpEditor(
      tester,
      RasterMapPlacePointEditor(
        controller: RasterMapPlacePointEditorController(
          initialTapDefinesNewPoint: true,
        ),
        imageFile: redPicture,
        cavePlacesWithDefinitions: const [],
        onImagePointChanged: (x, y) => points.add(Offset(x, y)),
      ),
    );

    // The square picture is contained, so it spans the map's width from
    // its top-left corner; a quarter of the way in is picture point 25,25.
    final map = tester.getRect(find.byType(PhotoView));
    final scale = map.width / 100;
    await tester.tapAt(map.topLeft + const Offset(25, 25) * scale);
    await tester.pump(const Duration(milliseconds: 400));

    expect(points, hasLength(1));
    expect(points.single.dx, closeTo(25, 1));
    expect(points.single.dy, closeTo(25, 1));
  });

  testWidgets('a tap in the read-only editor reports no point', (tester) async {
    var called = false;
    await pumpEditor(
      tester,
      RasterMapPlacePointEditor(
        controller: RasterMapPlacePointEditorController(
          initialTapDefinesNewPoint: true,
        ),
        imageFile: greenPicture,
        cavePlacesWithDefinitions: const [],
        isReadonly: true,
        onImagePointChanged: (_, _) => called = true,
      ),
    );

    final map = tester.getRect(find.byType(PhotoView));
    await tester.tapAt(map.topLeft + Offset(map.width / 2, map.width / 2));
    await tester.pump(const Duration(milliseconds: 400));

    expect(called, isFalse);
  });

  testWidgets('the controller zooms the attached editor', (tester) async {
    final controller = RasterMapPlacePointEditorController();
    await pumpEditor(
      tester,
      RasterMapPlacePointEditor(
        controller: controller,
        imageFile: bluePicture,
        cavePlacesWithDefinitions: const [],
      ),
    );
    final view = photoViewController(tester);
    final contained = view.scale!;
    expect(contained, closeTo(0.5, 1e-9));

    controller.zoomIn();
    await tester.pump();
    expect(view.scale, closeTo(contained * 1.2, 1e-9));

    controller.zoomOut();
    await tester.pump();
    expect(view.scale, closeTo(contained, 1e-9));

    controller.zoomToPoint(10, 10, zoomLevel: 2.0);
    await tester.pump();
    expect(view.scale, 2.0);

    controller.resetZoom();
    await tester.pump(const Duration(milliseconds: 300));
    expect(view.position, Offset.zero);
  });

  testWidgets('zooming in or panning never shrinks a picture contained '
      'beyond the zoom maximum', (tester) async {
    final controller = RasterMapPlacePointEditorController();
    await pumpEditor(
      tester,
      RasterMapPlacePointEditor(
        controller: controller,
        imageFile: tinyPicture,
        cavePlacesWithDefinitions: const [],
      ),
    );
    final view = photoViewController(tester);
    final contained = view.scale!;
    expect(contained, greaterThan(kMaxZoom));

    controller.zoomIn();
    await tester.pump();
    expect(view.scale, contained);

    final map = tester.getRect(find.byType(PhotoView));
    await tester.dragFrom(map.center, const Offset(30, 20));
    await tester.pump();
    expect(view.scale, contained);

    controller.zoomOut();
    await tester.pump();
    expect(view.scale, closeTo(contained / 1.2, 1e-9));
  });
  testWidgets('zooming onto points never shrinks a picture contained beyond '
      'the zoom maximum', (tester) async {
    final controller = RasterMapPlacePointEditorController();
    await pumpEditor(
      tester,
      RasterMapPlacePointEditor(
        controller: controller,
        imageFile: tinyPicture,
        cavePlacesWithDefinitions: const [],
      ),
    );
    final view = photoViewController(tester);
    final contained = view.scale!;
    expect(contained, greaterThan(kMaxZoom));

    controller.zoomToPoint(10, 10);
    await tester.pump();
    expect(view.scale, contained);

    controller.zoomToFitPoints(const [Offset(10, 10), Offset(12, 12)]);
    await tester.pump();
    expect(view.scale, contained);
  });

  testWidgets('selecting a place does not shrink a picture contained beyond '
      'the zoom maximum', (tester) async {
    final placeUuid = Uuid.v7();
    final pinned = CavePlaceWithDefinition(
      CavePlace(
        uuid: placeUuid,
        caveUuid: Uuid.v7(),
        title: 'Invented',
        isEntrance: 0,
        isMainEntrance: 0,
      ),
      CavePlaceToRasterMapDefinition(
        uuid: Uuid.v7(),
        cavePlaceUuid: placeUuid,
        rasterMapUuid: Uuid.v7(),
        xCoordinate: 20,
        yCoordinate: 30,
      ),
    );
    // Zooms onto a place picked while the picture is shown whole.
    final controller = RasterMapPlacePointEditorController(showNavBar: true);
    await pumpEditor(
      tester,
      RasterMapPlacePointEditor(
        controller: controller,
        imageFile: tinyPicture,
        cavePlacesWithDefinitions: [pinned],
        navBarStyle: const RasterMapNavBarStyle(),
      ),
    );
    final view = photoViewController(tester);
    final contained = view.scale!;
    expect(contained, greaterThan(kMaxZoom));

    tester
        .widget<RasterMapNavBar>(find.byType(RasterMapNavBar))
        .onCavePlaceSelected(pinned);
    await tester.pump();
    await tester.pump();
    expect(view.scale, contained);
  });

  testWidgets('a point tapped on one map is not saved on the map shown '
      'after it', (tester) async {
    CavePlaceWithDefinition place(String title) => CavePlaceWithDefinition(
      CavePlace(
        uuid: Uuid.v7(),
        caveUuid: Uuid.v7(),
        title: title,
        isEntrance: 0,
        isMainEntrance: 0,
      ),
      null,
    );
    final hall = place('Invented hall');
    final shaft = place('Invented shaft');
    final mapA = Uuid.v7();
    final mapB = Uuid.v7();
    final controller = RasterMapPlacePointEditorController(
      initialTapDefinesNewPoint: true,
      showNavBar: true,
      cavePlaceUuid: hall.cavePlace.uuid,
    );
    final savedOn = <Uuid>[];
    RasterMapPlacePointEditor editorOn(Uuid map) => RasterMapPlacePointEditor(
      controller: controller,
      imageFile: redPicture,
      cavePlacesWithDefinitions: [hall, shaft],
      selectedRasterMapUuid: map,
      navBarStyle: const RasterMapNavBarStyle(),
      onAutoSaveRequested: (_, map, _, _) async {
        savedOn.add(map);
        return true;
      },
      onSavePointRequested: (_, map, _, _) async => savedOn.add(map),
    );

    await pumpEditor(tester, editorOn(mapA));
    final view = tester.getRect(find.byType(PhotoView));
    await tester.tapAt(
      view.topLeft + const Offset(25, 25) * (view.width / 100),
    );
    await tester.pump(const Duration(milliseconds: 400));

    // Map A was deleted elsewhere and the host now shows map B in the same
    // editor: the tapped pixels belong to A's picture.
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: editorOn(mapB))));
    await tester.pump();

    tester
        .widget<RasterMapNavBar>(find.byType(RasterMapNavBar))
        .onCavePlaceSelected(shaft);
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(savedOn, isEmpty);
  });
}
