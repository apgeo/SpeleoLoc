import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_model/model_station_sheet.dart';
import 'package:speleoloc/services/cave_model/model_viewer_event.dart';

/// The sheet a tapped station opens: what is mapped there and what can be
/// done, with only the actions the screen offers.
void main() {
  final cave = Uuid.v7();

  CavePlace place(String title) => CavePlace(
    uuid: Uuid.v7(),
    title: title,
    caveUuid: cave,
    isEntrance: 0,
    isMainEntrance: 0,
    updatedAt: 0,
  );

  Future<void> show(
    WidgetTester tester, {
    required ModelViewerStationTapped station,
    required ModelStationActions actions,
    List<CavePlace> placesHere = const [],
    Set<Uuid> splayPlaces = const {},
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => ModelStationSheet(
                station: station,
                actions: actions,
                placesHere: placesHere,
                splayPlaces: splayPlaces,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> reopen(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  const tapped = ModelViewerStationTapped(
    station: 'invented.main.3',
    x: 1.25,
    y: -2.5,
    z: 10,
  );

  testWidgets('a bare station offers only to centre on it', (tester) async {
    var centred = 0;
    await show(
      tester,
      station: tapped,
      actions: ModelStationActions(onCentre: () => centred++),
    );

    expect(find.text('invented.main.3'), findsOneWidget);
    expect(find.text('model_station_position'), findsOneWidget);
    expect(find.text('model_map_place_here'), findsNothing);
    expect(find.text('model_map_splay_end'), findsNothing);
    expect(find.text('model_new_place_here'), findsNothing);
    expect(find.byType(ListTile), findsNothing);

    await tester.tap(find.text('model_station_centre'));
    await tester.pumpAndSettle();
    expect(centred, 1);
    // The sheet closes before the action runs.
    expect(find.byType(ModelStationSheet), findsNothing);
  });

  testWidgets('a station without coordinates shows no position', (
    tester,
  ) async {
    await show(
      tester,
      station: const ModelViewerStationTapped(station: 'invented.main.3', x: 1),
      actions: ModelStationActions(onCentre: () {}),
    );

    expect(find.text('model_station_position'), findsNothing);
  });

  testWidgets('every offered mapping action runs once and closes the sheet', (
    tester,
  ) async {
    final calls = <String>[];
    await show(
      tester,
      station: tapped,
      actions: ModelStationActions(
        onCentre: () {},
        onMapPlace: () => calls.add('map'),
        onMapSplay: () => calls.add('splay'),
        onCreatePlace: () => calls.add('create'),
      ),
    );

    await tester.tap(find.text('model_map_splay_end'));
    await tester.pumpAndSettle();
    expect(calls, ['splay']);
    expect(find.byType(ModelStationSheet), findsNothing);

    await reopen(tester);
    await tester.tap(find.text('model_map_place_here'));
    await tester.pumpAndSettle();
    await reopen(tester);
    await tester.tap(find.text('model_new_place_here'));
    await tester.pumpAndSettle();
    expect(calls, ['splay', 'map', 'create']);
  });

  testWidgets('the places here are acted on by their own uuid', (tester) async {
    final chamber = place('Chamber');
    final sump = place('Sump');
    final opened = <Uuid>[];
    final onMap = <Uuid>[];
    final unmapped = <Uuid>[];
    final measured = <Uuid>[];
    await show(
      tester,
      station: tapped,
      placesHere: [chamber, sump],
      splayPlaces: {sump.uuid},
      actions: ModelStationActions(
        onCentre: () {},
        onOpenPlace: (p) => opened.add(p.uuid),
        onOpenOnMap: (p) => onMap.add(p.uuid),
        onUnmap: (p) => unmapped.add(p.uuid),
        onDistance: (p) => measured.add(p.uuid),
      ),
    );

    expect(find.text('Chamber'), findsOneWidget);
    expect(find.text('Sump'), findsOneWidget);
    // Only the place on a splay end is flagged for review.
    expect(find.text('model_mapped_splay_review'), findsOneWidget);

    await tester.tap(find.byTooltip('model_unmap').last);
    await tester.pumpAndSettle();
    expect(unmapped, [sump.uuid]);

    await reopen(tester);
    await tester.tap(find.byTooltip('model_distance_from').first);
    await tester.pumpAndSettle();
    expect(measured, [chamber.uuid]);

    await reopen(tester);
    await tester.tap(find.byTooltip('model_open_on_map').first);
    await tester.pumpAndSettle();
    expect(onMap, [chamber.uuid]);

    await reopen(tester);
    await tester.tap(find.text('Sump'));
    await tester.pumpAndSettle();
    expect(opened, [sump.uuid]);
  });

  testWidgets('a place has no buttons for actions the screen did not offer', (
    tester,
  ) async {
    await show(
      tester,
      station: tapped,
      placesHere: [place('Chamber')],
      actions: ModelStationActions(onCentre: () {}),
    );

    expect(find.byType(IconButton), findsNothing);
    expect(find.text('Chamber'), findsOneWidget);
  });
}
