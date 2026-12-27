import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/screens/cave_model/cave_model_mapping_controller.dart';
import 'package:speleoloc/screens/cave_model/mapped_places_sheet.dart';
import 'package:speleoloc/services/repository_interfaces.dart';

class _Places extends Fake implements ICavePlaceRepository {}

class _Caves extends Fake implements ICaveRepository {}

class _Mappings extends Fake implements IPlaceStationMappingRepository {}

/// The list of places mapped in the model on screen.
void main() {
  final cave = Uuid.v7();
  final model = Uuid.v7();

  CavePlace place(String title) => CavePlace(
    uuid: Uuid.v7(),
    title: title,
    caveUuid: cave,
    isEntrance: 0,
    isMainEntrance: 0,
    updatedAt: 0,
  );

  CavePlaceModelStation mapping(
    CavePlace p,
    String station, {
    bool review = false,
    double? splayEast,
  }) => CavePlaceModelStation(
    uuid: Uuid.v7(),
    cavePlaceUuid: p.uuid,
    caveUuid: cave,
    documentationFileUuid: model,
    station: station,
    needsReview: review ? 1 : 0,
    splayEast: splayEast,
    splayNorth: splayEast,
    splayUp: splayEast,
  );

  late CaveModelMappingController controller;
  final calls = <String>[];

  setUp(() {
    calls.clear();
    controller = CaveModelMappingController(
      caveUuid: cave,
      modelUuid: model,
      places: _Places(),
      caves: _Caves(),
      mappings: _Mappings(),
    );
    addTearDown(controller.dispose);
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => MappedPlacesSheet(
                controller: controller,
                onFly: (p) => calls.add('fly ${p.title}'),
                onOpenOnMap: (p) => calls.add('map ${p.title}'),
                onOpenPlace: (p) => calls.add('open ${p.title}'),
                onMapUnmapped: () => calls.add('unmapped'),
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

  void load(List<CavePlace> places, Map<CavePlace, CavePlaceModelStation> m) {
    controller.places = places;
    controller.mappingByPlace = {
      for (final e in m.entries) e.key.uuid: e.value,
    };
  }

  testWidgets('says so when nothing is mapped yet', (tester) async {
    load([place('Chamber')], {});
    await open(tester);

    expect(find.text('model_no_mapped_places'), findsOneWidget);
    expect(find.text('Chamber'), findsNothing);
    // The unmapped place can be offered for mapping.
    expect(find.text('model_map_unmapped_other'), findsOneWidget);
  });

  testWidgets('with no places at all, offers nothing to map', (tester) async {
    load(const [], {});
    await open(tester);

    expect(find.text('model_no_mapped_places'), findsOneWidget);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('lists mapped places with their station, review flagged', (
    tester,
  ) async {
    final chamber = place('Chamber');
    final sump = place('Sump');
    load(
      [chamber, sump],
      {
        chamber: mapping(chamber, 'inv.main.1'),
        sump: mapping(sump, 'inv.main.2', review: true, splayEast: 1.5),
      },
    );
    await open(tester);

    expect(find.text('inv.main.1'), findsOneWidget);
    expect(find.text('inv.main.2 · model_mapped_splay_review'), findsOneWidget);
    expect(find.text('model_mapped_missing'), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('a place whose station the model lacks is listed apart', (
    tester,
  ) async {
    final chamber = place('Chamber');
    final sump = place('Sump');
    load(
      [chamber, sump],
      {chamber: mapping(chamber, 'inv.main.1'), sump: mapping(sump, 'gone')},
    );
    controller.markUnresolved([sump.uuid.toString()]);
    await open(tester);

    expect(find.text('model_mapped_missing'), findsOneWidget);
    final sumpTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'Sump'),
    );
    // There is nowhere to fly to.
    expect(sumpTile.onTap, isNull);
    await tester.tap(find.text('Chamber'));
    expect(calls, ['fly Chamber']);
  });

  testWidgets('the buttons of a tile act on that tile\'s place', (
    tester,
  ) async {
    final chamber = place('Chamber');
    final sump = place('Sump');
    load(
      [chamber, sump],
      {
        chamber: mapping(chamber, 'inv.main.1'),
        sump: mapping(sump, 'inv.main.2'),
      },
    );
    await open(tester);

    await tester.tap(find.byTooltip('model_open_on_map').last);
    await tester.tap(find.byTooltip('model_open_place').first);
    // The list stays open for a following tap.
    expect(find.byType(MappedPlacesSheet), findsOneWidget);
    expect(calls, ['map Sump', 'open Chamber']);
  });

  testWidgets('narrows by title, whatever the case', (tester) async {
    final chamber = place('Chamber');
    final sump = place('Sump');
    load(
      [chamber, sump],
      {
        chamber: mapping(chamber, 'inv.main.1'),
        sump: mapping(sump, 'inv.main.2'),
      },
    );
    await open(tester);

    await tester.enterText(find.byType(TextField), 'SUM');
    await tester.pump();
    expect(find.text('Sump'), findsOneWidget);
    expect(find.text('Chamber'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('model_no_mapped_places'), findsOneWidget);
  });

  testWidgets('follows the controller while open', (tester) async {
    final chamber = place('Chamber');
    load([chamber], {});
    await open(tester);
    expect(find.text('Chamber'), findsNothing);

    load([chamber], {chamber: mapping(chamber, 'inv.main.1')});
    controller.markUnresolved(const []);
    await tester.pump();

    expect(find.text('Chamber'), findsOneWidget);
    expect(find.text('model_map_unmapped_other'), findsNothing);
  });

  testWidgets('mapping the rest closes the list first, then goes on', (
    tester,
  ) async {
    final chamber = place('Chamber');
    final sump = place('Sump');
    final dome = place('Dome');
    load([chamber, sump, dome], {chamber: mapping(chamber, 'inv.main.1')});
    await open(tester);

    expect(find.text('model_map_unmapped_other'), findsOneWidget);
    await tester.tap(find.text('model_map_unmapped_other'));
    await tester.pumpAndSettle();

    expect(find.byType(MappedPlacesSheet), findsNothing);
    expect(calls, ['unmapped']);
  });
}
