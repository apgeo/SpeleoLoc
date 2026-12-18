import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

/// The map editor's side toolbar keeps a 40 dp visual but each button owns a
/// full 48 dp cell, so a gloved tap never lands on the neighbouring button.
void main() {
  late Directory tmp;
  late File imageFile;
  late Uint8List png;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('speleoloc_toolbar_targets_');
    final picture = img.Image(width: 200, height: 100);
    img.fill(picture, color: img.ColorRgb8(240, 240, 240));
    png = img.encodePng(picture);
    imageFile = File('${tmp.path}/invented_map.png')..writeAsBytesSync(png);
  });
  tearDown(() => tmp.delete(recursive: true));
  tearDownAll(() => LocServ.inst.setLocale('en'));

  const toolbarTooltips = [
    'all_places_have_definitions',
    'filter_cave_places',
    'navbar_view_options',
    'more_actions',
    'full_screen|exit_full_screen',
    'invert_colors',
    'img_processing',
  ];

  Future<List<Rect>> openToolbar(WidgetTester tester, Size size) async {
    await tester.runAsync(() async {
      await LocServ.inst.setLocale('en');
      await LocServ.inst.load();
    });
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RasterMapPlacePointEditor(
              controller: RasterMapPlacePointEditorController(),
              imageFile: imageFile,
              imageProvider: MemoryImage(png),
              cavePlacesWithDefinitions: const [],
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final hide = find.byTooltip(LocServ.inst.t('hide_toolbar'));
    if (hide.evaluate().isEmpty) {
      await tester.tap(find.byTooltip(LocServ.inst.t('show_toolbar')));
      await tester.pump(const Duration(milliseconds: 100));
    }
    return [
      for (final keys in toolbarTooltips)
        tester.getRect(
          keys
              .split('|')
              .map((k) => find.byTooltip(LocServ.inst.t(k)))
              .firstWhere((f) => f.evaluate().isNotEmpty)
              .first,
        ),
    ];
  }

  for (final (name, size) in const [
    ('portrait 360x740', Size(360, 740)),
    ('landscape 740x360', Size(740, 360)),
  ]) {
    testWidgets('toolbar buttons have 48 dp cells that do not overlap '
        '($name)', (tester) async {
      final cells = await openToolbar(tester, size);
      for (var i = 0; i < cells.length; i++) {
        expect(cells[i].width, greaterThanOrEqualTo(48), reason: 'cell $i');
        expect(cells[i].height, greaterThanOrEqualTo(48), reason: 'cell $i');
        if (i > 0) {
          expect(
            cells[i].top,
            greaterThanOrEqualTo(cells[i - 1].bottom - 0.01),
            reason: 'cells ${i - 1} and $i overlap',
          );
        }
      }
    });
  }

  for (final (name, size) in const [
    ('portrait 360x640', Size(360, 640)),
    ('landscape 640x360', Size(640, 360)),
  ]) {
    testWidgets('the toolbar stays inside a small phone screen and can '
        'reach its last button ($name)', (tester) async {
      await openToolbar(tester, size);
      final panel = find.byType(SingleChildScrollView).first;
      expect(
        tester.getRect(panel).bottom,
        lessThanOrEqualTo(size.height),
        reason: 'the toolbar panel runs off the screen',
      );
      final last = find.byTooltip(LocServ.inst.t('img_processing'));
      await tester.ensureVisible(last);
      await tester.pump();
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(size.height));
    });
  }
}
