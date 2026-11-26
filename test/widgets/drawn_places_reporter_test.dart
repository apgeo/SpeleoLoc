import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/widgets/raster_map/drawn_places_reporter.dart';

/// The places a map editor draws reach the page after the frame that draws
/// them, never from inside a build.
void main() {
  CavePlaceWithDefinition place(String title) => CavePlaceWithDefinition(
    CavePlace(
      uuid: Uuid.v7(),
      title: title,
      caveUuid: Uuid.v7(),
      isEntrance: 0,
      isMainEntrance: 0,
    ),
    null,
  );

  testWidgets('reports each list it is given once it is drawn', (tester) async {
    final reported = <List<CavePlaceWithDefinition>>[];
    Widget reporter(List<CavePlaceWithDefinition> places) =>
        DrawnPlacesReporter(
          places: places,
          onDrawn: reported.add,
          child: const SizedBox(),
        );

    final first = <CavePlaceWithDefinition>[place('A')];
    await tester.pumpWidget(reporter(first));
    expect(reported, <List<CavePlaceWithDefinition>>[first]);

    // The same list rebuilt says nothing new.
    await tester.pumpWidget(reporter(first));
    expect(reported, hasLength(1));

    final second = <CavePlaceWithDefinition>[place('B')];
    await tester.pumpWidget(reporter(second));
    expect(reported.last, same(second));
    expect(reported, hasLength(2));
  });
}
