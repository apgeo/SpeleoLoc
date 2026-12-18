import 'dart:ui' show Tristate;

import 'package:speleoloc/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speleoloc/data/source/database/app_database.dart';
import 'package:speleoloc/utils/localization.dart';
import 'package:speleoloc/widgets/raster_map_nav_bar.dart';

import '../support/layout_harness.dart';

/// A place's "has a point on this map" state is told by a glyph and a spoken
/// label, not by the avatar colour alone.
void main() {
  useLayoutHarness();
  tearDownAll(() => LocServ.inst.setLocale('en'));

  final caveUuid = Uuid.v7();
  final mapUuid = Uuid.v7();
  CavePlaceWithDefinition place(String title, {required bool defined}) {
    final p = CavePlace(
      uuid: Uuid.v7(),
      caveUuid: caveUuid,
      title: title,
      isEntrance: 0,
      isMainEntrance: 0,
    );
    return CavePlaceWithDefinition(
      p,
      defined
          ? CavePlaceToRasterMapDefinition(
              uuid: Uuid.v7(),
              cavePlaceUuid: p.uuid,
              rasterMapUuid: mapUuid,
              xCoordinate: 10,
              yCoordinate: 10,
            )
          : null,
    );
  }

  final withPoint = place('Invented hall', defined: true);
  final withoutPoint = place('Invented sump', defined: false);

  Future<SemanticsHandle> pumpBar(
    WidgetTester tester, {
    RasterMapNavBarStyle style = const RasterMapNavBarStyle.compact(),
  }) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RasterMapNavBar(
            rasterMaps: const [],
            cavePlacesWithDefinitions: [withPoint, withoutPoint],
            selectedRasterMapUuid: null,
            selectedPlaceId: withPoint.cavePlace.uuid,
            onRasterMapSelected: (_) {},
            onCavePlaceSelected: (_) {},
            showRasterMapsList: false,
            style: style,
          ),
        ),
      ),
    );
    await tester.pump();
    return handle;
  }

  testWidgets('the glyph differs between a place with and without a point', (
    tester,
  ) async {
    final handle = await pumpBar(tester);
    expect(find.byIcon(Icons.place), findsOneWidget);
    expect(find.byIcon(Icons.place_outlined), findsOneWidget);
    handle.dispose();
  });

  testWidgets('each place speaks its state and the picked one is selected', (
    tester,
  ) async {
    final handle = await pumpBar(tester);
    final has = tester.getSemantics(
      find.bySemanticsLabel('Invented hall: has a point on this map'),
    );
    expect(has.flagsCollection.isSelected, Tristate.isTrue);
    final none = tester.getSemantics(
      find.bySemanticsLabel('Invented sump: no point on this map'),
    );
    expect(none.flagsCollection.isSelected, isNot(Tristate.isTrue));
    handle.dispose();
  });

  testWidgets('the label is in Romanian when the app is', (tester) async {
    await tester.runAsync(() async {
      await LocServ.inst.setLocale('ro');
      await LocServ.inst.load();
    });
    final handle = await pumpBar(tester);
    expect(
      find.bySemanticsLabel(
        'Invented sump: nu are niciun punct pe această '
        'hartă',
      ),
      findsOneWidget,
    );
    handle.dispose();
    await tester.runAsync(() async {
      await LocServ.inst.setLocale('en');
      await LocServ.inst.load();
    });
  });

  testWidgets('the badge does not grow the compact band', (tester) async {
    final handle = await pumpBar(tester);
    final avatar = tester.getSize(find.byType(CircleAvatar).last);
    final stack = tester.getSize(
      find
          .ancestor(
            of: find.byType(CircleAvatar).last,
            matching: find.byType(Stack),
          )
          .first,
    );
    expect(stack, avatar);
    handle.dispose();
  });
}
