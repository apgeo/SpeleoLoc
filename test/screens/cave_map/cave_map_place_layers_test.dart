import 'package:speleoloc/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:speleoloc/data/source/database/app_database.dart' show Uuid;
import 'package:speleoloc/screens/cave_map/cave_map_clustered_places.dart';
import 'package:speleoloc/screens/cave_map/cave_map_label_layer.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_item.dart';

import '../../support/invented_map_items.dart';
import '../../support/layout_harness.dart';

/// The label and marker layers of the surface map, on a map with no tile
/// layer: the camera, the screen projection and the layers' own drawing are
/// all real, only the imagery is left out.
void main() {
  useLayoutHarness();

  const centre = LatLng(45, 25);
  late MapController controller;

  setUp(() => controller = MapController());

  Future<void> map(
    WidgetTester tester,
    Widget layer, {
    double zoom = 16,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 600),
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(
            body: FlutterMap(
              mapController: controller,
              options: MapOptions(
                initialCenter: centre,
                initialZoom: zoom,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.none,
                ),
              ),
              children: [layer],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// A spot [metersNorth] / [metersEast] from the map centre.
  LatLng offsetBy(double metersNorth, double metersEast) => LatLng(
    centre.latitude + metersNorth / 111320,
    centre.longitude + metersEast / (111320 * 0.7071),
  );

  CaveMapPlaceItem at(
    String title,
    double metersNorth,
    double metersEast, {
    bool entrance = false,
    bool main = false,
    bool focus = true,
    Uuid? uuid,
  }) {
    final p = offsetBy(metersNorth, metersEast);
    return inventedMapItem(
      title,
      latitude: p.latitude,
      longitude: p.longitude,
      entrance: entrance,
      main: main,
      focus: focus,
      uuid: uuid,
    );
  }

  group('CaveMapLabelLayer', () {
    testWidgets('draws the label of a place on screen', (tester) async {
      final item = at('Hall', 0, 0);
      await map(tester, CaveMapLabelLayer(items: [item]));
      expect(find.text(item.label), findsOneWidget);
    });

    testWidgets('leaves out a place far off screen', (tester) async {
      final item = at('Far', 50000, 0);
      await map(tester, CaveMapLabelLayer(items: [item]));
      expect(find.text(item.label), findsNothing);
    });

    testWidgets('of two overlapping labels the entrance keeps its text', (
      tester,
    ) async {
      final hall = at('Hall', 0, 0);
      final gate = at('Gate', 0, 1, entrance: true);
      await map(tester, CaveMapLabelLayer(items: [hall, gate]));
      expect(find.text(gate.label), findsOneWidget);
      expect(find.text(hall.label), findsNothing);
    });

    testWidgets('the main entrance beats a secondary one', (tester) async {
      final side = at('Side', 0, 0, entrance: true);
      final main = at('Main', 0, 1, entrance: true, main: true);
      await map(tester, CaveMapLabelLayer(items: [side, main]));
      expect(find.text(main.label), findsOneWidget);
      expect(find.text(side.label), findsNothing);
    });

    testWidgets('a place of the opened caves beats one of other caves', (
      tester,
    ) async {
      final other = at('Other', 0, 0, entrance: true, main: true, focus: false);
      final mine = at('Mine', 0, 1);
      await map(tester, CaveMapLabelLayer(items: [other, mine]));
      expect(find.text(mine.label), findsOneWidget);
      expect(find.text(other.label), findsNothing);
    });

    testWidgets('the selected place always keeps its label', (tester) async {
      final gate = at('Gate', 0, 0, entrance: true, main: true);
      final hall = at('Hall', 0, 1);
      await map(
        tester,
        CaveMapLabelLayer(items: [gate, hall], selectedUuid: hall.uuid),
      );
      expect(find.text(hall.label), findsOneWidget);
      expect(find.text(gate.label), findsNothing);
    });

    testWidgets('labels that do not touch all stay', (tester) async {
      final a = at('A', 0, -200);
      final b = at('B', 0, 200);
      await map(tester, CaveMapLabelLayer(items: [a, b]));
      expect(find.text(a.label), findsOneWidget);
      expect(find.text(b.label), findsOneWidget);
    });

    testWidgets('text scale widens the labels, so neighbours collide sooner', (
      tester,
    ) async {
      // About 235 px apart at zoom 16: clear of each other at normal size
      // (labels are about 190 px wide in the test font), overlapping once
      // the text is two and a half times as large.
      final a = at('A', 0, -200);
      final b = at('B', 0, 200);
      await map(tester, CaveMapLabelLayer(items: [a, b]));
      expect(find.byType(Text), findsNWidgets(2));
      await map(tester, CaveMapLabelLayer(items: [a, b]), textScale: 2.5);
      expect(find.byType(Text), findsOneWidget);
    });

    testWidgets('the layer never takes a tap from the map under it', (
      tester,
    ) async {
      final item = at('Hall', 0, 0);
      await map(tester, CaveMapLabelLayer(items: [item]));
      expect(
        tester
            .widgetList<IgnorePointer>(
              find.descendant(
                of: find.byType(CaveMapLabelLayer),
                matching: find.byType(IgnorePointer),
              ),
            )
            .any((w) => w.ignoring),
        isTrue,
      );
    });

    testWidgets('follows the camera: panning away drops the label', (
      tester,
    ) async {
      final item = at('Hall', 0, 0);
      await map(tester, CaveMapLabelLayer(items: [item]));
      expect(find.text(item.label), findsOneWidget);
      controller.move(const LatLng(46, 26), 16);
      await tester.pump();
      expect(find.text(item.label), findsNothing);
    });
  });

  group('CaveMapClusteredPlaces', () {
    late List<CaveMapPlaceItem> tapped;
    late List<List<CaveMapPlaceItem>> clusterTaps;

    setUp(() {
      tapped = [];
      clusterTaps = [];
    });

    CaveMapClusteredPlaces places(
      List<CaveMapPlaceItem> items, {
      Uuid? selected,
      LatLng? pending,
      ValueChanged<LatLng>? onPendingDragged,
    }) => CaveMapClusteredPlaces(
      paintOrder: items,
      visibleItems: items,
      highlightFocus: true,
      selectedUuid: selected,
      onTap: tapped.add,
      onClusterTap: clusterTaps.add,
      pendingPoint: pending,
      onPendingDragged: onPendingDragged,
    );

    Finder markerOf(CaveMapPlaceItem item) => find.byKey(ValueKey(item.uuid));

    testWidgets('from zoom 14 up every place is its own tappable marker', (
      tester,
    ) async {
      final a = at('A', 0, -300);
      final b = at('B', 0, 300);
      await map(tester, places([a, b]), zoom: 14);
      expect(markerOf(a), findsOneWidget);
      expect(markerOf(b), findsOneWidget);
      await tester.tap(markerOf(a));
      expect(tapped, [a]);
      expect(find.text(a.label), findsOneWidget);
    });

    testWidgets('below zoom 14 close places merge into a counted bubble', (
      tester,
    ) async {
      // At zoom 10 these sit a few pixels apart.
      final a = at('A', 0, 0);
      final b = at('B', 100, 100);
      final c = at('C', -100, 100);
      await map(tester, places([a, b, c]), zoom: 10);
      expect(find.text('3'), findsOneWidget);
      expect(markerOf(a), findsNothing);
      // Members are not labelled while hidden in a bubble.
      expect(find.text(a.label), findsNothing);
    });

    testWidgets('tapping a bubble reports exactly its members', (tester) async {
      final a = at('A', 0, 0);
      final b = at('B', 100, 100);
      final far = at('Far', 0, 60000);
      await map(tester, places([a, b, far]), zoom: 10);
      await tester.tap(find.text('2'));
      expect(clusterTaps, hasLength(1));
      expect(clusterTaps.single, unorderedEquals([a, b]));
      expect(tapped, isEmpty);
    });

    testWidgets('a place with no neighbour stays a marker with its label', (
      tester,
    ) async {
      final a = at('A', 0, 0);
      final b = at('B', 100, 100);
      final far = at('Far', 0, 15000);
      await map(tester, places([a, b, far]), zoom: 10);
      // About 15 km east is some 140 px away at zoom 10, still on screen.
      expect(markerOf(far), findsOneWidget);
      expect(find.text(far.label), findsOneWidget);
      await tester.tap(markerOf(far));
      expect(tapped, [far]);
    });

    testWidgets('zooming in splits a bubble into its places', (tester) async {
      final a = at('A', 0, -300);
      final b = at('B', 0, 300);
      await map(tester, places([a, b]), zoom: 10);
      expect(find.text('2'), findsOneWidget);
      controller.move(centre, 16);
      await tester.pump();
      expect(find.text('2'), findsNothing);
      expect(markerOf(a), findsOneWidget);
      expect(markerOf(b), findsOneWidget);
    });

    testWidgets('places off screen do not count towards a bubble', (
      tester,
    ) async {
      final a = at('A', 0, 0);
      final b = at('B', 100, 100);
      // Far beyond the screen and its margin, yet at the same grid scale.
      final gone = at('Gone', 0, 900000);
      await map(tester, places([a, b, gone]), zoom: 10);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsNothing);
    });

    testWidgets('the pending pin shows at both zoom ranges', (tester) async {
      final a = at('A', 0, 0);
      await map(tester, places([a], pending: offsetBy(100, 100)), zoom: 16);
      expect(find.byIcon(Icons.location_on), findsOneWidget);
      await map(tester, places([a], pending: offsetBy(100, 100)), zoom: 10);
      expect(find.byIcon(Icons.location_on), findsOneWidget);
    });

    testWidgets('an empty map draws no markers and no bubble', (tester) async {
      await map(tester, places(const []), zoom: 10);
      expect(find.byType(DecoratedBox), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
