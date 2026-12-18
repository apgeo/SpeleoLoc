import 'dart:io';
import 'dart:typed_data';

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:photo_view/photo_view.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/utils/uuid.dart';
import 'package:speleoloc/widgets/raster_map_place_point_editor.dart';

/// The editor's action bar (a bottom line in portrait, a right-hand column in
/// landscape phones) gives every button a 48 dp cell, a tooltip, and a layout
/// that survives a small screen and a larger text scale.
///
/// The picture is written in `setUpAll` and the i18n tables are loaded there
/// too: asynchronous I/O awaited inside a `testWidgets` body never completes
/// in the fake-async zone.
void main() {
  late Directory tmp;
  late File imageFile;
  late Uint8List png;

  setUpAll(() async {
    tmp = await Directory.systemTemp.createTemp('speleoloc_action_bar_');
    final picture = img.Image(width: 200, height: 100);
    img.fill(picture, color: img.ColorRgb8(240, 240, 240));
    png = img.encodePng(picture);
    imageFile = File('${tmp.path}/invented_map.png')..writeAsBytesSync(png);
    await LocServ.inst.setLocale('en');
    await LocServ.inst.load();
  });
  tearDownAll(() async {
    await LocServ.inst.setLocale('en');
    await tmp.delete(recursive: true);
  });

  // Every action-bar button the editor can show at once: the widest and
  // tallest bar there is.
  const barTooltips = [
    'toggle_legend',
    'tap_mode_select_place',
    'reset_point',
    'remove_definition',
    'add_cave_place_quick',
    'open_cave_place',
    'documentation',
  ];
  const callerTooltips = ['Invented place action', 'Invented trailing action'];

  Future<void> pumpEditor(
    WidgetTester tester,
    Size size,
    double textScale,
  ) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final editor = RasterMapPlacePointEditor(
      controller: RasterMapPlacePointEditorController(
        cavePlaceUuid: Uuid.v7(),
        showTapModeCheckbox: true,
      ),
      imageFile: imageFile,
      imageProvider: MemoryImage(png),
      cavePlacesWithDefinitions: const [],
      caveUuid: Uuid.v7(),
      onCavePlaceAdded: () {},
      onRemoveDefinitionRequested: (_, _) async => true,
      placeActionsBuilder: (context, place) => [
        IconButton(
          onPressed: () {},
          icon: const Icon(Icons.map),
          tooltip: callerTooltips[0],
        ),
      ],
      trailingActions: [
        IconButton(
          onPressed: () {},
          icon: const Icon(Icons.qr_code_scanner),
          tooltip: callerTooltips[1],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        // Desktop hosts default to shrink-wrapped, compact buttons; the field
        // devices are phones.
        theme: ThemeData(platform: TargetPlatform.android),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(body: editor),
      ),
    );
    // The picture's size comes from the engine, which needs the real event
    // loop; the wait is bounded and ends as soon as PhotoView is laid out.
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
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(PhotoView), findsOneWidget);
  }

  List<Finder> barButtons() => [
    for (final key in barTooltips) find.byTooltip(LocServ.inst.t(key)),
    for (final text in callerTooltips) find.byTooltip(text),
  ];

  for (final scale in const [1.0, 1.3]) {
    for (final (name, size, landscape) in const [
      ('portrait 360x640', Size(360, 640), false),
      ('landscape 640x360', Size(640, 360), true),
    ]) {
      testWidgets('action bar buttons are 48 dp cells, disjoint, inside the '
          'screen and do not overflow ($name, text x$scale)', (tester) async {
        await pumpEditor(tester, size, scale);
        expect(tester.takeException(), isNull, reason: 'layout overflow');

        final rects = <Rect>[];
        for (final finder in barButtons()) {
          if (landscape && finder.evaluate().isEmpty) {
            // A scrolling column builds only what is near the viewport.
            await tester.scrollUntilVisible(
              finder,
              48,
              scrollable: find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              ),
            );
          }
          expect(finder, findsOneWidget, reason: 'a button is missing');
          // The button's own box includes the padding Material adds to reach a
          // 48 dp target; the tooltip inside it can be smaller.
          final rect = tester.getRect(
            find.ancestor(of: finder, matching: find.byType(IconButton)),
          );
          expect(rect.width, greaterThanOrEqualTo(48), reason: '$rect');
          expect(rect.height, greaterThanOrEqualTo(48), reason: '$rect');
          rects.add(rect);
        }
        expect(tester.takeException(), isNull, reason: 'layout overflow');

        // Scrolling in landscape moves the cells, so overlap is only
        // asserted for the portrait line, which does not scroll.
        if (!landscape) {
          for (var i = 0; i < rects.length; i++) {
            expect(rects[i].left, greaterThanOrEqualTo(0));
            expect(rects[i].right, lessThanOrEqualTo(size.width));
            expect(rects[i].bottom, lessThanOrEqualTo(size.height));
            for (var j = i + 1; j < rects.length; j++) {
              final overlap = rects[i].intersect(rects[j]);
              expect(
                overlap.width <= 0.01 || overlap.height <= 0.01,
                isTrue,
                reason: 'buttons $i and $j overlap: ${rects[i]} / ${rects[j]}',
              );
            }
          }
        }
      });
    }
  }

  testWidgets('the landscape column stays inside a 360 dp tall screen and '
      'reaches its last button', (tester) async {
    await pumpEditor(tester, const Size(640, 360), 1.0);
    final list = find.byType(ListView);
    expect(list, findsOneWidget);
    final bar = tester.getRect(list);
    expect(bar.top, greaterThanOrEqualTo(0));
    expect(bar.bottom, lessThanOrEqualTo(360));
    final last = find.byTooltip(callerTooltips[1]);
    await tester.scrollUntilVisible(
      last,
      48,
      scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    // The viewport builds a little beyond its edge, so the button can exist
    // while still scrolled out of sight.
    await tester.ensureVisible(last);
    await tester.pump();
    final rect = tester.getRect(last);
    expect(rect.bottom, lessThanOrEqualTo(360));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('every icon-only button of the editor has a tooltip', (
    tester,
  ) async {
    await pumpEditor(tester, const Size(360, 640), 1.0);
    final untitled = find.byWidgetPredicate(
      (w) => w is IconButton && (w.tooltip == null || w.tooltip!.isEmpty),
    );
    expect(untitled, findsNothing);
    for (final key in ['zoom_in', 'zoom_out', 'reset_zoom']) {
      expect(find.byTooltip(LocServ.inst.t(key)), findsOneWidget);
    }
  });
}
