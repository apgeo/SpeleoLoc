import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:speleoloc/screens/cave_map/cave_map_layer_panel.dart';
import 'package:speleoloc/screens/cave_map/cave_map_measure.dart';
import 'package:speleoloc/screens/cave_map/cave_map_measure_bar.dart';
import 'package:speleoloc/screens/cave_map/cave_map_panel.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_info_card.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_item.dart';
import 'package:speleoloc/screens/cave_map/cave_map_place_list_panel.dart';
import 'package:speleoloc/screens/cave_map/cave_map_placement.dart';
import 'package:speleoloc/screens/cave_map/cave_map_placement_bar.dart';
import 'package:speleoloc/screens/cave_map/cave_map_toolbar.dart';
import 'package:speleoloc/services/location/gps_averaging_session.dart';
import 'package:speleoloc/services/location/location_service.dart';
import 'package:speleoloc/services/map/mbtiles_reader.dart';
import 'package:speleoloc/services/map/mbtiles_registry.dart';
import 'package:speleoloc/services/map/tile_layer_sources.dart';
import 'package:speleoloc/utils/coordinate_formats.dart';

import '../../support/fake_location_service.dart';
import '../../support/invented_map_items.dart';
import '../../support/layout_harness.dart';

/// The controls and cards the surface map lays around the map itself. None
/// of them draws tiles, so none needs a network.
void main() {
  useLayoutHarness();

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    double width = 400,
    double height = 700,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: child)));
  }

  group('CaveMapToolbar', () {
    late List<String> calls;

    setUp(() => calls = []);

    Widget toolbar({
      bool showOtherCaves = true,
      bool showNonEntrances = true,
      bool locationActive = false,
      CaveMapPanel activePanel = CaveMapPanel.none,
      bool measureActive = false,
      bool withMeasure = true,
      bool withAdd = true,
    }) => Align(
      alignment: Alignment.topCenter,
      child: CaveMapToolbar(
        showOtherCaves: showOtherCaves,
        showNonEntrances: showNonEntrances,
        locationActive: locationActive,
        activePanel: activePanel,
        measureActive: measureActive,
        onBack: () => calls.add('back'),
        onMyLocation: () => calls.add('location'),
        onToggleOtherCaves: () => calls.add('others'),
        onToggleNonEntrances: () => calls.add('non-entrances'),
        onPanelToggled: (p) => calls.add('panel:${p.name}'),
        onMeasure: withMeasure ? () => calls.add('measure') : null,
        onAdd: withAdd ? () => calls.add('add') : null,
      ),
    );

    testWidgets('every button reports its own action', (tester) async {
      await show(tester, toolbar(), width: 800);
      for (final tip in [
        'Back',
        'My location',
        'Map layers',
        'Hide places from other caves',
        'Hide non-entrance places',
        'All cave places',
        'Entrances',
        'Measure distance',
        'Add point',
      ]) {
        await tester.tap(find.byTooltip(tip));
      }
      expect(calls, [
        'back',
        'location',
        'panel:layers',
        'others',
        'non-entrances',
        'panel:allPlaces',
        'panel:entrances',
        'measure',
        'add',
      ]);
    });

    testWidgets('the visibility toggles name the action they will do', (
      tester,
    ) async {
      await show(
        tester,
        toolbar(showOtherCaves: false, showNonEntrances: false),
      );
      expect(find.byTooltip('Show places from other caves'), findsOneWidget);
      expect(find.byTooltip('Show non-entrance places'), findsOneWidget);
      expect(find.byTooltip('Hide places from other caves'), findsNothing);
    });

    testWidgets('measure and add are absent when not offered', (tester) async {
      await show(tester, toolbar(withMeasure: false, withAdd: false));
      expect(find.byTooltip('Measure distance'), findsNothing);
      expect(find.byTooltip('Add point'), findsNothing);
    });

    testWidgets('only the open panel and the active modes are tinted', (
      tester,
    ) async {
      await show(
        tester,
        toolbar(
          activePanel: CaveMapPanel.entrances,
          locationActive: true,
          showOtherCaves: false,
        ),
        width: 800,
      );
      final primary = Theme.of(
        tester.element(find.byType(CaveMapToolbar)),
      ).colorScheme.primary;
      Color? colourOf(String tip) => tester
          .widget<IconButton>(
            find.ancestor(
              of: find.byTooltip(tip),
              matching: find.byType(IconButton),
            ),
          )
          .color;
      expect(colourOf('Entrances'), primary);
      expect(colourOf('My location'), primary);
      expect(colourOf('All cave places'), isNot(primary));
      expect(colourOf('Map layers'), isNot(primary));
      expect(colourOf('Show places from other caves'), isNot(primary));
    });

    testWidgets('on a narrow phone the last button is reached by scrolling', (
      tester,
    ) async {
      await show(tester, toolbar(), width: 320);
      expect(tester.takeException(), isNull);
      await tester.dragUntilVisible(
        find.byTooltip('Add point'),
        find.byType(SingleChildScrollView),
        const Offset(-100, 0),
      );
      await tester.tap(find.byTooltip('Add point'));
      expect(calls, ['add']);
    });
  });

  group('CaveMapLayerPanel', () {
    const sources = [
      TileLayerSource(
        id: 'osm',
        name: 'Invented Streets',
        urlTemplate: 'https://tiles.invalid/{z}/{x}/{y}.png',
        attribution: 'invented',
        maxNativeZoom: 18,
      ),
      TileLayerSource(
        id: 'topo',
        name: 'Invented Terrain',
        urlTemplate: 'https://tiles.invalid/t/{z}/{x}/{y}.png',
        attribution: 'invented',
        maxNativeZoom: 17,
      ),
    ];

    MbTilesDescriptor file(String fileName, {String? name}) =>
        MbTilesDescriptor(
          fileName: fileName,
          path: '/invented/$fileName',
          metadata: MbTilesMetadata(name: name, format: 'png'),
        );

    Widget panel({
      String selected = 'osm',
      List<MbTilesDescriptor> bases = const [],
      List<MbTilesDescriptor> overlays = const [],
      Set<String> enabled = const {},
      ValueChanged<String>? onBase,
      void Function(String, bool)? onOverlay,
    }) => CaveMapLayerPanel(
      baseSources: sources,
      mbtilesBaseFiles: bases,
      mbtilesOverlayFiles: overlays,
      selectedBaseId: selected,
      enabledOverlayFiles: enabled,
      onBaseSelected: onBase ?? (_) {},
      onOverlayToggled: onOverlay ?? (_, __) {},
    );

    bool radioChecked(WidgetTester tester, String title) {
      final tile = tester.widget<RadioListTile<String>>(
        find.widgetWithText(RadioListTile<String>, title),
      );
      return tile.value ==
          tester
              .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
              .groupValue;
    }

    testWidgets('marks the selected base layer and reports another pick', (
      tester,
    ) async {
      String? picked;
      await show(tester, panel(onBase: (id) => picked = id));
      expect(radioChecked(tester, 'Invented Streets'), isTrue);
      expect(radioChecked(tester, 'Invented Terrain'), isFalse);
      await tester.tap(find.text('Invented Terrain'));
      expect(picked, 'topo');
    });

    testWidgets('an MBTiles base map is picked under its own id scheme', (
      tester,
    ) async {
      String? picked;
      await show(
        tester,
        panel(
          bases: [file('survey.mbtiles', name: 'Invented Survey')],
          onBase: (id) => picked = id,
        ),
      );
      expect(find.text('survey.mbtiles'), findsOneWidget);
      await tester.tap(find.text('Invented Survey'));
      expect(picked, 'mbtiles:survey.mbtiles');
    });

    testWidgets('a file without a name in its metadata shows its file name', (
      tester,
    ) async {
      await show(tester, panel(overlays: [file('plain.mbtiles', name: '  ')]));
      // Title and subtitle both read the file name.
      expect(find.text('plain.mbtiles'), findsNWidgets(2));
    });

    testWidgets('says so when there is no overlay file', (tester) async {
      await show(tester, panel());
      expect(find.text('No MBTiles files found'), findsOneWidget);
      expect(find.byType(CheckboxListTile), findsNothing);
    });

    testWidgets('overlay checkboxes show and report their state', (
      tester,
    ) async {
      final toggled = <(String, bool)>[];
      await show(
        tester,
        panel(
          overlays: [
            file('a.mbtiles', name: 'Alpha'),
            file('b.mbtiles'),
          ],
          enabled: {'a.mbtiles'},
          onOverlay: (f, on) => toggled.add((f, on)),
        ),
      );
      expect(find.text('No MBTiles files found'), findsNothing);
      await tester.tap(find.text('Alpha'));
      await tester.tap(
        find.widgetWithText(CheckboxListTile, 'b.mbtiles').first,
      );
      expect(toggled, [('a.mbtiles', false), ('b.mbtiles', true)]);
    });
  });

  group('CaveMapMeasureBar', () {
    Future<void> bar(
      WidgetTester tester,
      List<LatLng> points, {
      VoidCallback? onUndo,
      VoidCallback? onClose,
    }) => show(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: CaveMapMeasureBar(
          path: MeasurePath(points),
          onUndo: onUndo ?? () {},
          onClose: onClose ?? () {},
        ),
      ),
    );

    bool undoEnabled(WidgetTester tester) =>
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Remove last point'),
                matching: find.byType(IconButton),
              ),
            )
            .onPressed !=
        null;

    testWidgets('with no points it only hints, and undo is unavailable', (
      tester,
    ) async {
      await bar(tester, const []);
      expect(
        find.text('Tap the map or a marker to add points'),
        findsOneWidget,
      );
      expect(find.textContaining('Total'), findsNothing);
      expect(undoEnabled(tester), isFalse);
    });

    testWidgets('one point still hints but can be taken back', (tester) async {
      var undone = 0;
      await bar(tester, const [LatLng(45, 25)], onUndo: () => undone++);
      expect(
        find.text('Tap the map or a marker to add points'),
        findsOneWidget,
      );
      expect(undoEnabled(tester), isTrue);
      await tester.tap(find.byTooltip('Remove last point'));
      expect(undone, 1);
    });

    testWidgets('two points show the distance and the bearing of the leg', (
      tester,
    ) async {
      // 0.001° of latitude is about 111 m, due north.
      await bar(tester, const [LatLng(45, 25), LatLng(45.001, 25)]);
      expect(find.text('Total: 111 m'), findsOneWidget);
      expect(find.text('Last leg: 111 m · 0°'), findsOneWidget);
    });

    testWidgets('the total runs over every leg, the leg is the last one', (
      tester,
    ) async {
      await bar(tester, const [
        LatLng(45, 25),
        LatLng(45.001, 25),
        LatLng(45.001, 25.001),
      ]);
      // About 111 m north, then 79 m east at this latitude.
      expect(find.textContaining('Total: 190 m'), findsOneWidget);
      expect(find.textContaining('Last leg: 79 m · 90°'), findsOneWidget);
    });

    testWidgets('a bearing that rounds up to 360 reads 0', (tester) async {
      await bar(tester, const [LatLng(45, 25), LatLng(45.01, 24.99995)]);
      expect(find.textContaining(' · 0°'), findsOneWidget);
      expect(find.textContaining('360'), findsNothing);
    });

    testWidgets('close reports a tap', (tester) async {
      var closed = 0;
      await bar(tester, const [], onClose: () => closed++);
      await tester.tap(find.byTooltip('Close'));
      expect(closed, 1);
    });
  });

  group('CaveMapPlacementBar', () {
    late FakeLocationService location;
    late GpsAveragingSession session;

    setUp(() {
      location = FakeLocationService();
      session = GpsAveragingSession(location);
    });

    tearDown(() async {
      session.dispose();
      await location.close();
    });

    Future<void> bar(
      WidgetTester tester, {
      CaveMapPlacement placement = const CaveMapPlacement(
        kind: PlacementKind.newCave,
      ),
      LatLng? point,
      bool busy = false,
      bool locating = false,
      CoordinateDisplayFormat format = CoordinateDisplayFormat.decimal,
      List<String>? calls,
    }) => show(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: ListenableBuilder(
          listenable: session,
          builder: (context, _) => CaveMapPlacementBar(
            placement: placement,
            point: point,
            busy: busy,
            locating: locating,
            gpsSession: session,
            coordinateFormat: format,
            onUseLocation: () => calls?.add('location'),
            onCancel: () => calls?.add('cancel'),
            onConfirm: () => calls?.add('confirm'),
          ),
        ),
      ),
    );

    bool enabled(WidgetTester tester, String label) {
      final button = find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      return tester.widget<ButtonStyleButton>(button.first).onPressed != null;
    }

    testWidgets('titles follow what is being placed', (tester) async {
      await bar(tester);
      expect(find.text('New cave'), findsOneWidget);

      await bar(
        tester,
        placement: const CaveMapPlacement(kind: PlacementKind.newEntrance),
      );
      expect(find.text('New entrance'), findsOneWidget);

      await bar(
        tester,
        placement: const CaveMapPlacement(
          kind: PlacementKind.moveExistingPlace,
          subjectLabel: 'Gallery - Invented Cave',
        ),
      );
      expect(find.text('Gallery - Invented Cave'), findsOneWidget);

      await bar(
        tester,
        placement: const CaveMapPlacement(kind: PlacementKind.returnToCaller),
      );
      expect(find.text('Set location'), findsOneWidget);
    });

    testWidgets('without a point it hints and Confirm is unavailable', (
      tester,
    ) async {
      await bar(tester);
      expect(
        find.text('Tap the map, long-press, or use your location'),
        findsOneWidget,
      );
      expect(enabled(tester, 'Confirm'), isFalse);
      expect(enabled(tester, 'Cancel'), isTrue);
      expect(enabled(tester, 'Use my location'), isTrue);
    });

    testWidgets('with a point it shows the coordinates in the chosen format '
        'and confirms', (tester) async {
      final calls = <String>[];
      await bar(tester, point: const LatLng(45.5, 25.25), calls: calls);
      expect(find.textContaining('45.500000, 25.250000'), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      expect(calls, ['confirm']);

      await bar(
        tester,
        point: const LatLng(45.5, 25.25),
        format: CoordinateDisplayFormat.dms,
      );
      expect(find.textContaining('45°30\'00.0"N'), findsOneWidget);
    });

    testWidgets('while busy nothing can be pressed and Confirm spins', (
      tester,
    ) async {
      await bar(tester, point: const LatLng(45, 25), busy: true);
      expect(enabled(tester, 'Cancel'), isFalse);
      expect(enabled(tester, 'Use my location'), isFalse);
      expect(find.text('Confirm'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('while the capture starts the location button is disabled', (
      tester,
    ) async {
      await bar(tester, locating: true);
      expect(enabled(tester, 'Use my location'), isFalse);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('a running capture turns the button into Stop and shows the '
        'readout', (tester) async {
      await bar(tester);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      await tester.runAsync(session.start);
      await tester.pump();
      expect(find.text('Stop averaging'), findsOneWidget);
      expect(find.text('Waiting for GPS fix…'), findsOneWidget);

      location.latest.add(fakeFix(lat: 45, lng: 25, accuracy: 6));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Samples: 1'), findsOneWidget);
      expect(find.textContaining('±6.0 m'), findsOneWidget);
    });

    testWidgets('a failed capture is worded by the app, not by the exception', (
      tester,
    ) async {
      await bar(tester);
      await tester.runAsync(session.start);
      location.latest.addError(StateError('radio fault 42'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('radio fault'), findsNothing);
      expect(find.text('GPS error'), findsOneWidget);
    });

    testWidgets('a refused start leaves no readout; the screen words it', (
      tester,
    ) async {
      location.readiness = LocationReadiness.serviceDisabled;
      await bar(tester);
      await tester.runAsync(session.start);
      await tester.pump();
      expect(session.status, GpsAveragingStatus.serviceDisabled);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('Use my location'), findsOneWidget);
    });
  });

  group('CaveMapPlaceInfoCard', () {
    Future<void> card(
      WidgetTester tester,
      CaveMapPlaceItem item, {
      VoidCallback? onOpenPlace,
      VoidCallback? onSetLocation,
      VoidCallback? onClose,
      CoordinateDisplayFormat format = CoordinateDisplayFormat.decimal,
    }) => show(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: CaveMapPlaceInfoCard(
          item: item,
          onClose: onClose ?? () {},
          onOpenPlace: onOpenPlace,
          onSetLocation: onSetLocation,
          coordinateFormat: format,
        ),
      ),
    );

    testWidgets('names the place, its cave and its role', (tester) async {
      await card(tester, inventedMapItem('Gate', entrance: true, main: true));
      expect(find.text('Gate'), findsOneWidget);
      expect(find.text('Invented Cave — Main entrance'), findsOneWidget);

      await card(tester, inventedMapItem('Side', entrance: true));
      expect(find.text('Invented Cave — Entrance'), findsOneWidget);

      await card(tester, inventedMapItem('Hall'));
      expect(find.text('Invented Cave'), findsOneWidget);
    });

    testWidgets('lists altitude and depth only when the place has them', (
      tester,
    ) async {
      await card(tester, inventedMapItem('Hall'));
      expect(find.textContaining('Altitude'), findsNothing);
      expect(find.textContaining('Depth in cave'), findsNothing);

      await card(tester, inventedMapItem('Hall', altitude: 812.34, depth: 0));
      expect(find.text('Altitude: 812.3 m'), findsOneWidget);
      // A depth of zero is a value, not an absent one.
      expect(find.text('Depth in cave: 0.0 m'), findsOneWidget);
    });

    testWidgets('shows the coordinates in the chosen format', (tester) async {
      await card(
        tester,
        inventedMapItem('Hall', latitude: 45.5, longitude: 25.25),
      );
      expect(find.text('45.500000, 25.250000'), findsOneWidget);
      await card(
        tester,
        inventedMapItem('Hall', latitude: 45.5, longitude: 25.25),
        format: CoordinateDisplayFormat.utm,
      );
      expect(find.textContaining('35T'), findsOneWidget);
    });

    testWidgets('offers Open and Set location only when it is given them', (
      tester,
    ) async {
      await card(tester, inventedMapItem('Hall'));
      expect(find.byTooltip('Open cave place'), findsNothing);
      expect(find.byTooltip('Set location'), findsNothing);
      expect(find.byTooltip('Close'), findsOneWidget);

      final calls = <String>[];
      await card(
        tester,
        inventedMapItem('Hall'),
        onOpenPlace: () => calls.add('open'),
        onSetLocation: () => calls.add('set'),
        onClose: () => calls.add('close'),
      );
      await tester.tap(find.byTooltip('Open cave place'));
      await tester.tap(find.byTooltip('Set location'));
      await tester.tap(find.byTooltip('Close'));
      expect(calls, ['open', 'set', 'close']);
    });

    testWidgets('long titles ellipsize on a narrow phone', (tester) async {
      await card(
        tester,
        inventedMapItem(
          'An invented place with a very long descriptive title indeed',
          cave: 'An invented cave with an equally long and winding name',
          entrance: true,
        ),
        onOpenPlace: () {},
        onSetLocation: () {},
      );
      await show(
        tester,
        Align(
          alignment: Alignment.bottomCenter,
          child: CaveMapPlaceInfoCard(
            item: inventedMapItem(
              'An invented place with a very long descriptive title indeed',
              cave: 'An invented cave with an equally long and winding name',
              entrance: true,
            ),
            onClose: () {},
            onOpenPlace: () {},
            onSetLocation: () {},
          ),
        ),
        width: 300,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('CaveMapPlaceListPanel', () {
    testWidgets('says so when there is no place with coordinates', (
      tester,
    ) async {
      await show(
        tester,
        CaveMapPlaceListPanel(items: const [], onItemSelected: (_) {}),
      );
      expect(find.text('No cave places with coordinates'), findsOneWidget);
    });

    testWidgets('lists place before cave, sorted whatever the letter case', (
      tester,
    ) async {
      await show(
        tester,
        CaveMapPlaceListPanel(
          items: [
            inventedMapItem('zeta', cave: 'Beta'),
            inventedMapItem('Alpha', cave: 'beta'),
            inventedMapItem('beta', cave: 'Alpha'),
          ],
          onItemSelected: (_) {},
        ),
      );
      final labels = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((t) => (t.title! as Text).data)
          .toList();
      expect(labels, ['Alpha - beta', 'beta - Alpha', 'zeta - Beta']);
    });

    testWidgets('puts Romanian letters in alphabet order, not after z', (
      tester,
    ) async {
      await show(
        tester,
        CaveMapPlaceListPanel(
          items: [
            inventedMapItem('Zănoaga'),
            inventedMapItem('Șura'),
            inventedMapItem('Albă'),
          ],
          onItemSelected: (_) {},
        ),
      );
      final labels = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((t) => (t.title! as Text).data)
          .toList();
      expect(labels, [
        'Albă - Invented Cave',
        'Șura - Invented Cave',
        'Zănoaga - Invented Cave',
      ]);
    });

    testWidgets('does not reorder the list it was given', (tester) async {
      final items = [inventedMapItem('B'), inventedMapItem('A')];
      await show(
        tester,
        CaveMapPlaceListPanel(items: items, onItemSelected: (_) {}),
      );
      expect(items.first.place.title, 'B');
    });

    testWidgets('marks entrances and reports the tapped one', (tester) async {
      final main = inventedMapItem('Gate', entrance: true, main: true);
      final side = inventedMapItem('Hole', entrance: true);
      final hall = inventedMapItem('Hall');
      final picked = <CaveMapPlaceItem>[];
      await show(
        tester,
        CaveMapPlaceListPanel(
          items: [main, side, hall],
          onItemSelected: picked.add,
        ),
      );
      expect(find.text('Main entrance'), findsOneWidget);
      expect(find.text('Entrance'), findsOneWidget);
      await tester.tap(find.text('Hole - Invented Cave'));
      expect(picked, [side]);
    });
  });
}
